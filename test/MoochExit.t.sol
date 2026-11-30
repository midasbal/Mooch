// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.29;

import {Vm} from "forge-std/Test.sol";
import {console2} from "forge-std/console2.sol";
import {FullMath} from "v4-core/libraries/FullMath.sol";
import {IProtocolFees} from "v4-core/interfaces/IProtocolFees.sol";

import {MoochVault} from "../src/MoochVault.sol";
import {PROVENANCE_DIRECT, PROVENANCE_LEGS} from "../src/interfaces/IMoochVault.sol";
import {MockCallbackProxy} from "./utils/MockCallbackProxy.sol";
import {MockERC20} from "./utils/MockERC20.sol";
import {ExitFixture} from "./utils/ExitFixture.sol";

/// @dev Partial exits at several pool depths and in both swap directions, the exit backlog and residual report, the two
///      classification changes, what the position reset does in amounts actually sold, and gas.
contract MoochExitTest is ExitFixture {
    uint256 internal constant L = 1e20;
    /// @dev A leader sale too small to matter, but big enough to have a non-zero price.
    uint256 internal constant DUST = 1e12;

    // ------------------------------------------------------------------ depth: what one sale takes

    /// @dev A holding of `bps` of the active reserve, then the leader sells everything at once. The vault sells the smaller
    ///      of the holding and one sale's capacity; if some is left, later leader sales (the pool arbitraged back) finish it
    ///      in exactly the number of sales the capacity predicts.
    function _depthCase(uint256 bps, bool tokenIsToken0) internal {
        _setup(L, tokenIsToken0);
        _hold(bps);
        uint256 held = _inv();
        uint256 capacity = _oneSaleCapacity();
        uint256 pos = _pos();
        Out memory o = _exitChecked(pos);
        assertTrue(o.traded, "an exit is never skipped just because the whole size does not fit");
        assertEq(_pos(), 0);
        if (held <= (capacity * 999) / 1000) {
            assertEq(o.amountIn, held, "the whole holding fits: one sale");
            assertEq(o.residualEvents, 0);
        } else if (held >= (capacity * 1001) / 1000) {
            assertApproxEqRel(o.amountIn, capacity, 0.001e18, "the fill stops at the boundary");
            assertEq(o.residualEvents, 1, "the leader is out and the vault is not: reported");
            assertEq(o.residual, _inv());
            assertEq(_backlog(), _inv(), "all of it is owed to later exits");
        }
        uint256 sales = 1;
        while (_inv() != 0) {
            _restore();
            Out memory more = _exitChecked(DUST); // a dust sale by the leader is enough to continue
            assertTrue(more.traded);
            sales++;
            require(sales < 200, "must converge");
        }
        assertEq(_backlog(), 0);
        if (held > (capacity * 1001) / 1000) {
            assertApproxEqAbs(sales, (held + capacity - 1) / capacity, 1, "one capacity per sale");
        }
        console2.log("holding bps of reserve / sales needed", (held * 10_000) / L, sales);
    }

    function _bothDirections(uint256 bps) internal {
        _depthCase(bps, true);
        _depthCase(bps, false);
    }

    function test_depth_halfAPercentOfTheReserve() public {
        _bothDirections(50);
    }

    function test_depth_twoPercentOfTheReserve() public {
        _bothDirections(200);
    }

    function test_depth_justInsideOneSale_4_90_percent() public {
        _bothDirections(490);
    }

    function test_depth_justOutsideOneSale_5_10_percent() public {
        _bothDirections(510);
    }

    function test_depth_tenPercentOfTheReserve() public {
        _bothDirections(1_000);
    }

    function test_depth_twentyFivePercentOfTheReserve() public {
        _bothDirections(2_500);
    }

    function test_depth_sixtyPercentOfTheReserve() public {
        _bothDirections(6_000);
    }

    /// @dev The same boundary from the other side: the most one sale takes does not depend on how much is asked for.
    function testFuzz_depth_soldIsTheSmallerOfTheRequestAndOneSalesCapacity(uint256 share, bool tokenIsToken0) public {
        _setup(L, tokenIsToken0);
        _hold(1_500);
        share = bound(share, 1e12, 1e18);
        uint256 request = FullMath.mulDiv(_inv(), share, 1e18);
        Out memory o = _exitChecked(FullMath.mulDiv(_pos(), share, 1e18));
        assertTrue(o.traded);
        uint256 capacity = _oneSaleCapacity();
        if (request <= (capacity * 999) / 1000) assertApproxEqRel(o.amountIn, request, 1e12);
        else if (request >= (capacity * 1001) / 1000) assertApproxEqRel(o.amountIn, capacity, 0.001e18);
        assertLe(o.amountIn, request + 1);
    }

    function _uneven(bool tokenIsToken0) internal {
        _unevenPool(tokenIsToken0);
        uint256 held = _inv();
        // both attempts happen: the first, to the average-price limit, is rejected, the second to the strict limit fills
        vm.expectCall(address(vault), abi.encodeWithSelector(vault.executeSwap.selector), 2);
        Out memory o = _exitChecked(_pos());
        assertTrue(o.traded, "the fallback sells what clears the floor unit by unit");
        assertGt(o.amountIn, held / 100);
        assertLt(o.amountIn, held);
        assertEq(_backlog(), held - o.amountIn);
    }

    function test_depth_unevenLiquidity_theStrictLimitIsTheFallback_token0() public {
        _uneven(true);
    }

    function test_depth_unevenLiquidity_theStrictLimitIsTheFallback_token1() public {
        _uneven(false);
    }

    function test_depth_nothingWithinTheFloor_isAGuardSkip_andEverythingIsCarried() public {
        _setup(L, true);
        _hold(200);
        // all the liquidity at the spot goes; the only liquidity left starts 9 percent below it
        vm.startPrank(mm);
        router.modify(k, -1200, -960, 1e22);
        router.modify(k, -6000, 6000, -int256(L));
        vm.stopPrank();
        uint256 held = _inv();
        Out memory o = _exitChecked(_pos());
        assertFalse(o.traded);
        assertEq(o.reason, uint256(MoochVault.SkipReason.GuardTripped));
        assertEq(_backlog(), held);
        assertEq(o.residualEvents, 1);
        assertEq(_sqrtNow(), SQRT_1_1, "an attempt that sells nothing leaves the pool untouched");
    }

    function test_depth_aPoolFeeAtOrAboveTheExitTolerance_nothingCanFit_thenAWiderToleranceCatchesUp() public {
        _setupWithFee(1e22, true, 10_000); // a 1 percent pool
        _buyAt(1e19);
        _restore();
        MoochVault.Limits memory l = _limits(1e22 / 200);
        l.maxSlippageBps = 50;
        l.exitSlippageBps = 50;
        vm.prank(owner);
        vault.setLimits(rWeth, l);
        uint256 held = _inv();
        Out memory o = _sellAt(_pos());
        assertEq(o.reason, uint256(MoochVault.SkipReason.GuardTripped));
        assertEq(_inv(), held);
        assertEq(_backlog(), held);
        l.exitSlippageBps = 500;
        vm.prank(owner);
        vault.setLimits(rWeth, l);
        o = _sellAt(DUST);
        assertEq(o.amountIn, held);
        assertEq(_backlog(), 0);
    }

    function test_depth_aPoolFeeAboveTheExitTolerance_noSwapIsAttempted() public {
        _setupWithFee(1e22, true, 10_000);
        _buyAt(1e19);
        _restore();
        MoochVault.Limits memory l = _limits(1e22 / 200);
        l.maxSlippageBps = 50;
        l.exitSlippageBps = 50;
        vm.prank(owner);
        vault.setLimits(rWeth, l);
        vm.expectCall(address(vault), abi.encodeWithSelector(vault.executeSwap.selector), 0);
        assertEq(_sellAt(_pos()).reason, uint256(MoochVault.SkipReason.GuardTripped));
    }

    /// @dev A protocol fee comes on top of the pool fee. A limit that ignored it would let the average slip under the floor.
    function _withProtocolFee(bool tokenIsToken0) internal {
        _setup(L, tokenIsToken0);
        _hold(2_000);
        IProtocolFees(address(pm)).setProtocolFeeController(address(this));
        // 0.1 percent in the direction the exit swaps (low 12 bits: zeroForOne) and nothing the other way
        IProtocolFees(address(pm)).setProtocolFee(k, tokenIsToken0 ? uint24(1000) : uint24(1000 << 12));
        uint256 pos = _pos();
        Out memory o = _exitChecked(pos);
        assertTrue(o.traded);
        uint256 kk = (uint256(0.9501e18) * 1_000_000) / uint256(1_000_000 - 3997); // 0.1 percent then 0.3 percent
        uint256 expected = (FullMath.mulDiv(L, 1e18 - kk, kk) * 1_000_000) / (1_000_000 - 3997);
        assertApproxEqRel(o.amountIn, expected, 0.001e18, "one sale's capacity with both fees, not the fallback's half");
    }

    function test_depth_protocolFee_token0() public {
        _withProtocolFee(true);
    }

    function test_depth_protocolFee_token1() public {
        _withProtocolFee(false);
    }

    function _leaderFloor(bool tokenIsToken0) internal {
        _setup(L, tokenIsToken0);
        _hold(2_000);
        MoochVault.Limits memory l = _limits(L / 200);
        l.exitLeaderFloorBps = 200;
        vm.prank(owner);
        vault.setLimits(rWeth, l);
        uint256 price = _spot(address(tok), 1e18);
        uint256 amount = _pos();
        uint256 leaderGets = (_spot(address(tok), amount) * 995) / 1000;
        Out memory o = _send(rTok, rWeth, amount, leaderGets);
        assertTrue(o.traded);
        // the leader floor (their price less 2 percent) is the tighter floor: about 2.5 percent under spot
        assertGe(o.amountOut + 2, (FullMath.mulDiv(FullMath.mulDiv(o.amountIn, price, 1e18), 995, 1000) * 98) / 100);
        assertApproxEqRel(o.amountIn, (L * 223) / 10_000, 0.03e18, "less than half of what the spot floor alone allows");
    }

    function test_depth_theLeaderFloorSetsTheLimitWhenItIsTighter_token0() public {
        _leaderFloor(true);
    }

    function test_depth_theLeaderFloorSetsTheLimitWhenItIsTighter_token1() public {
        _leaderFloor(false);
    }

    function test_depth_aLeaderFloorAboveTheSpot_sellsNothingAndCarries() public {
        _setup(L, true);
        _hold(200);
        MoochVault.Limits memory l = _limits(L / 200);
        l.exitLeaderFloorBps = 100;
        vm.prank(owner);
        vault.setLimits(rWeth, l);
        uint256 amount = _pos();
        Out memory o = _send(rTok, rWeth, amount, (_spot(address(tok), amount) * 110) / 100); // the leader got 10% more
        assertEq(o.reason, uint256(MoochVault.SkipReason.GuardTripped));
        assertEq(_backlog(), _inv());
    }

    /// @dev A documented limit. The floor is relative to the spot at each delivery. With nobody arbitraging the pool back,
    ///      repeated partial exits walk its price down step by step, until the exit band (the leader's price against this
    ///      pool's spot) stops them.
    function test_limit_withoutArbitrage_partialExitsWalkThePriceUntilTheExitBandStopsThem() public {
        _setup(L, true);
        _hold(6_000);
        uint256 leaderPrice = _spot(address(tok), 1e18);
        uint256 sales;
        Out memory o = _send(rTok, rWeth, _pos(), (_pos() * leaderPrice) / 1e18);
        while (o.traded) {
            sales++;
            require(sales < 50, "the band must stop it");
            o = _send(rTok, rWeth, 1e12, (1e12 * leaderPrice) / 1e18); // the leader's price has not moved
        }
        assertEq(o.reason, uint256(MoochVault.SkipReason.RatioOutOfBand));
        uint256 fall = 10_000 - (_spot(address(tok), 1e18) * 10_000) / leaderPrice;
        console2.log("unarbitraged: partial sales before the band stops them / spot fall bps", sales, fall);
        assertGt(fall, 1_500, "far more than one exit's 5 percent");
        assertLt(fall, 2_600, "bounded near the 20 percent band");
        assertGt(_inv(), 0);
    }

    // ------------------------------------------------------------------ the backlog: staying proportional

    function test_backlog_theNextExitSellsTheCarriedPartPlusItsOwnShareOfTheRest() public {
        _setup(L, true);
        _hold(2_000);
        uint256 pos = _pos();
        Out memory first = _exitChecked((pos * 6) / 10); // asks for 60 percent, far more than fits
        uint256 owed = _backlog();
        assertApproxEqRel(owed + first.amountIn, (_inv() + first.amountIn) * 6 / 10, 1e12);
        uint256 intended = _inv() - owed;
        // the pool deepens, so everything asked for fits
        _restore();
        vm.prank(mm);
        router.modify(k, -6000, 6000, int256(L * 100));
        uint256 posNow = _pos();
        Out memory second = _exitChecked(posNow / 4);
        assertApproxEqRel(second.amountIn, owed + intended / 4, 1e12, "the whole backlog plus a quarter of the rest");
        assertEq(_backlog(), 0);
        assertApproxEqRel(_inv(), (intended * 3) / 4, 1e12, "and the holding is back in step with the leader");
        assertEq(second.residualEvents, 0);
    }

    function test_backlog_aLaterBuyDoesNotDiluteWhatIsOwed() public {
        _setup(L, true);
        _hold(2_000);
        _exitChecked(_pos()); // the leader leaves; only part fits
        uint256 owed = _backlog();
        assertEq(owed, _inv());
        _restore();
        vm.prank(owner);
        vault.setExitOnly(true);
        _send(rWeth, rTok, 100e18, _spot(address(weth), 100e18)); // the leader rebuys; the vault does not follow
        vm.prank(mm);
        router.modify(k, -6000, 6000, int256(L * 100));
        uint256 posNow = _pos();
        Out memory o = _exitChecked(posNow / 100);
        assertEq(o.amountIn, owed, "all that was owed, although the leader sold only 1 percent of the new lot");
    }

    function test_backlog_ofANewBuyTheNextExitTakesOnlyItsShare() public {
        _setup(L, true);
        _hold(2_000);
        _exitChecked(_pos());
        uint256 owed = _backlog();
        _restore();
        uint256 before_ = _inv();
        assertTrue(_buyAt(L / 200).traded);
        uint256 bought = _inv() - before_;
        _restore();
        vm.prank(mm);
        router.modify(k, -6000, 6000, int256(L * 100));
        uint256 posNow = _pos();
        Out memory o = _exitChecked(posNow / 10);
        assertApproxEqRel(o.amountIn, owed + bought / 10, 1e12);
    }

    function test_backlog_aRefusedExitAddsNothing() public {
        _setup(L, true);
        _hold(200);
        uint256 pos = _pos();
        vm.prank(owner);
        vault.setEnabled(false);
        _sellAt(pos / 4);
        assertEq(_backlog(), 0, "frozen: the vault refused, it did not try");
        vm.prank(owner);
        vault.setEnabled(true);
        Out memory o = _send(rTok, rWeth, pos / 4, 1); // far out of the exit band
        assertEq(o.reason, uint256(MoochVault.SkipReason.RatioOutOfBand));
        assertEq(_backlog(), 0);
    }

    function test_backlog_aFailedSwapIsAnAttempt_soItIsCarried() public {
        _setup(L, true);
        _hold(200);
        uint256 held = _inv();
        uint256 pos = _pos();
        vm.mockCallRevert(address(tok), abi.encodeWithSelector(tok.transfer.selector), "frozen");
        Out memory o = _sellAt(pos / 2);
        vm.clearMockedCalls();
        assertEq(o.reason, uint256(MoochVault.SkipReason.SwapFailed));
        assertApproxEqRel(_backlog(), held / 2, 1e12);
        o = _sellAt(DUST);
        assertApproxEqRel(o.amountIn, held / 2, 1e12);
        assertEq(_backlog(), 0);
    }

    function test_backlog_anOwnersWithdrawalComesOutOfItFirst() public {
        _setup(L, true);
        _hold(2_000);
        _exitChecked((_pos() * 6) / 10);
        uint256 owed = _backlog();
        uint256 inv = _inv();
        uint256 bal = tok.balanceOf(address(vault));
        assertEq(bal, inv);
        vm.prank(owner);
        vault.withdraw(address(tok), owed / 2);
        assertEq(_backlog(), owed - owed / 2);
        assertEq(_inv(), inv - owed / 2);
        uint256 rest = _backlog() + 5;
        vm.prank(owner);
        vault.withdraw(address(tok), rest);
        assertEq(_backlog(), 0, "never negative; the rest came out of the proportional holding");
    }

    function test_backlog_aWithdrawalOfUntrackedTokensLeavesItAlone() public {
        _setup(L, true);
        _hold(2_000);
        _exitChecked(_pos());
        uint256 owed = _backlog();
        tok.mint(address(vault), 5e18); // a donation, not part of the inventory
        vm.prank(owner);
        vault.withdraw(address(tok), 5e18);
        assertEq(_backlog(), owed);
    }

    // ------------------------------------------------------------------ the residual report

    function test_residual_isReportedWhenTheLeaderIsOutAndTheVaultIsNot_whateverStoppedTheSale() public {
        _setup(L, true);
        _hold(200);
        uint256 held = _inv();
        vm.prank(owner);
        vault.setEnabled(false);
        Out memory o = _sellAt(_pos());
        assertEq(o.reason, uint256(MoochVault.SkipReason.Disabled));
        assertEq(o.residualEvents, 1);
        assertEq(o.residual, held);
    }

    function test_residual_isNotReportedWhileTheLeaderStillHolds_norAfterACompleteExit_norOnABuy() public {
        _setup(L, true);
        _hold(200);
        assertEq(_buyAt(1e17).residualEvents, 0);
        _restore();
        assertEq(_sellAt(_pos() / 2).residualEvents, 0);
        _restore();
        Out memory o = _sellAt(_pos());
        assertEq(o.amountIn + _inv(), o.amountIn);
        assertEq(o.residualEvents, 0);
        assertEq(_buyAt(1e17).residualEvents, 0);
    }

    function test_residual_isReportedAgainByEachLaterSaleUntilItIsGone() public {
        _setup(L, true);
        _hold(1_500);
        uint256 reports;
        Out memory o = _sellAt(_pos());
        while (_inv() != 0) {
            assertEq(o.residualEvents, 1);
            assertEq(o.residual, _inv());
            reports++;
            _restore();
            o = _sellAt(DUST);
        }
        assertEq(o.residualEvents, 0);
        assertGe(reports, 2);
    }

    function test_residual_isReportedForEveryBaseThatStillHoldsTheToken() public {
        _setup(1e22, true);
        _buyAt(1e18);
        MockERC20 usd = _token("USD", 18);
        _fund(usd, mm, address(router), 1e33);
        _seed(pm, router, _key(address(usd), address(tok), 3000, 60), mm, 1e22, 0);
        address rUsd = makeAddr("rUsd");
        vm.startPrank(owner);
        vault.configureBase(rUsd, address(usd), 18, _limits(1e18));
        vault.configureToken(rTok, address(tok), 18, rUsd, 3000, 60);
        vm.stopPrank();
        usd.mint(address(vault), 1e24);
        assertTrue(_send(rUsd, rTok, 1e18, 0.995e18).traded);
        uint256 againstWeth = _inv();
        uint256 againstUsd = vault.inventory(address(usd), address(tok));
        assertGt(againstUsd, 0);
        vm.prank(owner);
        vault.setEnabled(false);
        uint256 all = _pos();
        vm.expectEmit(true, true, false, true, address(vault));
        emit MoochVault.ExitResidual(keccak256(abi.encode(nonce + 1)), address(tok), address(weth), againstWeth);
        vm.expectEmit(true, true, false, true, address(vault));
        emit MoochVault.ExitResidual(keccak256(abi.encode(nonce + 1)), address(tok), address(usd), againstUsd);
        assertEq(_sellAt(all).residualEvents, 2);
    }

    function test_residual_anotherLeadersSaleReportsNothing() public {
        _setup(L, true);
        _hold(200);
        vm.startPrank(owner);
        vault.resetLeaderPosition(rTok); // the tracked position is zero and the vault still holds
        vault.setEnabled(false);
        vm.stopPrank();
        vm.recordLogs();
        vm.prank(proxy);
        vault.mirror(watcherAddr, keccak256("w"), mm, rTok, rWeth, 5e12, 5e12, PROVENANCE_LEGS);
        assertEq(_read(vm.getRecordedLogs()).residualEvents, 0);
        assertEq(_sellAt(DUST).residualEvents, 1, "control: the leader's own sale reports it");
    }

    // ------------------------------------------------------------------ one token for another

    function test_tokenForToken_lowersThePositionOfTheTokenSold() public {
        _setup(1e22, true);
        _buyAt(1e18);
        uint256 pos = _pos();
        Out memory o = _send(rTok, rTokB, pos / 4, 777);
        assertEq(o.reason, uint256(MoochVault.SkipReason.NotBasePair), "still not mirrored");
        assertEq(_pos(), pos - pos / 4);
        assertEq(vault.leaderPosition(rTokB), 0, "what was received is not tracked");
        o = _send(rTok, rTokB, type(uint256).max, 777);
        assertEq(_pos(), 0, "floored at zero");
        assertEq(o.residualEvents, 1, "the leader is out of it and the vault is not");
        assertEq(o.residual, _inv());
    }

    function test_tokenForToken_appliesWhileFrozen_andNothingHappensForAnUntrackedToken() public {
        _setup(1e22, true);
        _buyAt(1e18);
        uint256 pos = _pos();
        vm.prank(owner);
        vault.setEnabled(false);
        _send(rTok, rTokB, pos / 2, 1);
        assertEq(_pos(), pos - pos / 2);
        vm.recordLogs();
        vm.prank(proxy);
        vault.mirror(watcherAddr, keccak256("other"), leader, rTokB, rTok, 5, 5, PROVENANCE_LEGS);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertEq(logs.length, 1, "only the skip: no position to move");
        assertEq(vault.leaderPosition(rTok), pos - pos / 2, "the token received does not gain a position");
    }

    function test_tokenForToken_ignoresAnotherLeaderAndZeroAmounts() public {
        _setup(1e22, true);
        _buyAt(1e18);
        uint256 pos = _pos();
        vm.prank(proxy);
        vault.mirror(watcherAddr, keccak256("w"), mm, rTok, rTokB, 5, 5, PROVENANCE_LEGS);
        _send(rTok, rTokB, 0, 5);
        _send(rTok, rTokB, 5, 0);
        assertEq(_pos(), pos);
    }

    function test_tokenForToken_aSaleIntoARemovedBaseAlsoCounts() public {
        _setup(1e22, true);
        _buyAt(1e18);
        uint256 pos = _pos();
        address rUsd = makeAddr("rUsd");
        vm.startPrank(owner);
        vault.configureBase(rUsd, address(_token("USD", 18)), 18, _limits(1e18));
        vm.stopPrank();
        vm.prank(owner);
        vault.removeBase(rUsd);
        _send(rTok, rUsd, pos / 2, 1);
        assertEq(_pos(), pos - pos / 2, "the leader sold the token, whatever the vault now thinks of what it got");
    }

    // ------------------------------------------------------------------ a pool with no active liquidity

    function _emptyThePool() internal {
        vm.prank(mm);
        router.modify(k, -6000, 6000, -int256(liq));
    }

    function _assertUntracked(uint256 pos) internal {
        Out memory o = _send(rWeth, rTok, 1e17, _spot(address(weth), 1e17)); // exactly on the (meaningless) spot
        assertEq(o.reason, uint256(MoochVault.SkipReason.MarketUnfillable));
        assertEq(_pos(), pos, "not tracked");
    }

    function test_noLiquidity_aBuyIsUnclassifiable_underEveryGate() public {
        _setup(L, true);
        _buyAt(1e17);
        uint256 pos = _pos();
        _emptyThePool();
        _assertUntracked(pos);
        vm.prank(owner);
        vault.setExitOnly(true);
        _assertUntracked(pos);
        vm.prank(owner);
        vault.setEnabled(false);
        _assertUntracked(pos);
    }

    function test_noLiquidity_liquidityAwayFromTheSpotDoesNotCount() public {
        _setup(L, true);
        vm.prank(mm);
        router.modify(k, 600, 1200, 1e22);
        _emptyThePool();
        _assertUntracked(0);
    }

    function test_noLiquidity_withTheBandOffNothingIsJudged_soNothingChanges() public {
        _setup(L, true);
        _emptyThePool();
        vm.prank(owner);
        vault.setRefBand(rWeth, 0);
        _send(rWeth, rTok, 1e17, 5e18);
        assertEq(_pos(), 5e18, "the owner switched the check off");
    }

    // ------------------------------------------------------------------ the position reset, in amounts actually sold

    /// @dev From the same state, one exit after a reset sells at least as much as the same exit without it.
    function testFuzz_reset_oneExitNeverSellsLessAfterAReset(uint256 depth, uint256 share, bool tokenIsToken0) public {
        _setup(L, tokenIsToken0);
        _hold(bound(depth, 100, 3_000));
        share = bound(share, 1e9, 2e18);
        uint256 amount = FullMath.mulDiv(_pos(), share, 1e18);
        uint256 snap = vm.snapshotState();
        Out memory without_ = _sellAt(amount);
        uint256 soldWithout = without_.traded ? without_.amountIn : 0;
        vm.revertToState(snap);
        vm.prank(owner);
        vault.resetLeaderPosition(rTok);
        Out memory with_ = _sellAt(amount);
        uint256 soldWith = with_.traded ? with_.amountIn : 0;
        assertGe(soldWith + 1e6, soldWithout, "the amount SOLD never falls, up to swap rounding");
        if (soldWithout != 0) assertGt(soldWith, 0);
    }

    /// @dev Over a whole run of leader trades, with the pool arbitraged back after each and no buy cap binding, the vault
    ///      never holds more after a reset than it would have held without one.
    function testFuzz_reset_overAnySequenceTheVaultNeverHoldsMore(uint256 depth, uint256 seed, bool tokenIsToken0)
        public
    {
        _setup(L, tokenIsToken0);
        _hold(bound(depth, 100, 2_500));
        uint256 snap = vm.snapshotState();
        uint256[8] memory without_ = _run(seed);
        vm.revertToState(snap);
        vm.prank(owner);
        vault.resetLeaderPosition(rTok);
        uint256[8] memory with_ = _run(seed);
        for (uint256 i = 0; i < 8; i++) {
            assertLe(with_[i], without_[i] + 1e9, "holding after step i, up to swap rounding");
        }
    }

    function _run(uint256 seed) internal returns (uint256[8] memory holding) {
        for (uint256 i = 0; i < 8; i++) {
            uint256 x = uint256(keccak256(abi.encode(seed, i)));
            if (x % 4 == 0) {
                _buyAt(1e16 + ((x >> 8) % (L / 400)));
            } else {
                // the amount is the same in both runs: it comes from the seed, not from the vault's record
                _sellAt(1e15 + ((x >> 8) % (L / 20)));
            }
            _restore();
            holding[i] = _inv();
        }
    }

    /// @dev The one way a reset can leave the vault holding more: selling frees room under a cap, so a later leader buy
    ///      that the cap would have refused is followed. Those tokens are new and tracked, not stale.
    function test_reset_canFreeCapRoomSoALaterBuyIsFollowed() public {
        _setup(1e22, true);
        _buyAt(1e18);
        MoochVault.Limits memory l = _limits(1e22 / 200);
        l.maxOpenExposure = vault.totalCostBasis(address(weth));
        l.minBuySize = 1e17;
        vm.prank(owner);
        vault.setLimits(rWeth, l);
        _restore();
        uint256 snap = vm.snapshotState();
        _sellAt(1e9);
        _restore();
        assertEq(_buyAt(1e18).reason, uint256(MoochVault.SkipReason.ExposureExceeded));
        uint256 without_ = _inv();
        vm.revertToState(snap);
        vm.prank(owner);
        vault.resetLeaderPosition(rTok);
        _sellAt(1e9);
        assertEq(_inv(), 0);
        _restore();
        assertTrue(_buyAt(1e18).traded);
        assertApproxEqRel(_inv(), without_, 0.01e18, "a new, tracked lot in place of the old one");
    }

    // ------------------------------------------------------------------ gas, with exactly the gas the vault receives

    /// @dev Margin guard for the second attempt. It only runs if what the first attempt leaves, less what is held back for
    ///      the bookkeeping, is enough for a swap: with 460,000 delivered, 60,000 under the real budget, it still must.
    function _twoAttemptsWithLessGas(bool tokenIsToken0) internal {
        _unevenPool(tokenIsToken0);
        (uint256 amount, uint256 gets) = _worstSetting();
        vm.cool(address(vault));
        vm.cool(address(pm));
        vm.cool(address(weth));
        vm.cool(address(tok));
        vm.recordLogs();
        vm.prank(proxy);
        vault.mirror{gas: 460_000}(
            watcherAddr, keccak256("less gas"), leader, rTok, rWeth, amount, gets, PROVENANCE_LEGS
        );
        assertTrue(_read(vm.getRecordedLogs()).traded, "no capacity skip with 60,000 to spare");
    }

    function test_gas_twoAttemptsKeepMargin_token0() public {
        _twoAttemptsWithLessGas(true);
    }

    function test_gas_twoAttemptsKeepMargin_token1() public {
        _twoAttemptsWithLessGas(false);
    }

    function test_gas_partialExit_everyExitFeatureAtOnce() public {
        _setup(L, true);
        _hold(2_000);
        (uint256 amount, uint256 gets) = _worstSetting();
        (uint256 used, Out memory o) = _coldCallback(rTok, rWeth, amount, gets);
        assertTrue(o.traded, "executes within the budget");
        assertEq(o.residualEvents, 1);
        assertTrue(vault.ethLowSignalled());
        console2.log("gas partial exit, first sale, residual, EthLow", used);
        assertLt(used, 470_000);
    }

    function _gasUneven(bool tokenIsToken0) internal {
        _unevenPool(tokenIsToken0);
        (uint256 amount, uint256 gets) = _worstSetting();
        vm.expectCall(address(vault), abi.encodeWithSelector(vault.executeSwap.selector), 2);
        (uint256 used, Out memory o) = _coldCallback(rTok, rWeth, amount, gets);
        console2.log("gas uneven liquidity (two attempts), reason if skipped", used, o.reason);
        assertTrue(o.traded, "both attempts fit the budget");
        assertEq(o.residualEvents, 1);
    }

    function test_gas_partialExit_unevenLiquidityNeedsTwoAttempts_token0() public {
        _gasUneven(true);
    }

    function test_gas_partialExit_unevenLiquidityNeedsTwoAttempts_token1() public {
        _gasUneven(false);
    }
}
