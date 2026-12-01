// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.29;

import {Vm, stdError} from "forge-std/Test.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {IProtocolFees} from "v4-core/interfaces/IProtocolFees.sol";
import {FullMath} from "v4-core/libraries/FullMath.sol";

import {MoochVault} from "../src/MoochVault.sol";
import {PROVENANCE_LEGS} from "../src/interfaces/IMoochVault.sol";
import {GasPathFixture} from "./utils/GasPathFixture.sol";
import {MockERC20} from "./utils/MockERC20.sol";

/// @dev The reproductions of the review of the partial-exit change, kept as regression tests. `_fixed_` asserts the
///      repaired behaviour; `_limit_` asserts a limit that is documented and NOT repaired in the exit logic.
///      These run on the TEST-ONLY vault with the containment rules off (tick spacing 60). The deployed vault refuses
///      such pools, which is how F1 is now prevented (MoochEnforcement.t.sol); the tests record what the exit logic does
///      there, and why the rule exists.
contract MoochReviewRegressionTest is GasPathFixture {
    uint256 internal constant L = 1e20;
    uint256 internal constant CAPACITY = uint256(MoochVault.SkipReason.CapacityExceeded);
    uint256 internal constant UNFILLABLE = uint256(MoochVault.SkipReason.MarketUnfillable);

    // ------------------------------------------------------------------ F1: ticks along the walk, in an ORDINARY pool

    /// @dev Tick spacing 60, a holding of 20 percent of the reserve, and dust positions along the path: 10 in one token
    ///      ordering, 3 in the other, a few wei in all.
    function _attacked(bool t0) internal {
        _setup(L, t0);
        _fundGriefer();
        _hold(2_000);
        assertLt(_ladder(t0, 60, t0 ? 10 : 3, 1000), 100, "a few wei");
    }

    /// @dev A leader sale of `amount` that must sell exactly the leader's proportion of the WHOLE holding.
    function _sellsItsShare(uint256 amount) internal {
        uint256 inv = _inv();
        uint256 expected = FullMath.mulDiv(inv, FullMath.mulDiv(amount, 1e18, _pos()), 1e18);
        (bool ok,, Out memory o) = _sell520(amount);
        assertTrue(ok && o.traded);
        assertEq(o.amountIn, expected, "the leader's proportion of the whole holding, nothing carried on top");
        assertEq(inv - _inv(), expected);
        assertEq(_backlog(), 0);
    }

    function _capacityFailure(uint256 amount) internal {
        uint256 held = _inv();
        (bool ok,, Out memory o) = _sell520(amount);
        assertTrue(ok, "a reported skip, not a reverted callback");
        assertEq(o.reason, CAPACITY);
        assertEq(_inv(), held, "nothing sold");
        assertEq(_backlog(), 0, "and nothing carried");
    }

    function _largeExitStillFails(bool t0) internal {
        _attacked(t0);
        // price is not the problem: with gas to spare the same exit sells a large part
        uint256 snap = vm.snapshotState();
        (,, Out memory o) = _deliver(rTok, rWeth, _pos(), (_spot(address(tok), _pos()) * 995) / 1000, 3_000_000);
        assertGt(o.amountIn, _inv() / 5);
        vm.revertToState(snap);
        _capacityFailure(_pos() / 2);
    }

    function test_regression_F1_limit_dustTicksStillStopALargeExit_token0() public {
        _largeExitStillFails(true);
    }

    function test_regression_F1_limit_dustTicksStillStopALargeExit_token1() public {
        _largeExitStillFails(false);
    }

    function _laterSmallSale(bool t0) internal {
        _attacked(t0);
        _capacityFailure(_pos() / 2);
        for (uint256 i = 0; i < 5; i++) {
            _sellsItsShare(_pos() / 1000);
        }
    }

    function test_regression_F1_fixed_aLaterSmallSaleSellsItsProportionalShare_token0() public {
        _laterSmallSale(true);
    }

    function test_regression_F1_fixed_aLaterSmallSaleSellsItsProportionalShare_token1() public {
        _laterSmallSale(false);
    }

    function test_regression_F1_fixed_ordinaryLpBoundariesDoNotBlockLaterSmallSales() public {
        _setup(L, true);
        _hold(2_000);
        for (int24 i = 1; i <= 12; i++) {
            vm.prank(mm);
            router.modify(k, -60 * i, 60 * i, int256(L / 20)); // 12 ordinary LPs of real size
        }
        _capacityFailure(_pos() / 2);
        for (uint256 i = 0; i < 3; i++) {
            _sellsItsShare(_pos() / 100);
        }
    }

    function _afterAPartialFill(bool t0) internal {
        _setup(L, t0);
        _fundGriefer();
        _hold(2_000);
        (,, Out memory o) = _sell520(_pos() / 2);
        assertTrue(o.traded);
        assertGt(_backlog(), _oneSaleCapacity() / 2, "a large amount is carried");
        _restore();
        _ladder(t0, 60, t0 ? 10 : 3, 1000); // the boundaries arrive afterwards
        _capacityFailure(_pos() / 1000); // one sale is lost, and with it the whole carried amount
        _sellsItsShare(_pos() / 1000);
    }

    function test_regression_F1_fixed_anEarlierCarryIsDroppedAfterOneFailedSale_token0() public {
        _afterAPartialFill(true);
    }

    function test_regression_F1_fixed_anEarlierCarryIsDroppedAfterOneFailedSale_token1() public {
        _afterAPartialFill(false);
    }

    function _atZeroPosition(bool t0) internal {
        _attacked(t0);
        _capacityFailure(_pos()); // the leader's one full exit
        uint256 held = _inv();
        for (uint256 i = 0; i < 5; i++) {
            _capacityFailure(1e12); // with a zero position every sale asks for everything, whatever is carried
        }
        vm.prank(owner);
        vault.withdraw(address(tok), held);
        assertEq(_inv(), 0, "the owner is the way out");
    }

    function test_regression_F1_limit_atAZeroPositionItStaysUnsoldUntilWithdraw_token0() public {
        _atZeroPosition(true);
    }

    function test_regression_F1_limit_atAZeroPositionItStaysUnsoldUntilWithdraw_token1() public {
        _atZeroPosition(false);
    }

    /// @dev Why the reset must not be used while exits report `CapacityExceeded`: a sale that fits stops fitting.
    function test_regression_F1_limit_aResetTurnsAFittingSaleIntoAFailingOne() public {
        _attacked(true);
        uint256 small = _pos() / 1000;
        uint256 snap = vm.snapshotState();
        _sellsItsShare(small);
        vm.revertToState(snap);
        vm.prank(owner);
        vault.resetLeaderPosition(rTok);
        _capacityFailure(small);
    }

    // ------------------------------------------------------------------ the dropped carry: every capacity path, no other

    /// @dev The other capacity path: too little gas to attempt a swap at all. It drops the carry too.
    function test_drop_aSwapThatIsNeverAttemptedAlsoDropsTheCarry() public {
        _setup(L, true);
        _hold(2_000);
        (,, Out memory o) = _sell520(_pos() / 2);
        assertTrue(o.traded);
        assertGt(_backlog(), 0);
        _restore();
        vm.expectCall(address(vault), abi.encodeWithSelector(vault.executeSwap.selector), uint64(0));
        (bool ok,, Out memory p) = _deliver(rTok, rWeth, _pos() / 10, (_spot(address(tok), _pos() / 10) * 995) / 1000, 270_000);
        assertTrue(ok);
        assertEq(p.reason, CAPACITY);
        assertEq(_backlog(), 0);
    }

    /// @dev A capacity failure on the SECOND attempt drops the carry as well.
    function test_drop_aCapacityFailureOnTheRetryDropsTheCarry() public {
        _unevenPool(true);
        (,, Out memory o) = _sell520(_pos() / 2);
        assertTrue(o.traded);
        assertGt(_backlog(), 0);
        _restore();
        uint256 amount = _pos() / 2;
        uint256 gets = (_spot(address(tok), amount) * 995) / 1000;
        uint256 held = _inv();
        // two calls: the first attempt ran in full and missed the floor, and it is the second that ran out
        vm.expectCall(address(vault), abi.encodeWithSelector(vault.executeSwap.selector), uint64(2));
        (bool ok,, Out memory p) = _deliver(rTok, rWeth, amount, gets, 390_000);
        assertTrue(ok);
        assertEq(p.reason, CAPACITY);
        assertEq(_inv(), held);
        assertEq(_backlog(), 0);
    }

    /// @dev Control for the test above: the same delivery with the full budget sells on its second attempt.
    function test_drop_control_theSameDeliveryWithTheFullBudgetSellsOnTheRetry() public {
        _unevenPool(true);
        (,, Out memory o) = _sell520(_pos() / 2);
        assertTrue(o.traded);
        _restore();
        vm.expectCall(address(vault), abi.encodeWithSelector(vault.executeSwap.selector), uint64(2));
        (,, o) = _sell520(_pos() / 2);
        assertTrue(o.traded);
    }

    // ------------------------------------------------------------------ F2: asking for more can sell less

    function _wall(bool t0) internal {
        _setup(L, t0);
        _fundGriefer();
        _hold(2_000);
        if (t0) _third(-960, -900, int256(L / 10));
        else _third(900, 960, int256(L / 10));
    }

    function _asking(uint256 want) internal returns (uint256) {
        (,, Out memory o) = _sell520((_pos() * want) / _inv());
        assertTrue(o.traded);
        return o.amountIn;
    }

    function _askingForMore(bool t0) internal {
        _wall(t0);
        uint256 cap = _oneSaleCapacity();
        uint256 snap = vm.snapshotState();
        uint256 less = _asking((cap * 90) / 100);
        assertApproxEqRel(less, (cap * 90) / 100, 0.001e18);
        vm.revertToState(snap);
        uint256 all = _asking(_inv());
        assertLt(all, (less * 60) / 100);
    }

    function test_regression_F2_limit_askingForMoreCanSellLess_token0() public {
        _askingForMore(true);
    }

    function test_regression_F2_limit_askingForMoreCanSellLess_token1() public {
        _askingForMore(false);
    }

    function test_regression_F2_limit_aResetCanLeaveTheVaultHoldingMore() public {
        _wall(true);
        uint256 amount = (_pos() * ((_oneSaleCapacity() * 90) / 100)) / _inv();
        uint256 snap = vm.snapshotState();
        (,, Out memory o) = _sell520(amount);
        assertTrue(o.traded);
        uint256 without_ = _inv();
        vm.revertToState(snap);
        vm.prank(owner);
        vault.resetLeaderPosition(rTok);
        (,, o) = _sell520(amount);
        assertTrue(o.traded);
        assertGt(_inv(), without_ + (_oneSaleCapacity() * 35) / 100);
    }

    // ------------------------------------------------------------------ F3: at most four bases

    function _addBase(uint256 i) internal returns (address remote) {
        remote = address(uint160(0xBA5E000 + i));
        address local = address(_token("B", 18));
        vm.prank(owner);
        vault.configureBase(remote, local, 18, _limits(1e18));
    }

    function test_regression_F3_fixed_aFifthBaseIsRefused_removedOnesCount() public {
        _setup(L, true);
        address second = _addBase(2); // the constructor made the first
        _addBase(3);
        _addBase(4);
        address fifth = address(_token("N", 18));
        vm.prank(owner);
        vm.expectRevert(MoochVault.TooManyBases.selector);
        vault.configureBase(makeAddr("fifth"), fifth, 18, _limits(1e18));
        vm.prank(owner);
        vault.removeBase(second);
        vm.prank(owner);
        vm.expectRevert(MoochVault.TooManyBases.selector);
        vault.configureBase(makeAddr("fifth"), fifth, 18, _limits(1e18));
        // an existing base can still be reconfigured and brought back
        (address local,,) = vault.bases(second);
        vm.prank(owner);
        vault.configureBase(second, local, 18, _limits(2e18));
        (,, bool active) = vault.bases(second);
        assertTrue(active);
    }

    /// @dev Add base `i`, with its own pool against the token, and BUY the token against it: the vault then holds it there,
    ///      so an exit has a residual to report for this base too. A base that holds nothing costs almost nothing.
    function _holdingBase(uint256 i) internal {
        MockERC20 b = _token("B", 18);
        address remote = address(uint160(0xBA5E000 + i));
        _fund(b, mm, address(router), 1e33);
        PoolKey memory key = _key(address(b), address(tok), 3000, 1000);
        pm.initialize(key, SQRT_1_1);
        vm.prank(mm);
        router.modify(key, -30_000, 30_000, int256(L));
        vm.startPrank(owner);
        vault.configureBase(remote, address(b), 18, _limits(L / 200));
        vault.configureToken(rTok, address(tok), 18, remote, 3000, 1000);
        vm.stopPrank();
        b.mint(address(vault), 1e30);
        assertTrue(_send(remote, rTok, 1e16, 0.99e16).traded);
        assertGt(vault.inventory(address(b), address(tok)), 0, "holds the token against this base");
    }

    /// @dev The worst case for the work an exit does after its swap, on the REAL vault: the most bases, every one holding the
    ///      token (one residual report each), the leader floor on, the low-ETH signal firing, the largest v4 protocol fee,
    ///      and the first sale (every ledger slot fresh). With `twoAttempts`, a holding too large for one sale sits on
    ///      uneven liquidity, so the exit falls back to its second attempt, which keeps back the SMALLER reserve; without
    ///      it, the holding follows the 40 times depth rule.
    function _worstFourBases(bool t0, bool twoAttempts) internal returns (uint256 amount, uint256 gets) {
        realVault = true;
        _setupSpacing(L, t0, 3000, 1000);
        vm.startPrank(mm);
        router.modify(k, -30_000, 30_000, int256(L));
        router.modify(k, -6000, 6000, -int256(L));
        vm.stopPrank();
        _fundGriefer();
        _hold(twoAttempts ? 2_000 : 250);
        for (uint256 i = 2; i <= 4; i++) {
            _holdingBase(i);
        }
        if (twoAttempts) {
            if (t0) _third(-1000, 0, int256(3 * L));
            else _third(0, 1000, int256(3 * L));
        }
        MoochVault.Limits memory l = _limits(L / 200);
        l.exitLeaderFloorBps = 1_000;
        vm.prank(owner);
        vault.setLimits(rWeth, l);
        vm.deal(address(vault), 2);
        vm.prank(owner);
        vault.setEthLowThreshold(2);
        vm.prank(proxy);
        vault.pay(1);
        IProtocolFees(address(pm)).setProtocolFeeController(address(this));
        IProtocolFees(address(pm)).setProtocolFee(k, uint24(1000 | (1000 << 12)));
        tool.moveTo(k, TickMath.getSqrtPriceAtTick(t0 ? int24(90) : int24(-90)));
        amount = _pos();
        gets = (_spot(address(tok), amount) * 995) / 1000;
    }

    /// @dev What the sweeps below deliver really is the worst case: two attempts, and a report for all four bases.
    function _isTheWorstCase(bool t0) internal {
        (uint256 amount, uint256 gets) = _worstFourBases(t0, true);
        vm.expectCall(address(vault), abi.encodeWithSelector(vault.executeSwap.selector), uint64(2));
        (bool ok,, Out memory o) = _deliver(rTok, rWeth, amount, gets, 600_000);
        assertTrue(ok && o.traded);
        assertEq(o.residualEvents, 4, "every base still holds the token and is reported");
    }

    function test_regression_F3_theFourBaseWorstCaseTakesTwoAttemptsAndReportsEveryBase_token0() public {
        _isTheWorstCase(true);
    }

    function test_regression_F3_theFourBaseWorstCaseTakesTwoAttemptsAndReportsEveryBase_token1() public {
        _isTheWorstCase(false);
    }

    /// @dev No delivery, from one far too small to trade to one with plenty, reverts as a whole: each trades or reports a
    ///      skip. The band that reverted with 8 bases lay just under the smallest delivery that trades.
    function _noDeliveryRevertsAsAWhole(bool t0, bool twoAttempts, uint256 from, uint256 to) internal {
        (uint256 amount, uint256 gets) = _worstFourBases(t0, twoAttempts);
        uint256 snap = vm.snapshotState();
        uint256 least;
        for (uint256 g = from; g <= to; g += 250) {
            uint256 fmp;
            assembly {
                fmp := mload(0x40)
            }
            (bool ok,, Out memory o) = _deliver(rTok, rWeth, amount, gets, g);
            assertTrue(ok, "the whole callback reverted");
            if (o.traded && least == 0) least = g;
            assembly {
                mstore(0x40, fmp)
            }
            vm.revertToState(snap);
            snap = vm.snapshotState();
        }
        assertGt(least, from, "the sweep crossed the smallest delivery that trades");
        assertLe(least, 520_000, "and that fits what the vault receives at the watcher's minimum request");
    }

    function test_regression_F3_fixed_fourBasesAllHolding_noWholeRevert_twoAttempts_token0() public {
        _noDeliveryRevertsAsAWhole(true, true, 360_000, 600_000);
    }

    function test_regression_F3_fixed_fourBasesAllHolding_noWholeRevert_twoAttempts_token1() public {
        _noDeliveryRevertsAsAWhole(false, true, 360_000, 600_000);
    }

    function test_regression_F3_fixed_fourBasesAllHolding_noWholeRevert_oneAttempt_token0() public {
        _noDeliveryRevertsAsAWhole(true, false, 280_000, 520_000);
    }

    function test_regression_F3_fixed_fourBasesAllHolding_noWholeRevert_oneAttempt_token1() public {
        _noDeliveryRevertsAsAWhole(false, false, 280_000, 520_000);
    }

    // ------------------------------------------------------------------ F4: the thin-pool threshold

    function _emptiedPool(bool t0) internal {
        _setup(L, t0);
        _buyAt(1e17);
        _restore();
        vm.prank(mm);
        router.modify(k, -6000, 6000, -int256(L));
        _fundGriefer();
    }

    function _dustNoLongerClassifies(bool t0) internal {
        _emptiedPool(t0);
        uint256 pos = _pos();
        _third(-887220, 887220, 1000);
        tool.moveTo(k, TickMath.getSqrtPriceAtTick(t0 ? int24(-100_000) : int24(100_000)));
        uint256 phantom = _spot(address(weth), 1e17);
        assertGt(phantom, 1_000e18);
        Out memory o = _send(rWeth, rTok, 1e17, phantom);
        assertEq(o.reason, UNFILLABLE);
        assertEq(_pos(), pos, "not tracked");
    }

    function test_regression_F4_fixed_dustLiquidityNoLongerClassifies_token0() public {
        _dustNoLongerClassifies(true);
    }

    function test_regression_F4_fixed_dustLiquidityNoLongerClassifies_token1() public {
        _dustNoLongerClassifies(false);
    }

    function _capIs(uint256 cap) internal {
        MoochVault.Limits memory l = _limits(cap);
        vm.prank(owner);
        vault.setLimits(rWeth, l);
    }

    /// @dev The threshold is the BASE side of the active virtual reserve against `perTradeCap`, tested at a price far from
    ///      1, where reading the wrong side would be off by a factor of ten.
    function _boundary(bool t0, int24 tick) internal {
        _setup(L, t0);
        vm.startPrank(mm);
        router.modify(k, -30_000, 30_000, int256(L));
        router.modify(k, -6000, 6000, -int256(L));
        vm.stopPrank();
        uint160 s = TickMath.getSqrtPriceAtTick(tick);
        tool.moveTo(k, s);
        uint256 baseSide =
            address(weth) < address(tok) ? (L << 96) / s : FullMath.mulDiv(L, s, 1 << 96);
        uint256 spend = baseSide / 1000;
        uint256 got = (_spot(address(weth), spend) * 995) / 1000;
        _capIs(baseSide + 1);
        uint256 snap = vm.snapshotState();
        Out memory o = _send(rWeth, rTok, spend, got);
        assertEq(o.reason, UNFILLABLE, "one wei short of the threshold");
        assertEq(_pos(), 0);
        vm.revertToState(snap);
        _capIs(baseSide);
        _send(rWeth, rTok, spend, got);
        assertEq(_pos(), got, "at the threshold: tracked");
    }

    function test_regression_F4_threshold_token0_priceOne() public {
        _boundary(true, 0);
    }

    function test_regression_F4_threshold_token0_priceHigh() public {
        _boundary(true, 23_027);
    }

    function test_regression_F4_threshold_token0_priceLow() public {
        _boundary(true, -23_027);
    }

    function test_regression_F4_threshold_token1_priceHigh() public {
        _boundary(false, 23_027);
    }

    function test_regression_F4_threshold_token1_priceLow() public {
        _boundary(false, -23_027);
    }

    /// @dev A threshold, not a guarantee: a range one spacing wide meets it with well under 1 percent of it in capital.
    function test_regression_F4_limit_aNarrowRangePassesTheThresholdForLittleCapital() public {
        _emptiedPool(true);
        uint256 cap = L / 200; // the per-trade cap in force
        int24 lo = -100_020;
        uint160 mid = TickMath.getSqrtPriceAtTick(lo + 30);
        uint256 liquidity = FullMath.mulDiv(cap, 1 << 96, TickMath.getSqrtPriceAtTick(lo)) + 1;
        uint256 w = weth.balanceOf(griefer);
        _third(lo, lo + 60, int256(liquidity));
        tool.moveTo(k, mid);
        uint256 capital = w - weth.balanceOf(griefer) + _spot(address(tok), tool.lastPaid());
        assertLt(capital, cap / 100, "under 1 percent of the threshold");
        uint256 pos = _pos();
        uint256 phantom = _spot(address(weth), 1e17);
        _send(rWeth, rTok, 1e17, phantom);
        assertEq(_pos(), pos + phantom, "tracked");
    }

    function test_regression_F4_limit_aVeryLargePerTradeCapLeavesEveryBuyUntracked() public {
        _setup(L, true);
        _capIs(type(uint256).max);
        Out memory o = _buyAt(1e17);
        assertEq(o.reason, UNFILLABLE);
        assertEq(_pos(), 0);
        assertEq(_inv(), 0);
    }

    // ------------------------------------------------------------------ F5: more leaving the vault than was asked

    function test_regression_F5_fixed_aSurchargeOnTheSenderDoesNotRevertTheCallback() public {
        _setup(L, true);
        _hold(200);
        uint256 held = _inv();
        uint256 amount = _pos() / 2;
        uint256 ask = held / 2;
        uint256 gets = (_spot(address(tok), amount) * 995) / 1000;
        // the vault's balance reads 1 percent of `ask` lower than the swap alone would leave it
        uint256 bal = tok.balanceOf(address(vault));
        bytes[] memory reads = new bytes[](2);
        reads[0] = abi.encode(bal);
        reads[1] = abi.encode(bal - ask - ask / 100);
        vm.mockCalls(address(tok), abi.encodeWithSelector(tok.balanceOf.selector, address(vault)), reads);
        uint256 pos = _pos();
        Out memory o = _send(rTok, rWeth, amount, gets);
        assertTrue(o.traded);
        assertGt(o.amountIn, ask, "more left the vault than was asked");
        assertEq(_backlog(), 0, "nothing is owed, and nothing underflows");
        assertEq(_inv(), held - o.amountIn, "the books follow what really left");
        assertEq(_pos(), pos - amount, "the delivery was recorded");
    }

    // ------------------------------------------------------------------ same-base retry, and the removed token

    function test_regression_V1_limit_theCarryIsRetriedOnlyThroughTheSameBase() public {
        _setup(L, true);
        _hold(2_000);
        MockERC20 usd = _token("USD", 18);
        _fund(usd, mm, address(router), 1e33);
        _seed(pm, router, _key(address(usd), address(tok), 3000, 60), mm, 1e22, 0);
        address rUsd = makeAddr("rUsd");
        vm.startPrank(owner);
        vault.configureBase(rUsd, address(usd), 18, _limits(1e18));
        vault.configureToken(rTok, address(tok), 18, rUsd, 3000, 60);
        vm.stopPrank();
        Out memory o = _sellAt(_pos() / 2);
        assertTrue(o.traded);
        uint256 owed = _backlog();
        uint256 held = _inv();
        assertGt(owed, 0);
        _restore();
        o = _send(rTok, rUsd, _pos(), (_pos() * 995) / 1000); // the leader gets completely out, through the other base
        assertEq(o.reason, uint256(MoochVault.SkipReason.InsufficientInventory));
        assertEq(_pos(), 0);
        assertEq(_backlog(), owed);
        assertEq(_inv(), held);
        assertEq(o.residualEvents, 1, "reported");
    }

    function test_regression_I1_limit_noResidualReportAfterRemoveToken() public {
        _setup(L, true);
        _hold(200);
        vm.prank(owner);
        vault.removeToken(rTok);
        Out memory o = _sellAt(_pos());
        assertEq(_pos(), 0);
        assertGt(_inv(), 0);
        assertEq(o.residualEvents, 0);
    }
}
