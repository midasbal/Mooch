// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.29;

import {Test, Vm, console2} from "forge-std/Test.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {PoolId} from "v4-core/types/PoolId.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {FullMath} from "v4-core/libraries/FullMath.sol";
import {IPayable} from "reactive-lib-omni/interfaces/IPayable.sol";

import {MoochDeploy} from "../../script/MoochDeploy.s.sol";
import {MoochVault} from "../../src/MoochVault.sol";
import {PROVENANCE_LEGS} from "../../src/interfaces/IMoochVault.sol";
import {MockERC20} from "../utils/MockERC20.sol";
import {PriceTool} from "../utils/PriceTool.sol";
import {TestRouter} from "../utils/TestRouter.sol";
import {V4Fixture} from "../utils/V4Fixture.sol";

contract ContainmentRules is MoochDeploy {
    function refusal(PoolShape memory s, uint24 fee, int24 ts, bool tokenIs0, MoochVault.Limits memory l)
        external
        pure
        returns (string memory)
    {
        return _containmentRefusal(s, fee, ts, tokenIs0, l);
    }

    function ahead(int24 tick, int24 spacing, bool tokenIs0) external pure returns (int24, int24) {
        return _boundariesAhead(tick, spacing, tokenIs0);
    }

    function tickSlot(bytes32 id, int24 tick) external pure returns (bytes32) {
        return _tickSlot(id, tick);
    }
}

/// @dev Stands in for the callback proxy, at its address, on the fork: a CONTRACT that calls the vault with an exact gas
///      allowance, as the real proxy does. Gas is measured around that inner call, so no transaction base cost or test
///      overhead is in the figure.
contract GasForwarder {
    function deliver(address to, bytes calldata data, uint256 gasGiven) external returns (bool ok, uint256 used) {
        uint256 g = gasleft();
        (ok,) = to.call{gas: gasGiven}(data);
        used = g - gasleft();
    }
}

