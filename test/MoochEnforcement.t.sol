// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.29;

import {TickMath} from "v4-core/libraries/TickMath.sol";
import {FullMath} from "v4-core/libraries/FullMath.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {IPayable} from "reactive-lib-omni/interfaces/IPayable.sol";

import {MoochVault} from "../src/MoochVault.sol";
import {MoochDeploy} from "../script/MoochDeploy.s.sol";
import {GasPathFixture} from "./utils/GasPathFixture.sol";
import {MockERC20} from "./utils/MockERC20.sol";
import {MoochVaultAnyPool} from "./utils/MoochVaultAnyPool.sol";

/// @dev The deploy script's wiring, reached from a test.
contract DeployHarness is MoochDeploy {
    function deploy(VaultConfig memory c) external returns (MoochVault) {
        return _deployVault(c);
    }
}

/// @dev The containment rules, tested against the REAL `MoochVault` only: each rule at its boundary, on every path that can
///      set it, including after deployment; and what the rules are for, that no accepted setting lets one exit attempt
///      move the price a whole tick spacing.
contract MoochEnforcementTest is GasPathFixture {
    uint256 internal constant L = 1e20;
    int24 internal constant S = 1000;

    function setUp() public {
        realVault = true;
    }

    function _ready() internal {
        _setupSpacing(L, true, 3000, S);
    }

    /// @dev A new token with an initialized pool against WETH at `fee` and `spacing`.
    function _newPool(uint24 fee, int24 spacing) internal returns (address local, address remote) {
        local = address(_token("N", 18));
        remote = address(uint160(local) ^ uint160(0xABCDEF));
        pm.initialize(_key(address(weth), local, fee, spacing), SQRT_1_1);
    }

    function _register(address local, address remote, address base, uint24 fee, int24 spacing) internal {
        vm.prank(owner);
        vault.configureToken(remote, local, 18, base, fee, spacing);
    }

    function _refused(address local, address remote, address base, uint24 fee, int24 spacing) internal {
        vm.prank(owner);
        vm.expectRevert(MoochVault.OutsideContainment.selector);
        vault.configureToken(remote, local, 18, base, fee, spacing);
    }

    function _registered(address remote, address base) internal view returns (bool active) {
        (,, active) = vault.pools(remote, base);
    }

    // ------------------------------------------------------------------ tick spacing and fee

    function test_enforce_spacing999Refused_1000Accepted() public {
        _ready();
        (address a, address ra) = _newPool(3000, 999);
        _refused(a, ra, rWeth, 3000, 999);
        assertFalse(_registered(ra, rWeth));
        (address b, address rb) = _newPool(3000, 1000);
        _register(b, rb, rWeth, 3000, 1000);
        assertTrue(_registered(rb, rWeth));
        (address c, address rc) = _newPool(3000, 32767);
        _register(c, rc, rWeth, 3000, 32767);
        assertTrue(_registered(rc, rWeth), "any wider spacing is accepted");
    }

    function test_enforce_theStandardTiersAreRefused() public {
        _ready();
        uint24[4] memory fees = [uint24(100), 500, 3000, 10_000];
        int24[4] memory spacings = [int24(1), 10, 60, 200];
        for (uint256 i = 0; i < 4; i++) {
            (address t, address r) = _newPool(fees[i], spacings[i]);
            _refused(t, r, rWeth, fees[i], spacings[i]);
        }
    }

    function test_enforce_fee1189Refused_1190Accepted() public {
        _ready();
        (address a, address ra) = _newPool(1189, S);
        _refused(a, ra, rWeth, 1189, S);
        assertFalse(_registered(ra, rWeth));
        (address b, address rb) = _newPool(1190, S);
        _register(b, rb, rWeth, 1190, S);
        assertTrue(_registered(rb, rWeth));
        (address c, address rc) = _newPool(0, S);
        _refused(c, rc, rWeth, 0, S);
    }

    /// @dev v4 gives a hookless pool no dynamic fee, so the fee checked at registration is the fee for good. The flag
    ///      itself is a large number that passes the fee floor, and there is no pool it could name.
    function test_enforce_aDynamicFeePoolCannotExistWithoutAHook() public {
        _ready();
        MockERC20 t = _token("D", 18);
        PoolKey memory key = _key(address(weth), address(t), 0x800000, S);
        vm.expectRevert();
        pm.initialize(key, SQRT_1_1);
        vm.prank(owner);
        vm.expectRevert(MoochVault.PoolNotInitialized.selector);
        vault.configureToken(makeAddr("rD"), address(t), 18, rWeth, 0x800000, S);
    }

    /// @dev After deployment, every way of adding a pool: the same token on another pool, and the same token against a
    ///      second base. A refusal leaves what was there.
    function test_enforce_aPoolCannotBeReplacedOrAddedOutsideTheRules() public {
        _ready();
        pm.initialize(_key(address(weth), address(tok), 3000, 60), SQRT_1_1);
        _refused(address(tok), rTok, rWeth, 3000, 60);
        (uint24 fee, int24 spacing, bool active) = vault.pools(rTok, rWeth);
        assertTrue(active);
        assertEq(fee, 3000);
        assertEq(spacing, S, "the pool in use is unchanged");

        MockERC20 usd = _token("USD", 18);
        address rUsd = makeAddr("rUsd");
        vm.prank(owner);
        vault.configureBase(rUsd, address(usd), 18, _limits(1e18));
        pm.initialize(_key(address(usd), address(tok), 500, S), SQRT_1_1);
        pm.initialize(_key(address(usd), address(tok), 3000, 60), SQRT_1_1);
        _refused(address(tok), rTok, rUsd, 500, S);
        _refused(address(tok), rTok, rUsd, 3000, 60);
        assertFalse(_registered(rTok, rUsd));
        pm.initialize(_key(address(usd), address(tok), 3000, S), SQRT_1_1);
        _register(address(tok), rTok, rUsd, 3000, S);
        assertTrue(_registered(rTok, rUsd));
    }

    function test_enforce_aRefusedTokenLeavesNoTrace() public {
        _ready();
        (address a, address ra) = _newPool(3000, 60);
        _refused(a, ra, rWeth, 3000, 60);
        (address local, bool active) = vault.tokens(ra);
        assertEq(local, address(0));
        assertFalse(active);
        // the same token can then be added on a pool that qualifies, under another remote address too
        pm.initialize(_key(address(weth), a, 3000, S), SQRT_1_1);
        _register(a, makeAddr("other remote"), rWeth, 3000, S);
    }

    // ------------------------------------------------------------------ slippage

    function _with(uint16 buy, uint16 exit) internal pure returns (MoochVault.Limits memory l) {
        l = _limits(L / 200);
        l.maxSlippageBps = buy;
        l.exitSlippageBps = exit;
    }

    function _exitSlippageNow() internal view returns (uint16 buy, uint16 exit) {
        (buy,,,, exit,,,,,,,) = vault.limits(rWeth);
    }

    function test_enforce_exitSlippage501Refused_500Accepted_onSetLimits() public {
        _ready();
        MoochVault.Limits memory l = _with(300, 501);
        vm.prank(owner);
        vm.expectRevert(MoochVault.InvalidLimits.selector);
        vault.setLimits(rWeth, l);
        (, uint16 exit) = _exitSlippageNow();
        assertEq(exit, 500, "unchanged");
        l = _with(300, 499);
        vm.prank(owner);
        vault.setLimits(rWeth, l);
        l = _with(300, 500);
        vm.prank(owner);
        vault.setLimits(rWeth, l);
        (, exit) = _exitSlippageNow();
        assertEq(exit, 500);
        l = _with(300, 1000);
        vm.prank(owner);
        vm.expectRevert(MoochVault.InvalidLimits.selector);
        vault.setLimits(rWeth, l);
    }

    function test_enforce_buySlippage501Refused_500Accepted() public {
        _ready();
        // with a buy tolerance of 501 no exit tolerance is acceptable: 501 is over the cap, 500 is tighter than the buy
        MoochVault.Limits memory l = _with(501, 501);
        vm.prank(owner);
        vm.expectRevert(MoochVault.InvalidLimits.selector);
        vault.setLimits(rWeth, l);
        l = _with(501, 500);
        vm.prank(owner);
        vm.expectRevert(MoochVault.InvalidLimits.selector);
        vault.setLimits(rWeth, l);
        l = _with(500, 500);
        vm.prank(owner);
        vault.setLimits(rWeth, l);
        (uint16 buy,) = _exitSlippageNow();
        assertEq(buy, 500);
    }

    function _perToken(uint16 buy, uint16 perToken, uint16 exit) internal pure returns (MoochVault.Limits memory l) {
        l = _with(buy, exit);
        l.perTokenMaxSlippageBps = perToken;
    }

    function _refusedLimits(MoochVault.Limits memory l) internal {
        vm.prank(owner);
        vm.expectRevert(MoochVault.InvalidLimits.selector);
        vault.setLimits(rWeth, l);
    }

    function test_enforce_perTokenTolerance501Refused_500Accepted_onEveryPath() public {
        _ready();
        MockERC20 usd = _token("USD", 18);
        address rUsd = makeAddr("rUsd");
        uint16[2] memory wide = [uint16(501), 1_000];
        for (uint256 i = 0; i < 2; i++) {
            MoochVault.Limits memory l = _perToken(300, wide[i], 500);
            _refusedLimits(l);
            vm.prank(owner);
            vm.expectRevert(MoochVault.InvalidLimits.selector);
            vault.configureBase(rUsd, address(usd), 18, l);
            vm.expectRevert(MoochVault.InvalidLimits.selector);
            this.deployExternally(l);
        }
        (, uint16 perToken,,,,,,,,,,) = vault.limits(rWeth);
        assertEq(perToken, 0, "unchanged");
        vm.startPrank(owner);
        vault.setLimits(rWeth, _perToken(300, 500, 500));
        vault.configureBase(rUsd, address(usd), 18, _perToken(300, 500, 500));
        vault.setLimits(rWeth, _perToken(300, 0, 500));
        vm.stopPrank();
        this.deployExternally(_perToken(300, 500, 500));
    }

    /// @dev What the public getter says is exactly what is enforced: the value is accepted and one more is refused, for
    ///      every slippage field, on every path that sets limits.
    function test_enforce_theGetterIsTheEnforcedCap() public {
        _ready();
        uint16 cap = vault.MAX_SLIPPAGE_BPS();
        assertEq(cap, 500);
        MockERC20 usd = _token("USD", 18);
        address rUsd = makeAddr("rUsd");
        // one over, in each field alone and with the others raised as far as they must be
        MoochVault.Limits[3] memory over =
            [_perToken(300, 0, cap + 1), _perToken(cap + 1, 0, cap + 1), _perToken(300, cap + 1, cap)];
        for (uint256 i = 0; i < 3; i++) {
            _refusedLimits(over[i]);
            vm.prank(owner);
            vm.expectRevert(MoochVault.InvalidLimits.selector);
            vault.configureBase(rUsd, address(usd), 18, over[i]);
            vm.expectRevert(MoochVault.InvalidLimits.selector);
            this.deployExternally(over[i]);
        }
        MoochVault.Limits memory at = _perToken(cap, cap, cap);
        vm.startPrank(owner);
        vault.setLimits(rWeth, at);
        vault.configureBase(rUsd, address(usd), 18, at);
        vm.stopPrank();
        this.deployExternally(at);
    }

    /// @dev The documented no-op that remains: a per-token tolerance wider than the base one, within the cap, changes
    ///      nothing. A tighter one does bind.
    function test_enforce_aPerTokenToleranceWiderThanTheBaseOneDoesNothing() public {
        _ready();
        vm.prank(owner);
        vault.setLimits(rWeth, _perToken(200, 400, 500));
        // the leader got 3 percent more than this pool would give: beyond 2 percent, within 4
        Out memory o = _send(rWeth, rTok, 1e17, (_spot(address(weth), 1e17) * 103) / 100);
        assertEq(o.reason, uint256(MoochVault.SkipReason.GuardTripped), "the base tolerance still binds");
        vm.prank(owner);
        vault.setLimits(rWeth, _perToken(400, 200, 500));
        o = _send(rWeth, rTok, 1e17, (_spot(address(weth), 1e17) * 103) / 100);
        assertEq(o.reason, uint256(MoochVault.SkipReason.GuardTripped), "control: a tighter per-token value binds");
        vm.prank(owner);
        vault.setLimits(rWeth, _perToken(400, 0, 500));
        o = _send(rWeth, rTok, 1e17, (_spot(address(weth), 1e17) * 103) / 100);
        assertTrue(o.traded, "control: 3 percent is within 4");
    }

    function _deployWith(MoochVault.Limits memory l) internal returns (MoochVault) {
        return new MoochVault(IPayable(payable(proxy)), watcherAddr, pm, owner, leader, address(weth), rWeth, 18, l);
    }

    function test_enforce_atConstruction() public {
        _ready();
        MoochVault.Limits memory l = _with(300, 501);
        vm.expectRevert(MoochVault.InvalidLimits.selector);
        this.deployExternally(l);
        l = _with(501, 501);
        vm.expectRevert(MoochVault.InvalidLimits.selector);
        this.deployExternally(l);
        this.deployExternally(_with(500, 500));
    }

    function deployExternally(MoochVault.Limits calldata l) external returns (MoochVault) {
        return _deployWith(l);
    }

    function test_enforce_addingABaseAfterDeployment() public {
        _ready();
        MockERC20 usd = _token("USD", 18);
        address rUsd = makeAddr("rUsd");
        MoochVault.Limits memory l = _with(300, 501);
        vm.prank(owner);
        vm.expectRevert(MoochVault.InvalidLimits.selector);
        vault.configureBase(rUsd, address(usd), 18, l);
        (,, bool active) = vault.bases(rUsd);
        assertFalse(active);
        l = _with(501, 501);
        vm.prank(owner);
        vm.expectRevert(MoochVault.InvalidLimits.selector);
        vault.configureBase(rUsd, address(usd), 18, l);
        l = _with(500, 500);
        vm.prank(owner);
        vault.configureBase(rUsd, address(usd), 18, l);
        (,, active) = vault.bases(rUsd);
        assertTrue(active);
        // reconfiguring an existing base cannot widen it either, and the new base takes only qualifying pools
        l = _with(300, 501);
        vm.prank(owner);
        vm.expectRevert(MoochVault.InvalidLimits.selector);
        vault.configureBase(rUsd, address(usd), 18, l);
        MockERC20 t = _token("N", 18);
        pm.initialize(_key(address(usd), address(t), 3000, 60), SQRT_1_1);
        _refused(address(t), makeAddr("rN"), rUsd, 3000, 60);
    }

    // ------------------------------------------------------------------ the override is test only

    function test_enforce_theSwitchIsNotReachableFromOutside() public {
        _ready();
        string[3] memory calls_ = ["_contained()", "contained()", "isContained()"];
        for (uint256 i = 0; i < 3; i++) {
            (bool ok,) = address(vault).call(abi.encodeWithSignature(calls_[i]));
            assertFalse(ok, "no such external function");
        }
        // the compiled interface of the real contract has no function naming it
        string memory artifact = vm.readFile("out/MoochVault.sol/MoochVault.json");
        string[] memory names = vm.parseJsonKeys(artifact, ".methodIdentifiers");
        bool sawMirror;
        for (uint256 i = 0; i < names.length; i++) {
            assertEq(vm.indexOf(names[i], "ontained"), type(uint256).max, names[i]);
            if (vm.indexOf(names[i], "mirror(") == 0) sawMirror = true;
        }
        assertTrue(sawMirror, "control: the interface was read");
    }

    /// @dev What the deploy script deploys is the unmodified vault: the same runtime code, byte for byte, as `MoochVault`
    ///      built here from the same arguments, and not the test subclass's.
    function test_enforce_theDeployScriptDeploysTheUnmodifiedVault() public {
        _ready();
        DeployHarness script = new DeployHarness();
        MoochDeploy.VaultConfig memory c;
        c.owner = address(script);
        c.callbackProxy = proxy;
        c.watcher = watcherAddr;
        c.poolManager = address(pm);
        c.leader = leader;
        c.localBase = address(weth);
        c.remoteBase = rWeth;
        c.baseDecimals = 18;
        c.localToken = address(tok);
        c.remoteToken = rTok;
        c.tokenDecimals = 18;
        c.fee = 3000;
        c.tickSpacing = S;
        c.limits = script.defaultLimits();
        MoochVault deployed = script.deploy(c);
        vm.prank(address(script));
        MoochVault plain = new MoochVault(
            IPayable(payable(proxy)), watcherAddr, pm, address(script), leader, address(weth), rWeth, 18, c.limits
        );
        vm.prank(address(script));
        MoochVaultAnyPool loose = new MoochVaultAnyPool(
            IPayable(payable(proxy)), watcherAddr, pm, address(script), leader, address(weth), rWeth, 18, c.limits
        );
        assertEq(address(deployed).codehash, address(plain).codehash);
        assertTrue(address(deployed).codehash != address(loose).codehash, "control: the subclass differs");
        // and it enforces: the script's own wiring cannot register a standard-tier pool
        c.tickSpacing = 60;
        pm.initialize(_key(address(weth), address(tok), 3000, 60), SQRT_1_1);
        vm.expectRevert(MoochVault.OutsideContainment.selector);
        script.deploy(c);
    }

    // ------------------------------------------------------------------ what the rules are for

    /// @dev Sell a holding too large for one sale, so that the swap runs to its price limit, and require the square-root
    ///      price to move strictly less than 1,000 ticks' worth. Returns the whole ticks moved.
    function _walk(uint24 fee, uint16 slip, bool t0, int24 start) internal returns (uint256 ticks, bool traded) {
        _setupSpacing(L, t0, fee, S);
        _hold(2_000);
        MoochVault.Limits memory l = _limits(L / 200);
        if (slip < l.maxSlippageBps) l.maxSlippageBps = slip;
        l.exitSlippageBps = slip;
        vm.prank(owner);
        vault.setLimits(rWeth, l);
        tool.moveTo(k, TickMath.getSqrtPriceAtTick(start));
        uint160 before_ = _sqrtNow();
        Out memory o = _sellAt(_pos());
        uint160 after_ = _sqrtNow();
        (uint160 hi, uint160 lo) = before_ > after_ ? (before_, after_) : (after_, before_);
        uint256 ratio = FullMath.mulDiv(lo, 1 << 96, hi);
        assertGt(ratio, TickMath.getSqrtPriceAtTick(-1000), "a whole spacing or more");
        ticks = uint256(int256(-TickMath.getTickAtSqrtPrice(uint160(ratio))));
        traded = o.traded;
    }

    /// @dev The worst corner the rules allow: the lowest fee at the widest tolerance. The swap really runs to the edge.
    function test_enforce_walkAtTheCorner_token0() public {
        (uint256 ticks, bool traded) = _walk(1190, 500, true, 0);
        assertTrue(traded);
        assertGe(ticks, 990);
    }

    function test_enforce_walkAtTheCorner_token1() public {
        (uint256 ticks, bool traded) = _walk(1190, 500, false, 0);
        assertTrue(traded);
        assertGe(ticks, 990);
    }

    function testFuzz_enforce_noAcceptedSettingWalksAWholeSpacing(uint24 fee, uint16 slip, bool t0, int24 start)
        public
    {
        fee = uint24(bound(fee, 1190, 20_000));
        slip = uint16(bound(slip, 1, 500));
        start = int24(bound(start, -3000, 3000));
        _walk(fee, slip, t0, start);
    }
}
