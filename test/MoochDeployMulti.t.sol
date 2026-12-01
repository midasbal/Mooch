// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.29;

import {TickMath} from "v4-core/libraries/TickMath.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";

import {MoochDeploy, Live} from "../script/MoochDeploy.s.sol";
import {MoochVault} from "../src/MoochVault.sol";
import {MockERC20} from "./utils/MockERC20.sol";
import {PriceTool} from "./utils/PriceTool.sol";
import {TestRouter} from "./utils/TestRouter.sol";
import {V4Fixture} from "./utils/V4Fixture.sol";

/// @dev The watcher's answers, as `check()` reads them.
contract FakeWatcher {
    address public OWNER;
    address public LEADER;
    address public POOL_MANAGER;
    address public vault;
    uint256 public ORIGIN_CHAIN_ID;
    uint256 public DEST_CHAIN_ID;
    uint256 public CALLBACK_GAS_LIMIT = 800_000;
    uint256 public paused;
    uint256 public retired;
    address[] internal _tokens;

    function set(address owner_, address leader_, address pm_, uint256 chain) external {
        (OWNER, LEADER, POOL_MANAGER, ORIGIN_CHAIN_ID, DEST_CHAIN_ID) = (owner_, leader_, pm_, chain, chain);
    }

    function follow(address[] calldata t) external {
        _tokens = t;
    }

    function watchedTokens() external view returns (address[] memory) {
        return _tokens;
    }
}

/// @dev The LIVE script with its reads answered from this chain: `eth_call` by a static call, storage by `vm.load`.
contract MultiHarness is Live {
    address[] internal _logged; // what the log scan would find

    function setLogged(address[] calldata t) external {
        _logged = t;
    }

    function _call(string memory, address to, bytes memory data) internal view override returns (bytes memory) {
        (bool ok, bytes memory answer) = to.staticcall(data);
        return ok ? answer : bytes("");
    }

    function _codeLen(string memory, address a) internal view override returns (uint256) {
        return a.code.length;
    }

    function _balance(string memory, address) internal pure override returns (uint256) {
        return 1 ether;
    }

    function _chainOf(string memory) internal view override returns (uint256) {
        return block.chainid;
    }

    function _storage(string memory, address a, bytes32 slot) internal view override returns (bytes memory) {
        return abi.encode(vm.load(a, slot));
    }

    function _scannedTokens(Env memory) internal view override returns (address[] memory) {
        return _logged;
    }

    // ---- entry points for the tests

    function verify(Env memory e) external returns (bool) {
        return _verifyAll(e);
    }

    function checkVaultOnly(Env memory e) external {
        _checkVault(e);
    }

    function baseList(Env memory e) external returns (address[] memory) {
        return _vaultBaseList(e);
    }

    function deploy(VaultConfig memory c, BaseSlot[] memory slots) external returns (MoochVault v) {
        c.owner = address(this);
        v = _deployVault(c);
        for (uint256 i = 1; i < slots.length; i++) {
            _addBase(v, slots[i], c.remoteToken, c.localToken, 18, defaultLimits());
        }
    }

    function exec(address target, bytes calldata data) external {
        (bool ok,) = target.call(data);
        require(ok, "owner call failed");
    }

    function withBase(Env memory e, uint256 i) external pure returns (address, address) {
        Env memory c = _withBase(e, i);
        require(c.bases.length == e.bases.length);
        return (c.originBase, e.originBase);
    }

    function slotCount(bool[5] memory o, bool[5] memory l) external pure returns (uint256, string memory) {
        return _slotCount(o, l);
    }

    function slotsRefusal(BaseSlot[] memory s, address ot, address lt) external pure returns (string memory) {
        return _slotsRefusal(s, ot, lt);
    }

    function watchedRefusal(address[] memory w, BaseSlot[] memory s, address ot) external pure returns (string memory) {
        return _watchedRefusal(w, s, ot);
    }

    function basesRefusal(address[] memory v, bool[] memory a, BaseSlot[] memory s)
        external
        pure
        returns (string memory, address)
    {
        return _vaultBasesRefusal(v, a, s);
    }

    function tokensToWatch(BaseSlot[] memory s, address ot) external pure returns (address[] memory) {
        return _tokensToWatch(s, ot);
    }

    function pickDeployer(address declared, address fromKey) external pure returns (address, string memory) {
        return _pickDeployer(declared, fromKey);
    }
}