/// @dev Exit gas on a Base Sepolia fork with the DEPLOYED test tokens (SBB as base, SBA as the token), the deployed
///      PoolManager and callback proxy address, and a pool at tick spacing 1,000 created on the fork. The fork is PINNED to
///      the block before the live pool with this key was created, so it needs an RPC that still serves that block. Nothing
///      is sent to a live network: the pool, the vault and the liquidity exist only in the fork. The tokens' open mint funds the parties.
///      Skipped unless `BASE_SEPOLIA_RPC` is set.
///      ISOLATION MUST STAY ON (it is pinned below): it makes each delivery its own transaction. Without it the buys that
///      build the holding share the exit's transaction, overwriting their storage slots is priced far cheaper, and every
///      figure here comes out tens of thousands of gas too low.
/// forge-config: default.isolate = true
contract MoochContainmentGasFork is V4Fixture {
    using StateLibrary for IPoolManager;

    IPoolManager constant PM = IPoolManager(0x05E73354cFDd6745C338b50BcFDfA3Aa6fA03408);
    address constant PROXY = 0x476F44b11F5C942c58f4c8E3d0300E5710743585;
    address constant BASE_TOKEN = 0x5E0D986Ea61693b394f16D2344F0d23bA25b697d; // SBB
    address constant TOKEN = 0x7c0b807dCfA364b26AA9ADa1EAd6F048b2A1da03; // SBA
    bytes32 constant MIRRORED = keccak256("Mirrored(bytes32,bool,address,address,uint256,uint256,bool,uint8)");
    bytes32 constant SKIPPED = keccak256("Skipped(bytes32,uint8,address,address,uint8)");

    int24 constant S = 1000;
    uint24 constant FEE = 3000;
    /// @dev The redeploy of 2026-12-01 created the live SBB/SBA pool at this fee and spacing in Base Sepolia block
    ///      65,995,055. These measurements need to create their own pool there, so they fork the block before it. If the RPC
    ///      no longer serves it, `setUp` fails: it does not skip.
    uint256 constant BEFORE_THE_LIVE_POOL = 65_995_054;
    /// @dev At price 1 the base-side virtual reserve is the liquidity: exactly 40 times the 0.05 exposure cap.
    uint256 constant OWN = 40 * 0.05 ether;

    ContainmentRules rules;
    TestRouter router;
    PriceTool tool;
    MoochVault vault;
    PoolKey k;
    address owner = makeAddr("owner");
    address leader = makeAddr("leader");
    address watcher = makeAddr("watcher");
    address mm = makeAddr("mm");
    address rBase = makeAddr("rBase");
    address rTok = makeAddr("rTok");
    uint256 nonce;

    struct Out {
        bool traded;
        uint256 amountIn;
        uint256 reason;
    }

    function setUp() public {
        string memory rpc = vm.envOr("BASE_SEPOLIA_RPC", string(""));
        if (bytes(rpc).length == 0) vm.skip(true);
        vm.createSelectFork(rpc, BEFORE_THE_LIVE_POOL);
        assertTrue(BASE_TOKEN.code.length > 0 && TOKEN.code.length > 0 && address(PM).code.length > 0);
        assertTrue(BASE_TOKEN < TOKEN, "the deployed tokens' ordering: the base is currency0");
        rules = new ContainmentRules();
        router = new TestRouter(PM);
        tool = new PriceTool(PM);
        _fund(MockERC20(BASE_TOKEN), mm, address(router), 1e30);
        _fund(MockERC20(TOKEN), mm, address(router), 1e30);
        k = _key(BASE_TOKEN, TOKEN, FEE, S);
        (uint160 sqrtP,,,) = PM.getSlot0(k.toId());
        assertEq(sqrtP, 0, "no pool at this fee and spacing exists at the pinned block");
        PM.initialize(k, SQRT_1_1);
    }

    // ------------------------------------------------------------------ setting up

    function _deploy(MoochVault.Limits memory l, uint256 ownLiquidity) internal {
        vm.prank(mm);
        router.modify(k, -30_000, 30_000, int256(ownLiquidity));
        vault = new MoochVault(IPayable(payable(PROXY)), watcher, PM, owner, leader, BASE_TOKEN, rBase, 18, l);
        vm.startPrank(owner);
        vault.configureToken(rTok, TOKEN, 18, rBase, FEE, S);
        vault.setEnabled(true);
        vm.stopPrank();
        MockERC20(BASE_TOKEN).mint(address(vault), 10 ether);
    }

    /// @dev Third-party dust on every spacing from -14,000 to 14,000: every boundary there is initialized.
    function _everyBoundary() internal {
        for (int24 i = -14; i < 14; i++) {
            vm.prank(mm);
            router.modify(k, i * S, (i + 1) * S, 1000);
        }
    }

    function _spot(address tokenIn, uint256 amount) internal view returns (uint256) {
        (uint160 s,,,) = PM.getSlot0(k.toId());
        if (tokenIn == BASE_TOKEN) return FullMath.mulDiv(FullMath.mulDiv(amount, s, 1 << 96), s, 1 << 96);
        return FullMath.mulDiv(FullMath.mulDiv(amount, 1 << 96, s), 1 << 96, s);
    }

    function _read(Vm.Log[] memory logs) internal view returns (Out memory o) {
        o.reason = type(uint256).max;
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].emitter != address(vault)) continue;
            if (logs[i].topics[0] == MIRRORED) {
                o.traded = true;
                (,, o.amountIn,,,) = abi.decode(logs[i].data, (bool, address, uint256, uint256, bool, uint8));
            } else if (logs[i].topics[0] == SKIPPED) {
                o.reason = uint256(logs[i].topics[2]);
            }
        }
    }

    /// @dev Buy the whole exposure cap, one per-trade cap at a time, the price put back to 1 after each.
    function _buyToTheCap() internal {
        (,,,,,, uint256 perTrade,, uint256 exposure,,,) = vault.limits(rBase);
        while (vault.totalCostBasis(BASE_TOKEN) < exposure) {
            uint256 before_ = vault.totalCostBasis(BASE_TOKEN);
            uint256 gets = (_spot(BASE_TOKEN, perTrade) * 995) / 1000;
            vm.prank(PROXY);
            vault.mirror(watcher, keccak256(abi.encode(++nonce)), leader, rBase, rTok, perTrade, gets, PROVENANCE_LEGS);
            require(vault.totalCostBasis(BASE_TOKEN) > before_, "a building buy trades");
            tool.moveTo(k, SQRT_1_1);
            vm.warp(block.timestamp + 3601);
        }
    }

    // ------------------------------------------------------------------ measuring

    function _deliver(uint256 amount, uint256 gets, uint256 gasGiven) internal returns (uint256 used, Out memory o) {
        bytes32 h = keccak256(abi.encode("fork", ++nonce));
        vm.cool(address(vault));
        vm.cool(address(PM));
        vm.cool(BASE_TOKEN);
        vm.cool(TOKEN);
        uint256 fmp;
        assembly {
            fmp := mload(0x40)
        }
        bytes memory data =
            abi.encodeCall(vault.mirror, (watcher, h, leader, rTok, rBase, amount, gets, PROVENANCE_LEGS));
        vm.recordLogs();
        bool ok;
        (ok, used) = GasForwarder(PROXY).deliver(address(vault), data, gasGiven);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        o.reason = type(uint256).max;
        if (ok) {
            Out memory r = _read(logs);
            (o.traded, o.amountIn, o.reason) = (r.traded, r.amountIn, r.reason);
        }
        assembly {
            mstore(0x40, fmp)
        }
    }

    /// @dev Deliver the leader's full exit with 520,000, then find the smallest delivery that still sells, in steps of 1,000.
    function _measure(string memory label) internal returns (bool traded, uint256 sold, uint256 held) {
        vm.etch(PROXY, address(new GasForwarder()).code);
        uint256 amount = vault.leaderPosition(rTok);
        uint256 gets = (_spot(TOKEN, amount) * 995) / 1000;
        held = vault.inventory(BASE_TOKEN, TOKEN);
        (, int24 before_,,) = _slot();
        uint256 snap = vm.snapshotState();
        (uint256 used, Out memory o) = _deliver(amount, gets, 520_000);
        (traded, sold) = (o.traded, o.amountIn);
        (, int24 after_,,) = _slot();
        console2.log(label);
        console2.log("  traded at 520,000 / gas used", traded, used);
        if (!traded) {
            console2.log("  skip reason", o.reason);
            return (traded, sold, held);
        }
        console2.log("  percent of the holding sold / ticks moved", (sold * 100) / held, _abs(int256(after_) - before_));
        console2.log("  a boundary lies between the start and end ticks", _floorDiv(before_) != _floorDiv(after_));
        uint256 least = 520_000;
        for (uint256 g = 519_000; g >= 250_000; g -= 1_000) {
            vm.revertToState(snap);
            snap = vm.snapshotState();
            (, o) = _deliver(amount, gets, g);
            if (!o.traded) break;
            least = g;
        }
        console2.log("  smallest delivery that sells", least);
        vm.revertToState(snap);
    }

    /// @dev One delivery, counting the swap attempts it makes.
    function _fullExitTakes(uint64 attempts) internal {
        vm.etch(PROXY, address(new GasForwarder()).code);
        uint256 amount = vault.leaderPosition(rTok);
        uint256 gets = (_spot(TOKEN, amount) * 995) / 1000;
        vm.expectCall(address(vault), abi.encodeWithSelector(vault.executeSwap.selector), attempts);
        (, Out memory o) = _deliver(amount, gets, 520_000);
        assertTrue(o.traded);
    }

    function _slot() internal view returns (uint160 s, int24 t, uint24 p, uint24 l) {
        return PM.getSlot0(k.toId());
    }

    function _abs(int256 x) internal pure returns (uint256) {
        return uint256(x < 0 ? -x : x);
    }

    function _floorDiv(int24 t) internal pure returns (int24 q) {
        q = t / S;
        if (t < 0 && t % S != 0) q--;
    }

    /// @dev Selling the token (currency1) raises the tick, so "90 ticks short of a boundary" is tick -90.
    function _spotAt(int24 tick) internal {
        tool.moveTo(k, TickMath.getSqrtPriceAtTick(tick));
    }

    // ------------------------------------------------------------------ the demo as it will be deployed

    function _demo() internal {
        _deploy(rules.defaultLimits(), OWN);
        _assertAccepted();
        _buyToTheCap();
        _everyBoundary();
    }

    /// @dev The pool the measurements run on is one the deploy script accepts, at exactly the minimum depth.
    function _assertAccepted() internal view {
        MoochDeploy.PoolShape memory s;
        PoolId id = k.toId();
        (s.sqrtP, s.tick,,) = PM.getSlot0(id);
        s.liquidity = PM.getLiquidity(id);
        (int24 near, int24 far) = rules.ahead(s.tick, S, false);
        s.netNear = int128(int256(uint256(PM.extsload(rules.tickSlot(PoolId.unwrap(id), near))) >> 128));
        s.netFar = int128(int256(uint256(PM.extsload(rules.tickSlot(PoolId.unwrap(id), far))) >> 128));
        assertEq(rules.refusal(s, FEE, S, false, rules.defaultLimits()), "");
    }

    function _demoCase(int24 spot, string memory label) internal {
        _demo();
        _spotAt(spot);
        (bool traded, uint256 sold, uint256 held) = _measure(label);
        assertTrue(traded, "sells within the 520,000 the vault receives");
        assertEq(sold, held, "the whole holding");
    }

    function test_forkGas_demoExit_noBoundaryOnTheWalk() public {
        _demoCase(-700, "demo full exit, no boundary on the walk");
    }

    function test_forkGas_demoExit_crossingABoundary() public {
        _demoCase(-90, "demo full exit, crossing a boundary");
    }

    function test_forkGas_demoExit_takesOneAttempt() public {
        _demo();
        _spotAt(-90);
        _fullExitTakes(1);
    }

    function test_forkGas_demoExit_noBoundary_takesOneAttempt() public {
        _demo();
        _spotAt(-700);
        _fullExitTakes(1);
    }

    function test_forkGas_containedExit_everyFeature_takesOneAttempt() public {
        _demo();
        _heaviest();
        _spotAt(-90);
        _fullExitTakes(1);
    }

    function test_forkGas_outsideContainment_everyFeature_takesTwoAttempts() public {
        _outside(true);
        _fullExitTakes(2);
    }

    /// @dev Add base `i` (a mock) with its own pool against the real token, and BUY the token against it, so that an exit
    ///      has a residual to report for this base too. A base that holds nothing costs almost nothing.
    function _holdingBase(uint256 i) internal {
        MockERC20 local = new MockERC20("B", "B", 18);
        address remote = address(uint160(0xBA5E000 + i));
        _fund(local, mm, address(router), 1e33);
        PoolKey memory key = _key(address(local), TOKEN, FEE, S);
        PM.initialize(key, SQRT_1_1);
        vm.prank(mm);
        router.modify(key, -30_000, 30_000, int256(OWN));
        MoochVault.Limits memory l = rules.defaultLimits();
        vm.startPrank(owner);
        vault.configureBase(remote, address(local), 18, l);
        vault.configureToken(rTok, TOKEN, 18, remote, FEE, S);
        vm.stopPrank();
        local.mint(address(vault), 1 ether);
        bytes32 h = keccak256(abi.encode("hold", i));
        vm.prank(PROXY);
        vault.mirror(watcher, h, leader, remote, rTok, 0.01 ether, 0.0099 ether, PROVENANCE_LEGS);
        assertGt(vault.inventory(address(local), TOKEN), 0, "holds the token against this base");
    }

    /// @dev The heaviest bookkeeping the vault allows: the most bases (4), EVERY one holding the token, the leader floor on
    ///      and the low-ETH signal firing.
    function _heaviest() internal {
        for (uint256 i = 2; i <= 4; i++) {
            _holdingBase(i);
        }
        MoochVault.Limits memory l = rules.defaultLimits();
        l.exitLeaderFloorBps = 1_000;
        vm.prank(owner);
        vault.setLimits(rBase, l);
        vm.deal(address(vault), 2);
        vm.prank(owner);
        vault.setEthLowThreshold(2);
        vm.prank(PROXY);
        vault.pay(1);
    }

    /// @dev Every delivery from `from` to `to`, in steps of 250, trades or reports a skip: none reverts as a whole.
    function _noWholeRevert(string memory label, uint256 from, uint256 to) internal {
        vm.etch(PROXY, address(new GasForwarder()).code);
        uint256 amount = vault.leaderPosition(rTok);
        uint256 gets = (_spot(TOKEN, amount) * 995) / 1000;
        uint256 snap = vm.snapshotState();
        uint256 least;
        for (uint256 g = from; g <= to; g += 250) {
            (, Out memory o) = _deliver(amount, gets, g);
            assertTrue(o.traded || o.reason != type(uint256).max, "the whole callback reverted");
            if (o.traded && least == 0) least = g;
            vm.revertToState(snap);
            snap = vm.snapshotState();
        }
        assertGt(least, from, "the sweep crossed the smallest delivery that trades");
        console2.log(label);
        console2.log("  no whole revert; smallest delivery that sells (to 250)", least);
    }

    function test_forkGas_fourBasesAllHolding_contained_noWholeRevert() public {
        _demo();
        _heaviest();
        _spotAt(-90);
        _noWholeRevert("SWEEP contained, 4 bases all holding", 300_000, 520_000);
    }

    function test_forkGas_fourBasesAllHolding_twoAttempts_noWholeRevert() public {
        _outside(true);
        _noWholeRevert("SWEEP outside the depth rule, two attempts, 4 bases all holding", 380_000, 600_000);
    }

    function test_forkGas_containedExit_everyExitFeatureFourBasesAllHolding() public {
        _demo();
        _heaviest();
        _spotAt(-90);
        (bool traded, uint256 sold, uint256 held) =
            _measure("contained exit with every exit feature, 4 bases all holding, crossing a boundary");
        assertTrue(traded);
        assertEq(sold, held);
    }

    // ------------------------------------------------------------------ outside the containment, for the record

    /// @dev A holding too large for one sale (20 percent of the reserve) on uneven liquidity: two attempts, each crossing
    ///      the boundary. The containment keeps the demo out of this; measured to show what is left if it were not.
    function _outside(bool heaviest) internal {
        MoochVault.Limits memory l = rules.defaultLimits();
        l.perTradeCap = 0.05 ether;
        l.maxOpenExposure = 0.4 ether;
        l.rollingWindowBuyCap = 0.4 ether;
        _deploy(l, OWN);
        _buyToTheCap();
        _everyBoundary();
        if (heaviest) {
            _heaviest(); // resets the limits to the defaults, with the leader floor on: tolerances are the same
        }
        vm.prank(mm);
        router.modify(k, 0, 3000, int256(3 * OWN)); // much deeper beyond the boundary
        _spotAt(-300);
    }

    function test_forkGas_outsideContainment_twoAttempts() public {
        _outside(false);
        (bool traded,,) = _measure("OUTSIDE containment: two attempts crossing a boundary, 1 base");
        assertTrue(traded);
    }

    function test_forkGas_outsideContainment_itDoesTakeTwoAttempts() public {
        _outside(false);
        _fullExitTakes(2);
    }

    /// @dev Outside the depth rule, with the heaviest bookkeeping: it still trades within the watcher's minimum request.
    function test_forkGas_outsideContainment_twoAttemptsEveryFeatureFourBasesAllHolding() public {
        _outside(true);
        (bool traded,,) = _measure("OUTSIDE containment: two attempts crossing a boundary, every exit feature, 4 bases all holding");
        assertTrue(traded);
    }
}
