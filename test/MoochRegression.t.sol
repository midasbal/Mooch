// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.29;

import {Vm} from "forge-std/Test.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {Currency} from "v4-core/types/Currency.sol";

import {MoochVault} from "../src/MoochVault.sol";
import {MoochWatcher} from "../src/MoochWatcher.sol";
import {MockCallbackProxy} from "./utils/MockCallbackProxy.sol";
import {MockSystem} from "./utils/MockSystem.sol";
import {TestRouter} from "./utils/TestRouter.sol";
import {ExitFixture} from "./utils/ExitFixture.sol";

/// @dev The fourteen reproductions of the batch review (REPORT-batch-review.md), turned into regression tests. Each asserts
///      either the fixed behaviour (`fixed_`) or, where the finding is deliberately left, the documented limit (`limit_`),
///      so that a change to either shows up. The number names the finding.
contract MoochRegressionTest is ExitFixture {
    uint256 internal constant DUST = 1e12;

    /// @dev A holding of about 10 percent of a thin pool's reserve: twice what one sale can take.
    function _tenPercent() internal {
        _setup(1e20, true);
        _hold(1_000);
    }

    /// @dev Dust leader sales, the pool arbitraged back in between, until the vault is out. Every one must sell.
    function _finish() internal returns (uint256 sales) {
        while (_inv() != 0) {
            _restore();
            Out memory o = _exitChecked(DUST);
            assertTrue(o.traded, "every later sale makes progress");
            require(++sales < 60, "must converge");
        }
    }

    function _swapPool(bool wethIn, uint256 amount) internal {
        address tokenIn = wethIn ? address(weth) : address(tok);
        TestRouter.Hop[] memory h = new TestRouter.Hop[](1);
        h[0] = TestRouter.Hop(k, tokenIn == Currency.unwrap(k.currency0), amount);
        vm.prank(mm);
        router.swapPath(h);
    }

    // ------------------------------------------------------------------ H-1: partial exits

    /// poc1a, the control: proportional exits in tenths complete, as before.
    function test_regression_H1_fixed_control_sellingInTenthsCompletes() public {
        _tenPercent();
        uint256 chunk = _pos() / 10;
        for (uint256 i = 0; i < 10; i++) {
            Out memory o = _exitChecked(i == 9 ? _pos() : chunk);
            assertTrue(o.traded);
            _restore();
        }
        assertEq(_inv(), 0);
    }

    /// poc1b: after a reset every sale used to trip the guard and the vault kept everything.
    function test_regression_H1_fixed_afterAReset_salesFillInPartAndTheVaultGetsOut() public {
        _tenPercent();
        uint256 tenth = _pos() / 10;
        vm.prank(owner);
        vault.resetLeaderPosition(rTok);
        uint256 sales;
        while (_inv() != 0) {
            uint256 before_ = _inv();
            Out memory o = _exitChecked(tenth);
            assertTrue(o.traded);
            assertLt(_inv(), before_);
            _restore();
            require(++sales <= 4, "10 percent of the reserve leaves in three sales");
        }
    }

    /// poc1c: an attacker front-runs one buy callback; the leader later sells that lot. Everything used to be stranded.
    /// The untracked buy itself remains (finding L-2).
    function test_regression_H1_fixed_afterAFrontRunBuyNothingIsStranded() public {
        _tenPercent();
        uint256 posAll = _pos();
        uint256 lot = (_spot(address(weth), 100e18) * 995) / 1000;
        _swapPool(true, 14e18); // the push
        Out memory o = _send(rWeth, rTok, 100e18, lot);
        assertEq(o.reason, uint256(MoochVault.SkipReason.RatioOutOfBand), "L-2: the buy still goes untracked");
        assertEq(_pos(), posAll);
        _restore();
        o = _exitChecked(lot); // more than the whole tracked position: a full exit is asked for
        assertTrue(o.traded, "and what fits is sold");
        assertEq(_pos(), 0);
        assertEq(o.residualEvents, 1);
        _finish();
    }

    /// poc1c without the attacker: the large trim fills in part, and later sales catch up to the leader's proportion.
    function test_regression_H1_fixed_control_aLargeTrimIsCaughtUpByLaterSales() public {
        _tenPercent();
        uint256 posAll = _pos();
        uint256 lot = (_spot(address(weth), 100e18) * 995) / 1000;
        assertTrue(_send(rWeth, rTok, 100e18, lot).traded);
        _restore();
        uint256 inv0 = _inv();
        uint256 pos0 = _pos();
        Out memory o = _exitChecked(lot);
        assertTrue(o.traded);
        assertGt(_backlog(), 0, "most of the trim did not fit");
        for (uint256 i = 0; i < 5; i++) {
            _restore();
            assertTrue(_exitChecked(posAll / 20).traded);
        }
        while (_backlog() != 0) {
            _restore();
            _exitChecked(DUST);
        }
        // caught up: the vault holds the same share of what it had as the leader does
        assertApproxEqRel(_inv(), (inv0 * _pos()) / pos0, 0.001e18);
    }

    /// poc1e: one honest sale of everything used to fail, and every sale after it.
    function test_regression_H1_fixed_anHonestFullExitSellsWhatFitsAndFinishes() public {
        _tenPercent();
        uint256 held = _inv();
        Out memory o = _exitChecked(_pos());
        assertTrue(o.traded);
        assertApproxEqRel(o.amountIn, _oneSaleCapacity(), 0.001e18);
        assertEq(o.residual, held - o.amountIn);
        assertEq(_finish(), 2);
    }

    /// The first review reproduction: an accurate 20 percent sale, then the same sale after a reset.
    function test_regression_H1_fixed_thinPool_theSameSaleAfterAResetSellsNoLess() public {
        _setup(2e19, true);
        _hold(990);
        uint256 pos = _pos();
        uint256 snap = vm.snapshotState();
        uint256 accurate = _exitChecked(pos / 5).amountIn;
        vm.revertToState(snap);
        vm.prank(owner);
        vault.resetLeaderPosition(rTok);
        Out memory o = _exitChecked(pos / 5);
        assertTrue(o.traded);
        assertGe(o.amountIn, accurate);
        _finish();
    }

    /// The second: an under-count of the kind classify-first allows used to make the sale impossible.
    function test_regression_H1_fixed_thinPool_anUnderCountStillSells() public {
        _setup(2e19, true);
        _hold(990);
        uint256 real = _pos();
        vm.prank(owner);
        vault.resetLeaderPosition(rTok);
        vm.prank(owner);
        vault.setExitOnly(true);
        _send(rWeth, rTok, _spot(address(tok), real / 10), real / 10); // only a tenth is on record
        vm.prank(owner);
        vault.setExitOnly(false);
        Out memory o = _exitChecked(real / 10);
        assertTrue(o.traded);
        assertApproxEqRel(o.amountIn, _oneSaleCapacity(), 0.001e18);
    }

    // ------------------------------------------------------------------ M-1 and L-1

    /// poc2: a token-for-token sale never lowered the position, so a later full exit was undersized.
    function test_regression_M1_fixed_aTokenForTokenSaleLowersThePosition() public {
        _setup(1e22, true);
        _buyAt(1e18);
        _restore();
        uint256 pos = _pos();
        Out memory o = _send(rTok, rTokB, pos, pos);
        assertEq(o.reason, uint256(MoochVault.SkipReason.NotBasePair));
        assertEq(_pos(), 0);
        assertEq(o.residualEvents, 1);
        _send(rWeth, rTok, 1e18, pos); // the leader buys the same size again
        _restore();
        _exitChecked(pos); // and sells all of it
        assertEq(_inv(), 0, "the vault is out too");
    }

    /// With no active liquidity the price could be moved for nothing and a phantom admitted.
    function test_regression_L1_fixed_aPhantomCannotEnterThroughAnEmptyPool() public {
        _setup(1e24, true);
        _buyAt(1e17);
        _restore();
        uint256 real = _pos();
        vm.prank(mm);
        router.modify(k, -6000, 6000, -int256(liq));
        bool wethIs0 = address(weth) < address(tok);
        uint160 target = wethIs0 ? uint160((uint256(SQRT_1_1) * 31622) / 1000) : uint160((uint256(SQRT_1_1) * 1000) / 31622);
        tool.moveTo(k, target);
        assertEq(tool.lastPaid(), 0, "the price still moves for nothing");
        Out memory o = _send(rWeth, rTok, 1e17, 100e18);
        assertEq(o.reason, uint256(MoochVault.SkipReason.MarketUnfillable), "but it judges nothing now");
        assertEq(_pos(), real);
        _restore();
        vm.prank(mm);
        router.modify(k, -6000, 6000, int256(liq));
        _exitChecked(real);
        assertEq(_inv(), 0);
    }

    // ------------------------------------------------------------------ the documented limits: L-2, L-3, L-4

    /// poc1d, kept as a limit: a push beyond the band leaves a real buy untracked, so a later partial sale is oversized.
    function test_regression_L2_limit_aFrontRunBuyMakesTheNextExitTooLarge() public {
        _setup(1e22, true);
        _buyAt(1e18);
        _restore();
        uint256 snap = vm.snapshotState();
        for (uint256 pushed = 0; pushed < 2; pushed++) {
            vm.revertToState(snap);
            uint256 lot = (_spot(address(weth), 9e18) * 995) / 1000;
            if (pushed == 1) _swapPool(true, 1_400e18);
            Out memory o = _send(rWeth, rTok, 9e18, lot);
            assertEq(o.traded, pushed == 0);
            _restore();
            uint256 before_ = _inv();
            uint256 sold = _exitChecked(lot / 9).amountIn; // about a tenth of what the leader really holds
            if (pushed == 0) assertApproxEqRel(sold, before_ / 10, 0.02e18);
            else assertApproxEqRel(sold, before_, 0.02e18, "almost the whole holding");
        }
    }

    /// poc3b, kept as a limit: an exit the vault REFUSED (here by the band) is not carried, so a later buy dilutes it.
    function test_regression_L3_limit_aRefusedExitIsDilutedByALaterBuy() public {
        _setup(1e22, true);
        _buyAt(1e18);
        _restore();
        uint256 pos = _pos();
        uint256 stranded = _inv();
        Out memory o = _send(rTok, rWeth, pos, pos / 2);
        assertEq(o.reason, uint256(MoochVault.SkipReason.RatioOutOfBand));
        assertEq(_backlog(), 0);
        vm.prank(owner);
        vault.setExitOnly(true);
        _send(rWeth, rTok, 100e18, _spot(address(weth), 100e18));
        _exitChecked(pos); // about 1 percent of the new lot
        assertGt(_inv(), (stranded * 98) / 100, "99 percent of the abandoned lot is still held");
    }

    /// poc3, kept as a limit: a rejected phantom exit still zeroes the position, and the next dust sale sells all.
    function test_regression_L4_limit_aRejectedPhantomExitZeroesThePosition() public {
        _setup(1e22, true);
        _buyAt(1e18);
        _restore();
        uint256 pos = _pos();
        Out memory o = _send(rTok, rWeth, pos * 5, pos * 25);
        assertEq(o.reason, uint256(MoochVault.SkipReason.RatioOutOfBand));
        assertEq(_pos(), 0);
        assertEq(o.residualEvents, 1, "now at least reported");
        _exitChecked(1e9);
        assertEq(_inv(), 0);
    }

    // ------------------------------------------------------------------ I-1: one low-balance alert per dip

    function _count(Vm.Log[] memory logs, address who, bytes32 sig) internal pure returns (uint256 n) {
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].emitter == who && logs[i].topics[0] == sig) n++;
        }
    }

    /// poc4
    function test_regression_I1_fixed_vaultCoverDebtSignalsOncePerDip() public {
        _setup(1e22, true);
        vm.deal(address(vault), 5);
        vm.recordLogs();
        vm.prank(owner);
        vault.setEthLowThreshold(100);
        MockCallbackProxy(payable(proxy)).setDebt(address(vault), 200);
        vm.deal(mm, 200);
        vm.prank(mm);
        vault.coverDebt{value: 200}();
        assertEq(_count(vm.getRecordedLogs(), address(vault), MoochVault.EthLow.selector), 1);
        assertEq(address(vault).balance, 5);
    }

    /// poc4b
    function test_regression_I1_fixed_watcherCoverDebtSignalsOncePerDip() public {
        MockSystem sys = _etchSystem();
        address[] memory t = new address[](1);
        t[0] = address(0x1234);
        MoochWatcher w = new MoochWatcher(1, 2, leader, address(0x99), t, 650_000, address(this));
        vm.deal(address(w), 5);
        vm.recordLogs();
        w.setReserveThresholds(100, 50);
        sys.setDebt(address(w), 200);
        vm.deal(mm, 200);
        vm.prank(mm);
        w.coverDebt{value: 200}();
        assertEq(_count(vm.getRecordedLogs(), address(w), MoochWatcher.ReserveLow.selector), 1);
        assertEq(address(w).balance, 5);
    }
}
