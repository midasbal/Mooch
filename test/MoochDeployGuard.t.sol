// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.29;

import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {PoolId} from "v4-core/types/PoolId.sol";

import {MoochDeploy, Live} from "../script/MoochDeploy.s.sol";
import {MoochVault} from "../src/MoochVault.sol";
import {MoochWatcher} from "../src/MoochWatcher.sol";
import {GasPathFixture} from "./utils/GasPathFixture.sol";
import {MockERC20} from "./utils/MockERC20.sol";
import {IPayable} from "reactive-lib-omni/interfaces/IPayable.sol";

/// @dev The deploy script's containment check, reached through a harness.
contract GuardHarness is MoochDeploy {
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

    function anExitCanFill(uint24 fee, uint16 slip) external pure returns (bool) {
        return _anExitCanFill(fee, slip);
    }
}

/// @dev The LIVE script's `check()` code for the vault's limits, its RPC reads answered by a vault deployed here.
contract CheckHarness is Live {
    uint256 internal fakeCap; // 0: the vault answers for itself

    function setFakeCap(uint256 cap) external {
        fakeCap = cap;
    }

    function _call(string memory, address to, bytes memory data) internal view override returns (bytes memory) {
        if (fakeCap != 0 && bytes4(data) == bytes4(keccak256("MAX_SLIPPAGE_BPS()"))) return abi.encode(fakeCap);
        (bool ok, bytes memory answer) = to.staticcall(data);
        return ok ? answer : bytes("");
    }

    function checkLimits(address vault_, address originBase) external {
        Env memory e;
        e.vault = vault_;
        e.originBase = originBase;
        _checkLimits(e, "UNUSED");
    }

    function limitsRefusal(bytes memory answer, uint256 cap) external pure returns (string memory) {
        return _limitsRefusal(answer, cap);
    }

    function callbackGas() external view returns (uint64) {
        return _callbackGas();
    }

    function callbackGasFromTheEnvironment() external view returns (uint64) {
        return _env().callbackGas;
    }
}

/// @dev The live script asked for a callback gas of the test's choosing, without touching the process environment.
contract RequestHarness is CheckHarness {
    uint256 internal asked;

    function ask(uint256 gas_) external {
        asked = gas_;
    }

    function _callbackGasRequested() internal view override returns (uint256) {
        return asked;
    }

    function refusalFor(uint256 gas_) external pure returns (string memory) {
        return _callbackGasRefusal(gas_);
    }
}