contract MoochDeployMultiTest is V4Fixture {
    IPoolManager pm;
    TestRouter router;
    PriceTool tool;
    MultiHarness h;
    FakeWatcher watcher;
    MoochVault vault;
    address mm = makeAddr("mm");
    address leader = makeAddr("leader");
    address proxy;

    MockERC20 localToken;
    MockERC20 originToken;
    MockERC20[4] localBase;
    MockERC20[4] originBase;

    uint256 constant OWN = 4 ether; // 80 times the 0.05 exposure cap at price 1

    function setUp() public {
        pm = _deployPoolManager();
        router = new TestRouter(pm);
        tool = new PriceTool(pm);
        h = new MultiHarness();
        watcher = new FakeWatcher();
        proxy = address(new FakeWatcher()); // only needs code
        localToken = _mock("T");
        originToken = _mock("oT");
        for (uint256 i = 0; i < 4; i++) {
            localBase[i] = _mock("B");
            originBase[i] = _mock("oB");
            _pool(address(localBase[i]), address(localToken), 1000, 30_000, OWN);
            _pool(address(originBase[i]), address(originToken), 60, 6_000, OWN);
        }
        _build(4);
    }

    // ------------------------------------------------------------------ fixture

    function _mock(string memory s) internal returns (MockERC20 t) {
        t = _token(s, 18);
        _fund(t, mm, address(router), 1e30);
    }

    function _pool(address a, address b, int24 spacing, int24 width, uint256 liquidity) internal {
        PoolKey memory k = _key(a, b, 3000, spacing);
        pm.initialize(k, SQRT_1_1);
        vm.prank(mm);
        router.modify(k, -width, width, int256(liquidity));
    }

    function _slots(uint256 n) internal view returns (MoochDeploy.BaseSlot[] memory s) {
        s = new MoochDeploy.BaseSlot[](n);
        for (uint256 i = 0; i < n; i++) {
            s[i] = MoochDeploy.BaseSlot(address(originBase[i]), address(localBase[i]), 3000, 60, 3000, 1000);
        }
    }

    /// @dev A vault with `n` bases, and a watcher that follows exactly them and the token.
    function _build(uint256 n) internal {
        MultiHarness.VaultConfig memory c;
        c.callbackProxy = proxy;
        c.watcher = address(watcher);
        c.poolManager = address(pm);
        c.leader = leader;
        c.localBase = address(localBase[0]);
        c.remoteBase = address(originBase[0]);
        c.baseDecimals = 18;
        c.localToken = address(localToken);
        c.remoteToken = address(originToken);
        c.tokenDecimals = 18;
        c.fee = 3000;
        c.tickSpacing = 1000;
        c.limits = h.defaultLimits();
        vault = h.deploy(c, _slots(n));
        watcher.set(address(h), leader, address(pm), block.chainid);
        watcher.follow(h.tokensToWatch(_slots(n), address(originToken)));
    }

    function _env(uint256 n) internal view returns (Live.Env memory e) {
        e.reactiveChain = block.chainid;
        e.originChain = block.chainid;
        e.destChain = block.chainid;
        e.deployer = address(h);
        e.leader = leader;
        e.originPm = address(pm);
        e.originToken = address(originToken);
        e.localPm = address(pm);
        e.localToken = address(localToken);
        e.proxy = proxy;
        e.decimals = 18;
        e.watcher = address(watcher);
        e.vault = address(vault);
        e.callbackGas = 800_000;
        e.minWatcherBalance = 0.5 ether;
        e.priceBps = 150;
        e.bases = _slots(n);
        e.originBase = e.bases[0].originBase;
        e.localBase = e.bases[0].localBase;
        e.originFee = 3000;
        e.originTs = 60;
        e.localFee = 3000;
        e.localTs = 1000;
    }

    function _owner(bytes memory data) internal {
        h.exec(address(vault), data);
    }

    function _noGo(Live.Env memory e, string memory why) internal {
        vm.expectRevert(bytes(why));
        h.verify(e);
    }

    function _named(string memory why, address who) internal pure returns (string memory) {
        return string.concat("NO-GO: ", why, ": ", vm.toString(who));
    }

    // ------------------------------------------------------------------ the whole check over four bases

    function test_multi_fourBasesPass() public {
        assertFalse(h.verify(_env(4)), "ready to bind");
    }

    function test_multi_oneBaseStillPasses() public {
        _build(1);
        assertFalse(h.verify(_env(1)));
    }

    /// @dev The storage slot the script reads is the vault's list of bases: the real vault answers with exactly them.
    function test_multi_theStorageSlotHoldsTheVaultsBases() public {
        address[] memory list = h.baseList(_env(4));
        assertEq(list.length, 4);
        for (uint256 i = 0; i < 4; i++) {
            assertEq(list[i], address(originBase[i]));
        }
        _build(2);
        assertEq(h.baseList(_env(2)).length, 2);
    }

    function test_multi_aBaseTheEnvironmentDoesNotDeclareIsNoGo() public {
        Live.Env memory e = _env(3);
        watcher.follow(h.tokensToWatch(e.bases, e.originToken));
        _noGo(e, _named("the vault has an active base that the environment does not declare", address(originBase[3])));
    }

    function test_multi_aDeclaredBaseTheVaultLacksIsNoGo() public {
        _build(3);
        Live.Env memory e = _env(4);
        watcher.follow(h.tokensToWatch(e.bases, e.originToken));
        _noGo(e, _named("a declared base is not an active base of the vault", address(originBase[3])));
    }

    function test_multi_everyBasesLimitsAreCompared() public {
        for (uint256 i = 0; i < 4; i++) {
            uint256 snap = vm.snapshotState();
            MoochVault.Limits memory l = h.defaultLimits();
            l.perTradeCap = 0.011 ether;
            _owner(abi.encodeCall(vault.setLimits, (address(originBase[i]), l)));
            _noGo(_env(4), "NO-GO: vault limits differ from defaultLimits()");
            vm.revertToState(snap);
        }
    }

    function test_multi_aShallowPoolOnTheLastBaseIsRefused() public {
        PoolKey memory k = _key(address(localBase[3]), address(localToken), 3000, 1000);
        vm.prank(mm);
        router.modify(k, -30_000, 30_000, -int256(OWN - 1 ether));
        _noGo(_env(4), "REFUSED: the pool is shallower than 40 times the holding cap at the spot");
    }

    function test_multi_anEmptyOriginPoolOfTheThirdBaseIsNoGo() public {
        vm.prank(mm);
        router.modify(_key(address(originBase[2]), address(originToken), 3000, 60), -6_000, 6_000, -int256(OWN));
        _noGo(_env(4), "NO-GO: the origin pool has no liquidity");
    }

    function test_multi_aPriceGapOnTheThirdBaseIsNoGo() public {
        tool.moveTo(_key(address(localBase[2]), address(localToken), 3000, 1000), TickMath.getSqrtPriceAtTick(300));
        try h.verify(_env(4)) {
            fail();
        } catch Error(string memory why) {
            assertTrue(vm.contains(why, "NO-GO: base 3: the two pools' prices differ by"), why);
        }
    }

    function test_multi_aPoolSettingThatDiffersOnTheSecondBaseIsNoGo() public {
        Live.Env memory e = _env(4);
        e.bases[1].localFee = 500;
        _noGo(e, "NO-GO: vault's pool for the token differs from LOCAL_POOL_FEE and spacing");
    }

    function test_multi_aRemovedBase() public {
        _owner(abi.encodeCall(vault.removeBase, (address(originBase[3]))));
        _noGo(_env(4), _named("a declared base is not an active base of the vault", address(originBase[3])));
        // not declared and not watched: the vault does not mirror against it, so it is allowed (its pool is inert)
        Live.Env memory e = _env(3);
        watcher.follow(h.tokensToWatch(e.bases, e.originToken));
        h.verify(e);
    }

    // ------------------------------------------------------------------ pools nobody declared

    /// @dev A second token with its own pool against base 3.
    function _secondToken() internal returns (address remote) {
        MockERC20 other = _mock("X");
        _pool(address(localBase[2]), address(other), 1000, 30_000, OWN);
        remote = makeAddr("origin X");
        _owner(
            abi.encodeCall(vault.configureToken, (remote, address(other), 18, address(originBase[2]), 3000, int24(1000)))
        );
    }

    function _poolRefusal(address remote) internal view returns (string memory) {
        return string.concat(
            "NO-GO: the vault has a pool the environment does not declare: token ",
            vm.toString(remote),
            " against base ",
            vm.toString(address(originBase[2]))
        );
    }

    /// @dev Watched, so it could trade. The watcher's token set is then not the declared one, which is refused first by the
    ///      watcher check; the pool sweep is what catches it when only the vault is checked.
    function test_multi_aWatchedUndeclaredTokensPoolIsNoGo() public {
        address remote = _secondToken();
        address[] memory five = h.tokensToWatch(_slots(4), address(originToken));
        address[] memory six = new address[](6);
        for (uint256 i = 0; i < 5; i++) {
            six[i] = five[i];
        }
        six[5] = remote;
        watcher.follow(six);
        _noGo(_env(4), "NO-GO: watcher does not follow exactly the declared bases and the token");
        vm.expectRevert(bytes(_poolRefusal(remote)));
        h.checkVaultOnly(_env(4));
    }

    function test_multi_anUnwatchedTokensPoolIsFoundOnlyThroughTheLogs() public {
        address remote = _secondToken();
        h.verify(_env(4)); // nothing watches it: it cannot trade, and state cannot list it
        address[] memory logged = new address[](2);
        logged[0] = address(originToken);
        logged[1] = remote;
        h.setLogged(logged);
        Live.Env memory e = _env(4);
        h.verify(e); // without VAULT_FROM_BLOCK the logs are not read
        e.vaultFromBlock = 1;
        _noGo(e, _poolRefusal(remote));
        _owner(abi.encodeCall(vault.removePool, (remote, address(originBase[2]))));
        h.verify(e);
    }

    // ------------------------------------------------------------------ the pure rules

    function _flags(uint256 mask) internal pure returns (bool[5] memory f) {
        for (uint256 i = 0; i < 5; i++) {
            f[i] = mask & (1 << i) != 0;
        }
    }

    function test_rules_slotCount() public view {
        uint256[4] memory good = [uint256(1), 3, 7, 15];
        for (uint256 i = 0; i < 4; i++) {
            (uint256 n, string memory why) = h.slotCount(_flags(good[i]), _flags(good[i]));
            assertEq(n, i + 1);
            assertEq(why, "");
        }
        (, string memory w) = h.slotCount(_flags(31), _flags(31));
        assertEq(w, "at most 4 bases: the vault refuses a fifth");
        (, w) = h.slotCount(_flags(5), _flags(5));
        assertEq(w, "bases must be numbered without a gap");
        (, w) = h.slotCount(_flags(3), _flags(1));
        assertEq(w, "every base needs both ORIGIN_BASE_<n> and LOCAL_BASE_<n>");
        (, w) = h.slotCount(_flags(0), _flags(0));
        assertEq(w, "ORIGIN_BASE and LOCAL_BASE are required");
    }

    function test_rules_slotsRefusal() public view {
        address ot = address(originToken);
        address lt = address(localToken);
        assertEq(h.slotsRefusal(_slots(4), ot, lt), "");
        assertEq(h.slotsRefusal(new MoochDeploy.BaseSlot[](0), ot, lt), "between 1 and 4 bases are needed");
        assertEq(h.slotsRefusal(new MoochDeploy.BaseSlot[](5), ot, lt), "between 1 and 4 bases are needed");
        MoochDeploy.BaseSlot[] memory s = _slots(3);
        s[2].originBase = s[0].originBase;
        assertEq(h.slotsRefusal(s, ot, lt), "two bases have the same ORIGIN_BASE");
        s = _slots(3);
        s[2].localBase = s[1].localBase;
        assertEq(h.slotsRefusal(s, ot, lt), "two bases have the same LOCAL_BASE");
        s = _slots(2);
        s[1].originBase = ot;
        assertEq(h.slotsRefusal(s, ot, lt), "a base is the token itself");
        s = _slots(2);
        s[1].localBase = address(0);
        assertEq(h.slotsRefusal(s, ot, lt), "a base address is zero");
    }

    function test_rules_watched() public view {
        MoochDeploy.BaseSlot[] memory s = _slots(2);
        address ot = address(originToken);
        address[] memory w = h.tokensToWatch(s, ot);
        assertEq(w.length, 3);
        assertEq(w[2], ot);
        (w[0], w[2]) = (w[2], w[0]);
        assertEq(h.watchedRefusal(w, s, ot), "", "order does not matter");
        w[1] = w[0];
        assertEq(h.watchedRefusal(w, s, ot), "watcher's tokens are not the declared ORIGIN_BASEs and ORIGIN_TOKEN");
        assertEq(h.watchedRefusal(new address[](2), s, ot), "watcher does not follow exactly the declared bases and the token");
    }

    function test_rules_vaultBases() public view {
        MoochDeploy.BaseSlot[] memory s = _slots(2);
        address[] memory on = new address[](3);
        bool[] memory active = new bool[](3);
        on[0] = s[1].originBase;
        on[1] = s[0].originBase;
        on[2] = address(0xdead);
        (active[0], active[1]) = (true, true);
        (string memory why, address who) = h.basesRefusal(on, active, s);
        assertEq(why, "", "an undeclared base that was removed is allowed");
        active[2] = true;
        (why, who) = h.basesRefusal(on, active, s);
        assertEq(who, address(0xdead));
        active[2] = false;
        active[1] = false;
        (why, who) = h.basesRefusal(on, active, s);
        assertEq(why, "a declared base is not an active base of the vault");
        assertEq(who, s[0].originBase);
    }

    function test_rules_withBaseCopies() public view {
        (address copied, address original) = h.withBase(_env(4), 2);
        assertEq(copied, address(originBase[2]));
        assertEq(original, address(originBase[0]), "the environment itself is untouched");
    }

    function test_rules_deployer() public view {
        (address who, string memory why) = h.pickDeployer(address(1), address(0));
        assertEq(who, address(1));
        assertEq(why, "");
        (who, why) = h.pickDeployer(address(0), address(2));
        assertEq(who, address(2));
        (who, why) = h.pickDeployer(address(2), address(2));
        assertEq(why, "");
        (, why) = h.pickDeployer(address(1), address(2));
        assertEq(why, "DEPLOYER_ADDRESS is not the address of PRIVATE_KEY");
        (, why) = h.pickDeployer(address(0), address(0));
        assertEq(why, "set PRIVATE_KEY, or DEPLOYER_ADDRESS for check()");
    }
}