/// @dev Pools are real v4 pools; their state is read here from the PoolManager the way the script reads it over RPC, through
///      the script's own storage slot.
contract MoochDeployGuardTest is GasPathFixture {
    using StateLibrary for IPoolManager;

    GuardHarness internal guard;
    /// @dev The deploy defaults' exposure cap is 0.05; the fixture's pool has L = 40 times a holding of L / 40.
    uint256 internal constant CAP = 0.05 ether;
    uint256 internal constant ENOUGH = 40 * CAP; // the liquidity that is exactly 40 times the cap at price 1

    function setUp() public {
        guard = new GuardHarness();
    }

    function _pool(uint256 liquidity, bool t0, int24 spacing) internal {
        _setupSpacing(liquidity, t0, 3000, spacing);
    }

    /// @dev Replace the fixture's own range by [lo, hi].
    function _own(int24 lo, int24 hi) internal {
        vm.startPrank(mm);
        router.modify(k, lo, hi, int256(liq));
        router.modify(k, -(6000 / k.tickSpacing) * k.tickSpacing, (6000 / k.tickSpacing) * k.tickSpacing, -int256(liq));
        vm.stopPrank();
    }

    function _shape(bool t0) internal view returns (MoochDeploy.PoolShape memory s) {
        PoolId id = k.toId();
        (s.sqrtP, s.tick,,) = pm.getSlot0(id);
        s.liquidity = pm.getLiquidity(id);
        (int24 near, int24 far) = guard.ahead(s.tick, k.tickSpacing, t0);
        s.netNear = int128(int256(uint256(pm.extsload(guard.tickSlot(PoolId.unwrap(id), near))) >> 128));
        s.netFar = int128(int256(uint256(pm.extsload(guard.tickSlot(PoolId.unwrap(id), far))) >> 128));
    }

    function _limitsAsDeployed() internal view returns (MoochVault.Limits memory) {
        return guard.defaultLimits();
    }

    function _why(bool t0) internal view returns (string memory) {
        return guard.refusal(_shape(t0), 3000, k.tickSpacing, t0, _limitsAsDeployed());
    }

    function _accepted(bool t0) internal view {
        assertEq(_why(t0), "");
    }

    function test_guard_theScriptsTickSlotIsThePoolManagers() public {
        _pool(ENOUGH, true, 1000);
        PoolId id = k.toId();
        (, int128 expected) = pm.getTickLiquidity(id, -6000);
        assertTrue(expected != 0);
        uint256 word = uint256(pm.extsload(guard.tickSlot(PoolId.unwrap(id), -6000)));
        assertEq(int128(int256(word >> 128)), expected);
        (, expected) = pm.getTickLiquidity(id, 6000);
        assertTrue(expected < 0);
        word = uint256(pm.extsload(guard.tickSlot(PoolId.unwrap(id), 6000)));
        assertEq(int128(int256(word >> 128)), expected);
    }

    function test_guard_boundariesAhead() public view {
        (int24 a, int24 b) = guard.ahead(0, 1000, true);
        assertEq(a, 0, "a falling price crosses a boundary it sits on");
        assertEq(b, -1000);
        (a, b) = guard.ahead(0, 1000, false);
        assertEq(a, 1000);
        assertEq(b, 2000);
        (a, b) = guard.ahead(-1, 1000, true);
        assertEq(a, -1000);
        assertEq(b, -2000);
        (a, b) = guard.ahead(-1, 1000, false);
        assertEq(a, 0);
        assertEq(b, 1000);
        (a, b) = guard.ahead(1999, 1000, true);
        assertEq(a, 1000);
        assertEq(b, 0);
        (a, b) = guard.ahead(-2000, 1000, true);
        assertEq(a, -2000);
        assertEq(b, -3000);
    }

    function test_guard_exactlyFortyTimesIsAccepted_andLessIsRefused() public {
        _pool(ENOUGH, true, 1000);
        _accepted(true);
        _pool(ENOUGH - 1, true, 1000);
        assertEq(_why(true), "the pool is shallower than 40 times the holding cap at the spot");
        _pool(ENOUGH, false, 1000);
        _accepted(false);
        _pool(ENOUGH - 1, false, 1000);
        assertEq(_why(false), "the pool is shallower than 40 times the holding cap at the spot");
    }

    /// @dev Far from price 1 the base side of the reserve and the other side differ by the price: read the right one.
    function _farFromParity(bool t0, int24 tick) internal {
        _pool(ENOUGH, t0, 1000);
        MoochDeploy.PoolShape memory s = _shape(t0);
        s.sqrtP = TickMath.getSqrtPriceAtTick(tick);
        s.tick = 500; // away from any boundary within reach: only the spot reserve is under test
        // the base is currency1 when the token is currency0: its reserve is L * sqrtP
        uint256 need = ENOUGH;
        uint256 required = t0 ? (need << 96) / s.sqrtP + 1 : (need * s.sqrtP) / (1 << 96) + 1;
        s.liquidity = uint128(required);
        s.netNear = 0;
        s.netFar = 0;
        assertEq(guard.refusal(s, 3000, 1000, t0, _limitsAsDeployed()), "");
        s.liquidity = uint128(required - 2);
        assertEq(
            guard.refusal(s, 3000, 1000, t0, _limitsAsDeployed()),
            "the pool is shallower than 40 times the holding cap at the spot"
        );
    }

    function test_guard_readsTheBaseSideOfTheReserve() public {
        _farFromParity(true, 23_027);
        _farFromParity(true, -23_027);
        _farFromParity(false, 23_027);
        _farFromParity(false, -23_027);
    }

    function test_guard_refusesAnyOtherSpacing() public {
        _pool(ENOUGH, true, 60);
        assertEq(_why(true), "the pool's tick spacing must be 1000");
        _pool(ENOUGH * 10, true, 2000);
        assertEq(_why(true), "the pool's tick spacing must be 1000");
    }

    function test_guard_refusesNoExposureCap_andUsesATighterPerTokenCap() public {
        _pool(ENOUGH, true, 1000);
        MoochVault.Limits memory l = _limitsAsDeployed();
        l.maxOpenExposure = 0;
        assertEq(
            guard.refusal(_shape(true), 3000, 1000, true, l),
            "maxOpenExposure must be set: the pool depth is judged against it"
        );
        _pool(ENOUGH / 2, true, 1000);
        l = _limitsAsDeployed();
        l.perTokenCap = CAP / 2;
        assertEq(guard.refusal(_shape(true), 3000, 1000, true, l), "", "the largest holding is the per-token cap");
        l.perTokenCap = CAP * 2;
        assertEq(
            guard.refusal(_shape(true), 3000, 1000, true, l),
            "the pool is shallower than 40 times the holding cap at the spot"
        );
    }

    function _slippage(uint16 buy, uint16 exit) internal view returns (MoochVault.Limits memory l) {
        l = _limitsAsDeployed();
        l.maxSlippageBps = buy;
        l.exitSlippageBps = exit;
    }

    function test_guard_theVaultsFeeAndSlippageRules() public {
        _pool(ENOUGH, true, 1000);
        MoochDeploy.PoolShape memory s = _shape(true);
        MoochVault.Limits memory l = _limitsAsDeployed();
        assertEq(guard.refusal(s, 1189, 1000, true, l), "the pool fee is below the vault's minimum");
        assertEq(guard.refusal(s, 1190, 1000, true, l), "");
        string memory cap = "the slippage limits are outside the vault's cap";
        assertEq(guard.refusal(s, 3000, 1000, true, _slippage(300, 501)), cap);
        assertEq(guard.refusal(s, 3000, 1000, true, _slippage(501, 500)), cap, "a buy tolerance wider than the exit");
        assertEq(guard.refusal(s, 3000, 1000, true, _slippage(501, 501)), cap);
        assertEq(guard.refusal(s, 3000, 1000, true, _slippage(500, 500)), "");
        MoochVault.Limits memory l2 = _slippage(300, 500);
        l2.perTokenMaxSlippageBps = 501;
        assertEq(guard.refusal(s, 3000, 1000, true, l2), cap, "a per-token tolerance over the cap");
        l2.perTokenMaxSlippageBps = 500;
        assertEq(guard.refusal(s, 3000, 1000, true, l2), "");
    }

    /// @dev A tolerance at or within 1 bp of the fee can never fill. At a 0.3 percent fee, 31 bps lands on it exactly.
    function test_guard_aToleranceThatCannotClearTheFee() public {
        _pool(ENOUGH, true, 1000);
        MoochDeploy.PoolShape memory s = _shape(true);
        string memory why = "the exit slippage does not clear the pool fee: no exit could fill";
        assertEq(guard.refusal(s, 10_000, 1000, true, _slippage(50, 100)), why);
        assertEq(guard.refusal(s, 3000, 1000, true, _slippage(31, 31)), why);
        assertEq(guard.refusal(s, 3000, 1000, true, _slippage(32, 32)), "");
        assertFalse(guard.anExitCanFill(3000, 31));
        assertTrue(guard.anExitCanFill(3000, 32));
    }

    /// @dev The script's constants match the vault's, shown by behaviour: on fee and slippage, the script refuses exactly
    ///      what the REAL vault refuses.
    function test_guard_agreesWithTheRealVaultAtEveryBoundary() public {
        _pool(ENOUGH, true, 1000);
        MoochDeploy.PoolShape memory s = _shape(true);
        MoochVault real = new MoochVault(
            IPayable(payable(proxy)), watcherAddr, pm, owner, leader, address(weth), rWeth, 18, _limitsAsDeployed()
        );
        uint24[4] memory fees = [uint24(1188), 1189, 1190, 1191];
        for (uint256 i = 0; i < 4; i++) {
            MockERC20 t = _token("N", 18);
            pm.initialize(_key(address(weth), address(t), fees[i], 1000), SQRT_1_1);
            vm.prank(owner);
            bool vaultTakes = true;
            try real.configureToken(address(t), address(t), 18, rWeth, fees[i], 1000) {}
            catch {
                vaultTakes = false;
            }
            bool scriptTakes = bytes(guard.refusal(s, fees[i], 1000, true, _limitsAsDeployed())).length == 0;
            assertEq(scriptTakes, vaultTakes, "fee");
            assertEq(vaultTakes, fees[i] >= guard.MIN_POOL_FEE());
        }
        uint16[2][6] memory pairs =
            [[uint16(300), 499], [uint16(300), 500], [uint16(300), 501], [uint16(500), 500], [uint16(501), 500], [uint16(501), 501]];
        for (uint256 i = 0; i < 6; i++) {
            MoochVault.Limits memory l = _slippage(pairs[i][0], pairs[i][1]);
            vm.prank(owner);
            bool vaultTakes = true;
            try real.setLimits(rWeth, l) {}
            catch {
                vaultTakes = false;
            }
            assertEq(bytes(guard.refusal(s, 3000, 1000, true, l)).length == 0, vaultTakes, "slippage");
        }
        uint16[3] memory perToken = [uint16(499), 500, 501];
        for (uint256 i = 0; i < 3; i++) {
            MoochVault.Limits memory l = _slippage(300, 500);
            l.perTokenMaxSlippageBps = perToken[i];
            vm.prank(owner);
            bool vaultTakes = true;
            try real.setLimits(rWeth, l) {}
            catch {
                vaultTakes = false;
            }
            assertEq(bytes(guard.refusal(s, 3000, 1000, true, l)).length == 0, vaultTakes, "per-token slippage");
        }
        assertEq(guard.MAX_EXIT_SLIPPAGE_BPS(), real.MAX_SLIPPAGE_BPS());
    }

    function test_guard_theFeeCeilingIsOnePercent() public {
        _pool(ENOUGH, true, 1000);
        MoochDeploy.PoolShape memory s = _shape(true);
        MoochVault.Limits memory l = _limitsAsDeployed();
        assertEq(guard.MAX_POOL_FEE(), 10_000);
        assertEq(guard.refusal(s, 10_000, 1000, true, l), "");
        assertEq(guard.refusal(s, 10_001, 1000, true, l), "the pool fee is above 1 percent");
        assertEq(guard.refusal(s, 30_000, 1000, true, l), "the pool fee is above 1 percent");
    }

    // ------------------------------------------------------------------ check(): the vault's limits

    function _realVaultAsDeployed() internal returns (MoochVault real) {
        _pool(ENOUGH, true, 1000);
        real = new MoochVault(
            IPayable(payable(proxy)), watcherAddr, pm, owner, leader, address(weth), rWeth, 18, _limitsAsDeployed()
        );
    }

    /// @dev The deploy defaults with one field of `Limits` changed, to a value the vault accepts.
    function _oneFieldChanged(uint256 field) internal view returns (MoochVault.Limits memory l) {
        l = _limitsAsDeployed();
        if (field == 0) l.maxSlippageBps = 299;
        if (field == 1) l.perTokenMaxSlippageBps = 100;
        if (field == 2) l.rollingWindow = 3_601;
        if (field == 3) l.failureStreakThreshold = 4;
        if (field == 4) l.exitSlippageBps = 499;
        if (field == 5) l.exitLeaderFloorBps = 100;
        if (field == 6) l.perTradeCap = 0.011 ether;
        if (field == 7) l.perTokenCap = 0.05 ether;
        if (field == 8) l.maxOpenExposure = 0.06 ether;
        if (field == 9) l.rollingWindowBuyCap = 0.06 ether;
        if (field == 10) l.minBuySize = 0.0002 ether;
        if (field == 11) l.maxDrawdown = 0.02 ether;
    }

    function test_check_everyFieldOfTheLimitsIsCompared() public {
        MoochVault real = _realVaultAsDeployed();
        CheckHarness live = new CheckHarness();
        live.checkLimits(address(real), rWeth);
        assertEq(abi.encode(_limitsAsDeployed()).length, 12 * 32, "twelve fields: each is changed below");
        for (uint256 field = 0; field < 12; field++) {
            MoochVault.Limits memory l = _oneFieldChanged(field);
            assertTrue(keccak256(abi.encode(l)) != keccak256(abi.encode(_limitsAsDeployed())), "the field changed");
            vm.prank(owner);
            real.setLimits(rWeth, l);
            vm.expectRevert(bytes("NO-GO: vault limits differ from defaultLimits()"));
            live.checkLimits(address(real), rWeth);
        }
        MoochVault.Limits memory defaults = _limitsAsDeployed(); // a call of its own: it must not use up the prank
        vm.prank(owner);
        real.setLimits(rWeth, defaults);
        live.checkLimits(address(real), rWeth);
    }

    function test_check_theVaultsSlippageCapMustReadFiveHundred() public {
        MoochVault real = _realVaultAsDeployed();
        CheckHarness live = new CheckHarness();
        assertEq(real.MAX_SLIPPAGE_BPS(), 500);
        uint16[3] memory wrong = [uint16(1_000), 501, 499];
        for (uint256 i = 0; i < 3; i++) {
            live.setFakeCap(wrong[i]);
            vm.expectRevert(bytes("NO-GO: the vault's slippage cap is not 500"));
            live.checkLimits(address(real), rWeth);
        }
        live.setFakeCap(500);
        live.checkLimits(address(real), rWeth);
    }

    function test_check_aVaultThatCannotBeReadIsRefused() public {
        CheckHarness live = new CheckHarness();
        assertEq(live.limitsRefusal("", 500), "limits() is not readable");
        assertEq(live.limitsRefusal(new bytes(11 * 32), 500), "limits() is not readable");
        assertEq(live.limitsRefusal(abi.encode(_limitsAsDeployed()), 500), "");
        vm.expectRevert();
        live.checkLimits(makeAddr("no code here"), rWeth);
    }

    // ------------------------------------------------------------------ the default callback gas

    function test_guard_theDefaultCallbackGasIs800k() public {
        assertEq(guard.DEFAULT_CALLBACK_GAS(), 800_000);
        // `CALLBACK_GAS`, if the environment sets it, takes precedence: the default can only be seen when it is unset
        if (bytes(vm.envOr("CALLBACK_GAS", string(""))).length == 0) {
            assertEq(new CheckHarness().callbackGas(), 800_000);
        }
    }

    /// @dev The same through the environment reader every live step uses. Every value it needs is set here to a DUMMY,
    ///      the deployer key included (the number 1), in this test process only: whatever a local .env holds is
    ///      overridden before it is read. No other test reads these names.
    function test_guard_theLiveStepsUseThatDefault() public {
        if (bytes(vm.envOr("CALLBACK_GAS", string(""))).length != 0) return;
        _dummyEnvironment();
        assertEq(new CheckHarness().callbackGasFromTheEnvironment(), 800_000);
    }

    function _dummyEnvironment() internal {
        string[8] memory addresses = [
            "LEADER", "ORIGIN_POOL_MANAGER", "ORIGIN_BASE", "ORIGIN_TOKEN", "CALLBACK_PROXY", "POOL_MANAGER",
            "LOCAL_BASE", "LOCAL_TOKEN"
        ];
        for (uint256 i = 0; i < addresses.length; i++) {
            vm.setEnv(addresses[i], "0x0000000000000000000000000000000000000001");
        }
        string[7] memory numbers = [
            "ORIGIN_CHAIN_ID", "DEST_CHAIN_ID", "ORIGIN_POOL_FEE", "ORIGIN_POOL_TICK_SPACING", "TOKEN_DECIMALS",
            "LOCAL_POOL_FEE", "LOCAL_POOL_TICK_SPACING"
        ];
        for (uint256 i = 0; i < numbers.length; i++) {
            vm.setEnv(numbers[i], "1");
        }
        vm.setEnv("PRIVATE_KEY", "1");
    }

    // ------------------------------------------------------------------ the least callback gas the script accepts

    string constant TOO_LOW = "CALLBACK_GAS is below 800000, the least this script deploys or accepts";

    function test_guard_aRequestBelow800kIsRefused() public {
        RequestHarness live = new RequestHarness();
        assertEq(live.MIN_DEPLOY_CALLBACK_GAS(), 800_000);
        uint256[5] memory low = [uint256(0), 520_000, 650_000, 700_000, 799_999];
        for (uint256 i = 0; i < low.length; i++) {
            live.ask(low[i]);
            vm.expectRevert(bytes(string.concat("REFUSED: ", TOO_LOW)));
            live.callbackGas();
        }
        live.ask(800_000);
        assertEq(live.callbackGas(), 800_000);
        live.ask(900_000);
        assertEq(live.callbackGas(), 900_000);
        // cut to 64 bits this would read as 800,000
        assertEq(live.refusalFor((uint256(1) << 64) + 800_000), "CALLBACK_GAS does not fit 64 bits");
    }

    /// @dev The watcher contract itself still takes 650,000: the refusal is the script's.
    function test_guard_theContractsOwnMinimumIsLower() public {
        _etchSystem();
        address[] memory tokens = new address[](1);
        tokens[0] = address(0xA11CE);
        MoochWatcher w = new MoochWatcher(1, 2, address(0x1EAD), address(0x99), tokens, 650_000, address(this));
        assertEq(w.MIN_CALLBACK_GAS(), 650_000);
        assertEq(w.CALLBACK_GAS_LIMIT(), 650_000, "the contract takes what the script refuses");
        assertLt(w.MIN_CALLBACK_GAS(), guard.MIN_DEPLOY_CALLBACK_GAS());
        assertEq(guard.DEFAULT_CALLBACK_GAS(), guard.MIN_DEPLOY_CALLBACK_GAS());
    }

    /// @dev Every live entry point refuses before doing anything else.
    function test_guard_everyLiveEntryPointRefusesBelow800k() public {
        _dummyEnvironment();
        RequestHarness live = new RequestHarness();
        live.ask(799_999);
        bytes4[5] memory entry =
            [live.watcher.selector, live.vault.selector, live.bind.selector, live.align.selector, live.check.selector];
        for (uint256 i = 0; i < entry.length; i++) {
            (bool ok, bytes memory answer) = address(live).call(abi.encodeWithSelector(entry[i]));
            assertFalse(ok);
            assertEq(answer, abi.encodeWithSignature("Error(string)", string.concat("REFUSED: ", TOO_LOW)));
        }
    }

    function _tolerance(uint16 bps) internal view returns (MoochVault.Limits memory l) {
        l = _limitsAsDeployed();
        l.exitSlippageBps = bps;
    }

    /// @dev Own liquidity that stops within 10 percent below the spot, with the spot just above the boundary where it ends.
    function _thinsBelow(bool t0) internal {
        _pool(ENOUGH, t0, 1000);
        if (t0) _own(0, 30_000);
        else _own(-30_000, 0);
        tool.moveTo(k, TickMath.getSqrtPriceAtTick(t0 ? int24(500) : int24(-500)));
        assertEq(
            guard.refusal(_shape(t0), 3000, 1000, t0, _limitsAsDeployedWithHalfCap()),
            "the pool thins below 40 times the holding cap within 10 percent below the spot"
        );
    }

    /// @dev Half the cap, so that the spot reserve is comfortably enough at a price a little off 1.
    function _limitsAsDeployedWithHalfCap() internal view returns (MoochVault.Limits memory l) {
        l = _limitsAsDeployed();
        l.maxOpenExposure = CAP / 2;
    }

    function test_guard_refusesDepthThatEndsWithinTenPercentBelow_token0() public {
        _thinsBelow(true);
    }

    function test_guard_refusesDepthThatEndsWithinTenPercentBelow_token1() public {
        _thinsBelow(false);
    }

    /// @dev The second boundary matters only when the spot is within 60 ticks of the first.
    function _thinsAtTheSecondBoundary(bool t0) internal {
        _pool(ENOUGH, t0, 1000);
        if (t0) _own(0, 30_000);
        else _own(-30_000, 0);
        tool.moveTo(k, TickMath.getSqrtPriceAtTick(t0 ? int24(1_030) : int24(-1_030)));
        assertEq(
            guard.refusal(_shape(t0), 3000, 1000, t0, _limitsAsDeployedWithHalfCap()),
            "the pool thins below 40 times the holding cap within 10 percent below the spot"
        );
        tool.moveTo(k, TickMath.getSqrtPriceAtTick(t0 ? int24(1_100) : int24(-1_100)));
        assertEq(
            guard.refusal(_shape(t0), 3000, 1000, t0, _limitsAsDeployedWithHalfCap()),
            "",
            "more than 10 percent of depth below: accepted"
        );
    }

    function test_guard_theSecondBoundary_token0() public {
        _thinsAtTheSecondBoundary(true);
    }

    function test_guard_theSecondBoundary_token1() public {
        _thinsAtTheSecondBoundary(false);
    }

    /// @dev What the check accepts, the vault sells in one sale: the deploy limits, a full holding, the exit delivered
    ///      with the callback's real gas.
    function test_guard_anAcceptedPoolLetsAFullHoldingExitInOneSale() public {
        realVault = true;
        _pool(ENOUGH, true, 1000);
        _own(-30_000, 30_000);
        _accepted(true);
        MoochVault.Limits memory l = _limitsAsDeployed();
        vm.prank(owner);
        vault.setLimits(rWeth, l);
        while (vault.totalCostBasis(address(weth)) < CAP) {
            assertTrue(_buyAt(l.perTradeCap).traded);
            _restore();
            vm.warp(block.timestamp + 3601);
        }
        uint256 held = _inv();
        (bool ok,, Out memory o) = _sell520(_pos());
        assertTrue(ok && o.traded);
        assertEq(o.amountIn, held);
    }
}
