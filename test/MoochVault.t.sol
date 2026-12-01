// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.29;

import {MoochVaultAnyPool} from "./utils/MoochVaultAnyPool.sol";
import {Vm, stdStorage, StdStorage} from "forge-std/Test.sol";
import {console2} from "forge-std/console2.sol";
import {Pool} from "v4-core/libraries/Pool.sol";
import {FullMath} from "v4-core/libraries/FullMath.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {IPayable} from "reactive-lib-omni/interfaces/IPayable.sol";
import {AbstractCallback} from "reactive-lib-omni/base/AbstractCallback.sol";
import {AbstractPayer} from "reactive-lib-omni/base/AbstractPayer.sol";

import {MoochVault} from "../src/MoochVault.sol";
import {V4Swapper} from "../src/libs/V4Swapper.sol";
import {PROVENANCE_DIRECT, PROVENANCE_LEGS} from "../src/interfaces/IMoochVault.sol";
import {MockERC20} from "./utils/MockERC20.sol";
import {MockCallbackProxy} from "./utils/MockCallbackProxy.sol";
import {GasHogERC20} from "./utils/GasHogERC20.sol";
import {TestRouter} from "./utils/TestRouter.sol";
import {V4Fixture} from "./utils/V4Fixture.sol";

/// @dev The vault against a real Uniswap v4 PoolManager. The callback proxy and the watcher are plain addresses here;
///      the watcher-to-vault path is covered in MoochIntegration.t.sol.
uint256 constant WATCHER_MIN_CALLBACK_GAS = 650_000;

contract MoochVaultTest is V4Fixture {
    using stdStorage for StdStorage;

    bytes32 internal constant MIRRORED_SIG =
        keccak256("Mirrored(bytes32,bool,address,address,uint256,uint256,bool,uint8)");
    bytes32 internal constant SKIPPED_SIG = keccak256("Skipped(bytes32,uint8,address,address,uint8)");

    IPoolManager internal pm;
    TestRouter internal router;
    MockERC20 internal weth; // base asset (local)
    MockERC20 internal tok; // mirrored token (local)
    MockERC20 internal six; // a 6-decimal token
    MoochVault internal vault;
    PoolKey internal kPool;

    address internal proxy = makeAddr("proxy");
    address internal watcher = makeAddr("watcher");
    address internal owner = makeAddr("owner");
    address internal leader = makeAddr("leader");
    address internal lp = makeAddr("lp");
    address internal stranger = makeAddr("stranger");
    // origin-chain addresses as they appear in the leader's swaps
    address internal rWeth = makeAddr("rWeth");
    address internal rTok = makeAddr("rTok");
    address internal rOther = makeAddr("rOther");

    uint256 internal constant CAP = 1e18;
    uint8 internal constant PROV = PROVENANCE_DIRECT;
    uint256 internal nonce;

    /// @dev The vault's outcome events only: `Mirrored` or `Skipped`. Bookkeeping events (`LeaderPositionUpdated`,
    ///      `Realized`) are read separately where a test cares about them.
    function _isOutcome(Vm.Log memory l) internal view returns (bool) {
        return l.emitter == address(vault) && l.topics.length > 0
            && (l.topics[0] == MIRRORED_SIG || l.topics[0] == SKIPPED_SIG);
    }

    function setUp() public {
        pm = _deployPoolManager();
        router = new TestRouter(pm);
        weth = _token("WETH", 18);
        tok = _token("TOK", 18);
        six = _token("SIX", 6);
        _fund(weth, lp, address(router), 1e30);
        _fund(tok, lp, address(router), 1e30);
        kPool = _key(address(weth), address(tok), 3000, 60);
        _seed(pm, router, kPool, lp, 1e24, 0);

        vault = new MoochVaultAnyPool(
            IPayable(payable(proxy)), watcher, pm, owner, leader, address(weth), rWeth, 18, _limits(CAP, 100)
        );
        vm.startPrank(owner);
        vault.configureToken(rTok, address(tok), 18, rWeth, 3000, 60);
        vault.setEnabled(true);
        vm.stopPrank();
        weth.mint(address(vault), 10e18);
    }

    // ------------------------------------------------------------------ helpers

    function _limits(uint256 cap, uint16 slippage) internal pure returns (MoochVault.Limits memory) {
        return MoochVault.Limits(slippage, 0, 0, 0, slippage < 500 ? 500 : slippage, 0, cap, 0, 0, 0, 0, 0);
    }

    function _cap() internal view returns (uint256 cap) {
        (,,,,,, cap,,,,,) = vault.limits(rWeth);
    }

    function _slip() internal view returns (uint16 bps) {
        (bps,,,,,,,,,,,) = vault.limits(rWeth);
    }

    function _tx() internal returns (bytes32) {
        return keccak256(abi.encode("leader tx", ++nonce));
    }

    /// @dev Call mirror as the callback proxy and return the vault's own events.
    function _mirror(bytes32 txh, address sold, address bought, uint256 amtSold, uint256 amtBought)
        internal
        returns (Vm.Log[] memory mine)
    {
        vm.recordLogs();
        vm.prank(proxy);
        vault.mirror(watcher, txh, leader, sold, bought, amtSold, amtBought, PROV);
        Vm.Log[] memory all = vm.getRecordedLogs();
        uint256 n;
        for (uint256 i = 0; i < all.length; i++) {
            if (_isOutcome(all[i])) n++;
        }
        mine = new Vm.Log[](n);
        n = 0;
        for (uint256 i = 0; i < all.length; i++) {
            if (_isOutcome(all[i])) mine[n++] = all[i];
        }
    }

    function _mirrorWithProvenance(
        bytes32 txh,
        address sold,
        address bought,
        uint256 amtSold,
        uint256 amtBought,
        uint8 prov
    ) internal returns (Vm.Log[] memory mine) {
        vm.recordLogs();
        vm.prank(proxy);
        vault.mirror(watcher, txh, leader, sold, bought, amtSold, amtBought, prov);
        Vm.Log[] memory all = vm.getRecordedLogs();
        uint256 n;
        for (uint256 i = 0; i < all.length; i++) {
            if (_isOutcome(all[i])) n++;
        }
        mine = new Vm.Log[](n);
        n = 0;
        for (uint256 i = 0; i < all.length; i++) {
            if (_isOutcome(all[i])) mine[n++] = all[i];
        }
    }

    function _buy(uint256 base, uint256 tokens) internal returns (Vm.Log[] memory) {
        return _mirror(_tx(), rWeth, rTok, base, tokens);
    }

    function _sell(uint256 tokens, uint256 base) internal returns (Vm.Log[] memory) {
        return _mirror(_tx(), rTok, rWeth, tokens, base);
    }

    function _mirrored(Vm.Log[] memory ev)
        internal
        view
        returns (bool isBuy, uint256 amountIn, uint256 amountOut, bool clipped)
    {
        require(ev.length == 1 && ev[0].topics[0] == MIRRORED_SIG, "expected one Mirrored");
        address base;
        uint8 provenance;
        (isBuy, base, amountIn, amountOut, clipped, provenance) =
            abi.decode(ev[0].data, (bool, address, uint256, uint256, bool, uint8));
        require(base == address(weth) && provenance == PROV, "event names the base and records the provenance");
    }

    function _skipped(Vm.Log[] memory ev) internal pure returns (MoochVault.SkipReason reason) {
        require(ev.length == 1 && ev[0].topics[0] == SKIPPED_SIG, "expected one Skipped");
        reason = MoochVault.SkipReason(uint256(ev[0].topics[2]));
    }

    function _unchanged(uint256 wethBefore, uint256 tokBefore, uint256 invBefore) internal view {
        assertEq(weth.balanceOf(address(vault)), wethBefore, "base balance unchanged");
        assertEq(tok.balanceOf(address(vault)), tokBefore, "token balance unchanged");
        assertEq(vault.inventory(address(weth), address(tok)), invBefore, "inventory unchanged");
    }

    // ------------------------------------------------------------------ construction and configuration

    function test_initialState() public view {
        assertEq(vault.owner(), owner);
        assertEq(vault.LEADER(), leader);
        (address baseLocal, uint8 baseDecimals, bool baseActive) = vault.bases(rWeth);
        assertEq(baseLocal, address(weth));
        assertEq(baseDecimals, 18);
        assertTrue(baseActive);
        assertEq(address(vault._SERVICE_PROVIDER()), proxy);
        assertEq(vault._CALLBACK_SENDER(), watcher);
        assertEq(_cap(), CAP);
        assertEq(_slip(), 100);
        assertEq(address(vault.POOL_MANAGER()), address(pm));
    }

    function test_mirroringStartsDisabled() public {
        MoochVault fresh = new MoochVaultAnyPool(
            IPayable(payable(proxy)), watcher, pm, owner, leader, address(weth), rWeth, 18, _limits(CAP, 100)
        );
        assertFalse(fresh.enabled());
    }

    function test_constructor_rejectsBadArguments() public {
        vm.expectRevert(MoochVault.ZeroAddress.selector);
        new MoochVaultAnyPool(
            IPayable(payable(address(0))), watcher, pm, owner, leader, address(weth), rWeth, 18, _limits(CAP, 100)
        );
        vm.expectRevert(MoochVault.ZeroAddress.selector);
        new MoochVaultAnyPool(
            IPayable(payable(proxy)), address(0), pm, owner, leader, address(weth), rWeth, 18, _limits(CAP, 100)
        );
        vm.expectRevert(MoochVault.ZeroAddress.selector);
        new MoochVaultAnyPool(
            IPayable(payable(proxy)), watcher, pm, address(0), leader, address(weth), rWeth, 18, _limits(CAP, 100)
        );
        vm.expectRevert(MoochVault.ZeroAddress.selector);
        new MoochVaultAnyPool(
            IPayable(payable(proxy)), watcher, pm, owner, address(0), address(weth), rWeth, 18, _limits(CAP, 100)
        );
        vm.expectRevert(MoochVault.ZeroAddress.selector);
        new MoochVaultAnyPool(
            IPayable(payable(proxy)), watcher, pm, owner, leader, address(weth), address(0), 18, _limits(CAP, 100)
        );
        vm.expectRevert(abi.encodeWithSelector(MoochVault.DecimalsMismatch.selector, 18, 6));
        new MoochVaultAnyPool(IPayable(payable(proxy)), watcher, pm, owner, leader, address(weth), rWeth, 6, _limits(CAP, 100));
        vm.expectRevert(MoochVault.InvalidLimits.selector);
        new MoochVaultAnyPool(IPayable(payable(proxy)), watcher, pm, owner, leader, address(weth), rWeth, 18, _limits(0, 100));
        vm.expectRevert(MoochVault.InvalidLimits.selector);
        new MoochVaultAnyPool(
            IPayable(payable(proxy)), watcher, pm, owner, leader, address(weth), rWeth, 18, _limits(CAP, 1001)
        );
    }

    function test_configuration_isOwnerOnly() public {
        vm.startPrank(stranger);
        vm.expectRevert(MoochVault.NotOwner.selector);
        vault.configureToken(rOther, address(six), 6, rWeth, 3000, 60);
        vm.expectRevert(MoochVault.NotOwner.selector);
        vault.removeToken(rTok);
        vm.expectRevert(MoochVault.NotOwner.selector);
        vault.setLimits(rWeth, _limits(1, 1));
        vm.expectRevert(MoochVault.NotOwner.selector);
        vault.setEnabled(false);
        vm.expectRevert(MoochVault.NotOwner.selector);
        vault.withdraw(address(weth), 1);
        vm.expectRevert(MoochVault.NotOwner.selector);
        vault.transferOwnership(stranger);
        vm.stopPrank();
    }

    function test_configureToken_validates() public {
        vm.startPrank(owner);
        vm.expectRevert(MoochVault.InvalidToken.selector);
        vault.configureToken(address(0), address(tok), 18, rWeth, 3000, 60);
        vm.expectRevert(MoochVault.InvalidToken.selector);
        vault.configureToken(rTok, address(0), 18, rWeth, 3000, 60);
        vm.expectRevert(MoochVault.InvalidToken.selector);
        vault.configureToken(rWeth, address(tok), 18, rWeth, 3000, 60); // the remote base asset is not a mirrored token
        vm.expectRevert(MoochVault.InvalidToken.selector);
        vault.configureToken(rTok, address(weth), 18, rWeth, 3000, 60); // the local base asset is not a mirrored token
        vm.expectRevert(abi.encodeWithSelector(MoochVault.DecimalsMismatch.selector, 6, 18));
        vault.configureToken(rOther, address(six), 18, rWeth, 3000, 60);
        vm.expectRevert(MoochVault.PoolNotInitialized.selector);
        vault.configureToken(rOther, address(six), 6, rWeth, 3000, 60); // no pool for this token
        vm.expectRevert(MoochVault.PoolNotInitialized.selector);
        vault.configureToken(rTok, address(tok), 18, rWeth, 500, 10); // wrong fee tier: that pool does not exist
        vm.stopPrank();
    }

    function test_limits_areBounded() public {
        vm.startPrank(owner);
        vault.setLimits(rWeth, _limits(5e18, 1000));
        assertEq(_cap(), 5e18);
        assertEq(_slip(), 1000);
        vm.expectRevert(MoochVault.InvalidLimits.selector);
        vault.setLimits(rWeth, _limits(0, 100));
        vm.expectRevert(MoochVault.InvalidLimits.selector);
        vault.setLimits(rWeth, _limits(1e18, 1001));
        vm.stopPrank();
    }

    function test_ownership_isTwoStep() public {
        vm.prank(owner);
        vault.transferOwnership(stranger);
        assertEq(vault.owner(), owner, "unchanged until accepted");
        vm.prank(makeAddr("someoneElse"));
        vm.expectRevert(MoochVault.NotPendingOwner.selector);
        vault.acceptOwnership();
        vm.prank(stranger);
        vault.acceptOwnership();
        assertEq(vault.owner(), stranger);
        assertEq(vault.pendingOwner(), address(0));
        vm.prank(owner);
        vm.expectRevert(MoochVault.NotOwner.selector);
        vault.setEnabled(false);
    }

    // ------------------------------------------------------------------ authorization

    function test_mirror_onlyTheCallbackProxy() public {
        vm.prank(stranger);
        vm.expectRevert(abi.encodeWithSelector(AbstractPayer.NotAuthorized.selector, stranger, proxy));
        vault.mirror(watcher, _tx(), leader, rWeth, rTok, 1e18, 1e18, PROV);
        vm.prank(owner);
        vm.expectRevert(abi.encodeWithSelector(AbstractPayer.NotAuthorized.selector, owner, proxy));
        vault.mirror(watcher, _tx(), leader, rWeth, rTok, 1e18, 1e18, PROV);
    }

    function test_mirror_onlyOnBehalfOfTheBoundWatcher() public {
        address imposter = makeAddr("imposter");
        vm.prank(proxy);
        vm.expectRevert(abi.encodeWithSelector(AbstractCallback.CallbackNotAuthorized.selector, imposter, watcher));
        vault.mirror(imposter, _tx(), leader, rWeth, rTok, 1e18, 1e18, PROV);
    }

    function test_internalEntrypoints_areNotCallableFromOutside() public {
        vm.expectRevert(MoochVault.NotSelf.selector);
        vault.executeSwap(address(weth), address(tok), 3000, 60, 1e18, 0, 0);
        vm.expectRevert(V4Swapper.NotPoolManager.selector);
        vault.unlockCallback("");
    }

    // ------------------------------------------------------------------ BUY

    function test_buy_spendsLeaderNotionalWithinCapAndRecordsInventory() public {
        uint256 wethBefore = weth.balanceOf(address(vault));
        Vm.Log[] memory ev = _buy(3e17, 3e17); // the leader paid 0.3 base for 0.3 token (price 1)
        (bool isBuy, uint256 amountIn, uint256 amountOut, bool clipped) = _mirrored(ev);
        assertTrue(isBuy);
        assertEq(amountIn, 3e17, "spends the leader's own notional, not more");
        assertFalse(clipped);
        assertEq(weth.balanceOf(address(vault)), wethBefore - 3e17);
        assertEq(tok.balanceOf(address(vault)), amountOut);
        assertEq(vault.inventory(address(weth), address(tok)), amountOut, "inventory = what mirroring acquired");
        assertGt(amountOut, 2.98e17, "about 0.3% fee, tiny impact");
        console2.log("buy: leader notional 0.3, spent", amountIn, "received", amountOut);
    }

    function test_buy_isClippedToThePerTradeCap() public {
        uint256 wethBefore = weth.balanceOf(address(vault));
        Vm.Log[] memory ev = _buy(5e18, 5e18); // the leader paid 5 base, the cap is 1
        (, uint256 amountIn,, bool clipped) = _mirrored(ev);
        assertEq(amountIn, CAP, "never more than the cap");
        assertTrue(clipped);
        assertEq(weth.balanceOf(address(vault)), wethBefore - CAP);
        console2.log("cap: leader notional 5, cap 1, spent", amountIn);
    }

    function test_buy_neverExceedsWhatTheVaultHolds() public {
        vm.prank(owner);
        vault.withdraw(address(weth), 10e18 - 4e17); // leave 0.4
        Vm.Log[] memory ev = _buy(1e18, 1e18);
        (, uint256 amountIn,, bool clipped) = _mirrored(ev);
        assertEq(amountIn, 4e17);
        assertTrue(clipped);
        assertEq(weth.balanceOf(address(vault)), 0);
    }

    function test_buy_withNoBaseAssetIsSkipped() public {
        vm.prank(owner);
        vault.withdraw(address(weth), 10e18);
        Vm.Log[] memory ev = _buy(1e18, 1e18);
        assertEq(uint256(_skipped(ev)), uint256(MoochVault.SkipReason.InsufficientFunds));
    }

    // ------------------------------------------------------------------ SELL and inventory accounting

    function test_sell_onlyAgainstMirroredInventory() public {
        // The vault holds 100 tokens that it did NOT acquire by mirroring (the owner sent them in).
        tok.mint(address(vault), 100e18);
        (uint256 w0, uint256 t0, uint256 i0) = (
            weth.balanceOf(address(vault)), tok.balanceOf(address(vault)), vault.inventory(address(weth), address(tok))
        );
        assertEq(i0, 0);
        Vm.Log[] memory ev = _sell(1e18, 1e18);
        assertEq(
            uint256(_skipped(ev)),
            uint256(MoochVault.SkipReason.InsufficientInventory),
            "cannot sell what was never bought by mirroring"
        );
        _unchanged(w0, t0, i0);
        console2.log("sell with 100 tokens held but inventory 0 -> skipped, nothing sold");
    }

    function test_sell_afterABuy_sellsMirroredInventoryAndReducesIt() public {
        Vm.Log[] memory b = _buy(1e18, 1e18);
        (,, uint256 got,) = _mirrored(b);
        assertEq(vault.inventory(address(weth), address(tok)), got);

        uint256 wethBefore = weth.balanceOf(address(vault));
        // The leader bought 1e18 tokens (its tracked position) and now sells 5e17 of them: half. The follower sells half of
        // its OWN inventory, which is a little under 5e17 because of the pool fee, not the leader's absolute 5e17.
        Vm.Log[] memory ev = _sell(5e17, 5e17);
        (bool isBuy, uint256 amountIn, uint256 amountOut, bool clipped) = _mirrored(ev);
        assertFalse(isBuy);
        assertEq(amountIn, got * 5e17 / 1e18, "half of the follower's inventory");
        assertFalse(clipped);
        assertEq(vault.inventory(address(weth), address(tok)), got - amountIn);
        assertEq(weth.balanceOf(address(vault)), wethBefore + amountOut);
        assertEq(tok.balanceOf(address(vault)), got - amountIn);
    }

    function test_sell_largerThanTrackedPosition_clampsToTheFullInventory() public {
        Vm.Log[] memory b = _buy(1e18, 1e18); // the leader's tracked position is 1e18
        (,, uint256 got,) = _mirrored(b);
        Vm.Log[] memory ev = _sell(2e18, 2e18); // the leader sells 2: more than it was seen to buy
        (, uint256 amountIn,, bool clipped) = _mirrored(ev);
        assertEq(amountIn, got, "sells all of the inventory and no more");
        assertTrue(clipped, "the fraction was clamped to 1");
        assertEq(vault.inventory(address(weth), address(tok)), 0);
        assertEq(tok.balanceOf(address(vault)), 0);
    }

    /// @dev Exits are proportional and never limited by the per-trade cap. With a tiny cap and several small mirrored buys,
    ///      a sale worth more than the cap still sells its full proportional share of the inventory.
    function test_sell_isProportionalAndNotLimitedByThePerTradeCap() public {
        vm.prank(owner);
        vault.setLimits(rWeth, _limits(1e17, 100)); // cap 0.1 base per buy
        _buy(1e17, 1e17);
        _buy(1e17, 1e17);
        _buy(1e17, 1e17);
        uint256 inv = vault.inventory(address(weth), address(tok)); // about 0.299
        assertGt(inv, 2.9e17);
        // The leader's tracked position is 3e17 (three buys of 1e17). It sells 2.5e17 of it: 5/6.
        Vm.Log[] memory ev = _sell(2.5e17, 2.5e17);
        (, uint256 amountIn,, bool clipped) = _mirrored(ev);
        uint256 fraction = uint256(2.5e17) * 1e18 / 3e17;
        assertEq(amountIn, inv * fraction / 1e18, "the proportional share of the inventory, not the cap");
        assertGt(amountIn, _cap(), "larger than the cap");
        assertFalse(clipped, "the fraction was not clamped");
        assertEq(vault.inventory(address(weth), address(tok)), inv - amountIn);
    }

    /// @dev A leader full exit larger than both the cap and the vault's inventory fully unwinds the mirrored position in a
    ///      single callback.
    function test_sell_leaderFullExitLargerThanTheCap_fullyUnwindsInventoryInOneCallback() public {
        vm.prank(owner);
        vault.setLimits(rWeth, _limits(1e17, 100));
        _buy(1e17, 1e17);
        _buy(1e17, 1e17);
        _buy(1e17, 1e17);
        uint256 inv = vault.inventory(address(weth), address(tok));
        assertGt(inv, _cap(), "the position is larger than the cap");
        uint256 wethBefore = weth.balanceOf(address(vault));
        Vm.Log[] memory ev = _sell(50e18, 50e18); // the leader exits 50 tokens
        (bool isBuy, uint256 amountIn, uint256 amountOut, bool clipped) = _mirrored(ev);
        assertFalse(isBuy);
        assertEq(amountIn, inv, "sells the entire mirrored inventory");
        assertTrue(clipped, "clamped to inventory");
        assertEq(vault.inventory(address(weth), address(tok)), 0, "inventory fully unwound");
        assertEq(tok.balanceOf(address(vault)), 0);
        assertEq(weth.balanceOf(address(vault)), wethBefore + amountOut);
        console2.log("full exit: cap", _cap(), "inventory sold", amountIn);
    }

    function test_withdrawal_neverLeavesInventoryAboveBalance() public {
        Vm.Log[] memory b = _buy(1e18, 1e18);
        (,, uint256 got,) = _mirrored(b);
        vm.prank(owner);
        vault.withdraw(address(tok), got - 1e17);
        assertEq(tok.balanceOf(address(vault)), 1e17);
        assertEq(vault.inventory(address(weth), address(tok)), 1e17, "inventory clamps to what is still held");
        Vm.Log[] memory ev = _sell(1e18, 1e18);
        (, uint256 amountIn,,) = _mirrored(ev);
        assertEq(amountIn, 1e17);
    }

    // ------------------------------------------------------------------ price safety

    /// @dev A front-run that pushes this pool's price against the buy before the callback lands (a mempool sandwich of the
    ///      callback). The buy's floor comes from the leader's price, which the attacker cannot move, so the swap misses it
    ///      and the buy is skipped as a guard trip. It does not touch the failure streak.
    function test_guard_aSandwichThatMovesThePoolAgainstABuyTripsTheGuardAndNotTheBreaker() public {
        MoochVault.Limits memory l = _lim();
        l.failureStreakThreshold = 1;
        _setLim(l);
        (uint256 w0, uint256 t0, uint256 i0) = (
            weth.balanceOf(address(vault)), tok.balanceOf(address(vault)), vault.inventory(address(weth), address(tok))
        );
        _frontRun(5e22); // the attacker buys the token first: its price rises about 10% against the vault's buy
        bytes32 txh = _tx();
        Vm.Log[] memory ev = _mirror(txh, rWeth, rTok, 1e18, 1e18); // the leader's price is 1 token per base
        assertEq(uint256(_skipped(ev)), uint256(MoochVault.SkipReason.GuardTripped));
        _unchanged(w0, t0, i0);
        assertTrue(vault.processed(txh), "a guarded trade is not retried");
        assertEq(_controls().failureStreak, 0);
        assertFalse(_controls().breakerTripped);
    }

    function _frontRun(uint256 baseIn) internal {
        _fund(weth, trader, address(router), baseIn);
        TestRouter.Hop[] memory h = new TestRouter.Hop[](1);
        h[0] = TestRouter.Hop(kPool, address(weth) < address(tok), baseIn);
        vm.prank(trader);
        router.swapPath(h);
    }

    /// @dev Basis: the leader's market and this one differ. A buy whose local price is somewhat worse than the leader's,
    ///      within the tolerance, executes; beyond it, it is not followed.
    function test_basis_aBuyUpToTheToleranceWorseThanTheLeadersExecutesAndBeyondItDoesNot() public {
        vm.prank(owner);
        vault.setLimits(rWeth, _limits(CAP, 300)); // the recommended 3% buy tolerance
        // the leader got 1.01 tokens per base, this pool gives about 0.997: about 1.3% worse, inside 3%
        (, uint256 spent, uint256 out,) = _mirrored(_mirror(_tx(), rWeth, rTok, 1e18, 1.01e18));
        assertEq(spent, 1e18);
        assertGt(out, 0.99e18);
        // the leader got 2 per base: this pool is about 50% worse, far outside 3%
        assertEq(
            uint256(_skipped(_mirror(_tx(), rWeth, rTok, 1e18, 2e18))), uint256(MoochVault.SkipReason.GuardTripped)
        );
    }

    function test_minimumOut_isEnforcedAtTheToleranceBoundary() public {
        // The pool's 0.3% fee means a price-1 trade returns about 0.997. Tolerance 10 bps is too tight, 50 bps is enough.
        vm.prank(owner);
        vault.setLimits(rWeth, _limits(CAP, 10));
        (uint256 w0, uint256 t0, uint256 i0) = (
            weth.balanceOf(address(vault)), tok.balanceOf(address(vault)), vault.inventory(address(weth), address(tok))
        );
        Vm.Log[] memory tight = _buy(1e18, 1e18);
        assertEq(
            uint256(_skipped(tight)), uint256(MoochVault.SkipReason.GuardTripped), "0.1% tolerance rejects a 0.3% fee"
        );
        _unchanged(w0, t0, i0);

        vm.prank(owner);
        vault.setLimits(rWeth, _limits(CAP, 50));
        Vm.Log[] memory ok = _buy(1e18, 1e18);
        (,, uint256 out,) = _mirrored(ok);
        assertGe(out, 1e18 * (10_000 - 50) / 10_000, "output cleared the minimum");
        console2.log("min-out: 10 bps tolerance rejected, 50 bps accepted, out", out);
    }

    function test_guard_appliesToSellsToo() public {
        _buy(1e18, 1e18);
        uint256 inv = vault.inventory(address(weth), address(tok));
        Vm.Log[] memory ev = _guardSell(1e18, 1e18); // the pre-trade read is 4x better than the swap then gives
        assertEq(uint256(_skipped(ev)), uint256(MoochVault.SkipReason.GuardTripped));
        assertEq(vault.inventory(address(weth), address(tok)), inv, "a rejected sell leaves inventory alone");
    }

    function test_swapFailure_isReportedNotReverted() public {
        // Make the base token refuse transfers so settlement fails inside the swap.
        vm.mockCallRevert(address(weth), abi.encodeWithSelector(weth.transfer.selector), "frozen");
        Vm.Log[] memory ev = _buy(1e18, 1e18);
        assertEq(uint256(_skipped(ev)), uint256(MoochVault.SkipReason.SwapFailed));
    }

    // ------------------------------------------------------------------ idempotency

    function test_duplicateLeaderTransaction_isNotTradedTwice() public {
        bytes32 txh = _tx();
        Vm.Log[] memory first = _mirror(txh, rWeth, rTok, 5e17, 5e17);
        _mirrored(first);
        (uint256 w1, uint256 t1, uint256 i1) = (
            weth.balanceOf(address(vault)), tok.balanceOf(address(vault)), vault.inventory(address(weth), address(tok))
        );
        Vm.Log[] memory second = _mirror(txh, rWeth, rTok, 5e17, 5e17); // double delivery or replay
        assertEq(uint256(_skipped(second)), uint256(MoochVault.SkipReason.Duplicate));
        _unchanged(w1, t1, i1);
        Vm.Log[] memory third = _mirror(txh, rWeth, rTok, 5e17, 5e17);
        assertEq(uint256(_skipped(third)), uint256(MoochVault.SkipReason.Duplicate));
        _unchanged(w1, t1, i1);
    }

    function test_aSkippedTransaction_isAlsoNotReplayed() public {
        vm.prank(owner);
        vault.setEnabled(false);
        bytes32 txh = _tx();
        assertEq(uint256(_skipped(_mirror(txh, rWeth, rTok, 5e17, 5e17))), uint256(MoochVault.SkipReason.Disabled));
        vm.prank(owner);
        vault.setEnabled(true);
        assertEq(
            uint256(_skipped(_mirror(txh, rWeth, rTok, 5e17, 5e17))),
            uint256(MoochVault.SkipReason.Duplicate),
            "stale signal is not executed later"
        );
    }

    // ------------------------------------------------------------------ skipped-trade events

    function test_skip_disabled() public {
        vm.prank(owner);
        vault.setEnabled(false);
        assertEq(uint256(_skipped(_buy(1e18, 1e18))), uint256(MoochVault.SkipReason.Disabled));
    }

    function test_skip_wrongLeader() public {
        vm.recordLogs();
        vm.prank(proxy);
        vault.mirror(watcher, _tx(), stranger, rWeth, rTok, 1e18, 1e18, PROV);
        Vm.Log[] memory ev = _vaultEvents(vm.getRecordedLogs());
        assertEq(uint256(_skipped(ev)), uint256(MoochVault.SkipReason.WrongLeader));
    }

    function test_skip_invalidPayload() public {
        assertEq(uint256(_skipped(_buy(0, 1e18))), uint256(MoochVault.SkipReason.InvalidPayload));
        assertEq(uint256(_skipped(_buy(1e18, 0))), uint256(MoochVault.SkipReason.InvalidPayload));
    }

    function test_skip_notABasePair() public {
        assertEq(
            uint256(_skipped(_mirror(_tx(), rTok, rOther, 1e18, 1e18))), uint256(MoochVault.SkipReason.NotBasePair)
        );
    }

    function test_skip_unsupportedToken() public {
        assertEq(
            uint256(_skipped(_mirror(_tx(), rWeth, rOther, 1e18, 1e18))),
            uint256(MoochVault.SkipReason.UnsupportedToken),
            "buy"
        );
        assertEq(
            uint256(_skipped(_mirror(_tx(), rOther, rWeth, 1e18, 1e18))),
            uint256(MoochVault.SkipReason.UnsupportedToken),
            "sell"
        );
        vm.prank(owner);
        vault.removeToken(rTok);
        assertEq(uint256(_skipped(_buy(1e18, 1e18))), uint256(MoochVault.SkipReason.UnsupportedToken), "removed");
    }

    function test_skip_zeroSize() public {
        // A leader price so low that the minimum output rounds to zero.
        assertEq(uint256(_skipped(_mirror(_tx(), rWeth, rTok, 1e18, 1))), uint256(MoochVault.SkipReason.ZeroSize));
    }

    function _vaultEvents(Vm.Log[] memory all) internal view returns (Vm.Log[] memory mine) {
        uint256 n;
        for (uint256 i = 0; i < all.length; i++) {
            if (_isOutcome(all[i])) n++;
        }
        mine = new Vm.Log[](n);
        n = 0;
        for (uint256 i = 0; i < all.length; i++) {
            if (_isOutcome(all[i])) mine[n++] = all[i];
        }
    }

    // ------------------------------------------------------------------ custody

    function test_withdraw_alwaysPaysTheOwner() public {
        uint256 before = weth.balanceOf(owner);
        vm.prank(owner);
        vault.withdraw(address(weth), 3e18);
        assertEq(weth.balanceOf(owner), before + 3e18);
        assertEq(weth.balanceOf(address(vault)), 7e18);
    }

    function test_withdraw_nativeBalanceToTheOwner() public {
        vm.deal(address(vault), 1 ether);
        uint256 before = owner.balance;
        vm.prank(owner);
        vault.withdraw(address(0), 0.4 ether);
        assertEq(owner.balance, before + 0.4 ether);
        assertEq(address(vault).balance, 0.6 ether);
    }

    function test_newOwnerReceivesFutureWithdrawals() public {
        vm.prank(owner);
        vault.transferOwnership(stranger);
        vm.prank(stranger);
        vault.acceptOwnership();
        vm.prank(stranger);
        vault.withdraw(address(weth), 1e18);
        assertEq(weth.balanceOf(stranger), 1e18);
    }

    function test_callbackGas_isPaidFromTheVaultsNativeBalance_onlyToTheProxy() public {
        vm.deal(address(vault), 1 ether);
        vm.prank(proxy);
        vault.pay(0.1 ether);
        assertEq(proxy.balance, 0.1 ether);
        vm.prank(stranger);
        vm.expectRevert(abi.encodeWithSelector(AbstractPayer.NotAuthorized.selector, stranger, proxy));
        vault.pay(0.1 ether);
    }

    // ------------------------------------------------------------------ properties

    /// @dev For any leader fill: the base asset spent never exceeds the per-trade cap, the mirrored inventory never exceeds
    ///      the token balance, and nothing else the vault holds moves.
    function testFuzz_buyNeverSpendsMoreThanTheCap(uint256 leaderBase, uint256 leaderTokens) public {
        leaderBase = bound(leaderBase, 1, 1e30);
        leaderTokens = bound(leaderTokens, 1, 1e30);
        uint256 wethBefore = weth.balanceOf(address(vault));
        _mirror(_tx(), rWeth, rTok, leaderBase, leaderTokens);
        assertLe(wethBefore - weth.balanceOf(address(vault)), CAP, "spend <= cap");
        assertLe(vault.inventory(address(weth), address(tok)), tok.balanceOf(address(vault)), "inventory <= balance");
        assertEq(weth.balanceOf(owner), 0, "nothing leaves toward anyone");
    }

    function testFuzz_sellNeverExceedsInventory(uint256 leaderTokens, uint256 leaderBase) public {
        leaderTokens = bound(leaderTokens, 1, 1e30);
        leaderBase = bound(leaderBase, 1, 1e30);
        _buy(1e18, 1e18);
        uint256 inv = vault.inventory(address(weth), address(tok));
        tok.mint(address(vault), 50e18); // tokens the vault holds but did not acquire by mirroring
        uint256 tokBefore = tok.balanceOf(address(vault));
        _mirror(_tx(), rTok, rWeth, leaderTokens, leaderBase);
        assertLe(tokBefore - tok.balanceOf(address(vault)), inv, "never sells more than the mirrored inventory");
        assertLe(vault.inventory(address(weth), address(tok)), inv);
        assertGe(tok.balanceOf(address(vault)), 50e18, "the 50 unmirrored tokens are untouched");
    }

    // ------------------------------------------------------------------ base set

    address internal rUsdc = makeAddr("rUsdc");

    function _addUsdcBase() internal {
        // a second base asset (6 decimals) with its own pool against the mirrored token
        _fund(six, lp, address(router), 1e30);
        _seed(pm, router, _key(address(six), address(tok), 3000, 60), lp, 1e24, 0);
        vm.startPrank(owner);
        vault.configureBase(rUsdc, address(six), 6, _limits(1e12, 100));
        vault.configureToken(rTok, address(tok), 18, rUsdc, 3000, 60);
        vm.stopPrank();
        six.mint(address(vault), 1e15);
    }

    function _decode(Vm.Log[] memory ev)
        internal
        pure
        returns (bool isBuy, address base, uint256 amountIn, uint256 amountOut, bool clipped, uint8 prov)
    {
        require(ev.length == 1 && ev[0].topics[0] == MIRRORED_SIG, "expected one Mirrored");
        (isBuy, base, amountIn, amountOut, clipped, prov) =
            abi.decode(ev[0].data, (bool, address, uint256, uint256, bool, uint8));
    }

    function test_baseSet_populatedWithWeth_mirroredEventNamesTheBase() public {
        Vm.Log[] memory ev = _buy(3e17, 3e17);
        (bool isBuy, address base,,,, uint8 prov) = _decode(ev);
        assertTrue(isBuy);
        assertEq(base, address(weth), "the event names the base asset used");
        assertEq(prov, PROV);
        assertEq(address(uint160(uint256(ev[0].topics[2]))), address(tok), "and indexes the token");
    }

    function test_baseSet_mirrorableOnlyWhenExactlyOneSideIsAConfiguredBase() public {
        // neither side
        assertEq(
            uint256(_skipped(_mirror(_tx(), rTok, rOther, 1e18, 1e18))), uint256(MoochVault.SkipReason.NotBasePair)
        );
        // an origin asset that is not a configured base
        assertEq(
            uint256(_skipped(_mirror(_tx(), rOther, rTok, 1e18, 1e18))), uint256(MoochVault.SkipReason.NotBasePair)
        );
        // both sides
        _addUsdcBase();
        assertEq(
            uint256(_skipped(_mirror(_tx(), rWeth, rUsdc, 1e18, 1e18))), uint256(MoochVault.SkipReason.NotBasePair)
        );
        assertEq(
            uint256(_skipped(_mirror(_tx(), rUsdc, rWeth, 1e18, 1e18))), uint256(MoochVault.SkipReason.NotBasePair)
        );
    }

    function test_baseSet_tokenNeedsAPoolAgainstThatBase() public {
        _addUsdcBase();
        vm.prank(owner);
        vault.removePool(rTok, rUsdc);
        assertEq(
            uint256(_skipped(_mirror(_tx(), rUsdc, rTok, 1e11, 1e11))), uint256(MoochVault.SkipReason.UnsupportedToken)
        );
        // the WETH pool is untouched
        _mirrored(_buy(3e17, 3e17));
    }

    function test_baseSet_inventoryIsKeptPerBase() public {
        _addUsdcBase();
        _mirrored(_buy(3e17, 3e17)); // against WETH
        uint256 invWeth = vault.inventory(address(weth), address(tok));
        assertGt(invWeth, 0);
        assertEq(vault.inventory(address(six), address(tok)), 0);

        (,, uint256 inUsdc, uint256 outUsdc,,) = _decode(_mirror(_tx(), rUsdc, rTok, 5e11, 5e11)); // against USDC
        assertEq(inUsdc, 5e11);
        assertEq(vault.inventory(address(six), address(tok)), outUsdc, "USDC ledger holds what the USDC buy acquired");
        assertEq(vault.inventory(address(weth), address(tok)), invWeth, "the WETH ledger is untouched");

        // A leader exit into a base the vault has no inventory against is reported, not guessed.
        _mirror(_tx(), rTok, rUsdc, 1e11, 1e11); // fine: USDC inventory exists
        assertLt(vault.inventory(address(six), address(tok)), outUsdc);
        vm.prank(owner);
        vault.removePool(rTok, rWeth);
        assertEq(vault.inventory(address(weth), address(tok)), invWeth, "removing a pool keeps its inventory");
    }

    function test_baseSet_sellAgainstABaseWithNoInventoryIsSkipped() public {
        _addUsdcBase();
        _mirrored(_buy(3e17, 3e17)); // inventory only against WETH
        uint256 inv = vault.inventory(address(weth), address(tok));
        Vm.Log[] memory ev = _mirror(_tx(), rTok, rUsdc, 1e17, 1e17); // the leader exits into USDC
        assertEq(uint256(_skipped(ev)), uint256(MoochVault.SkipReason.InsufficientInventory));
        assertEq(vault.inventory(address(weth), address(tok)), inv);
    }

    function test_baseSet_withdrawalClampsEveryLedger() public {
        _addUsdcBase();
        _mirrored(_buy(3e17, 3e17));
        _mirror(_tx(), rUsdc, rTok, 5e11, 5e11);
        uint256 a = vault.inventory(address(weth), address(tok));
        uint256 b = vault.inventory(address(six), address(tok));
        uint256 balance = tok.balanceOf(address(vault));
        assertEq(a + b, balance);
        uint256 keep = a + b / 2;
        vm.prank(owner);
        vault.withdraw(address(tok), balance - keep);
        assertEq(tok.balanceOf(address(vault)), keep);
        assertLe(
            vault.inventory(address(weth), address(tok)) + vault.inventory(address(six), address(tok)),
            keep,
            "ledgers never exceed the balance"
        );
    }

    function test_configureBase_validates() public {
        vm.prank(stranger);
        vm.expectRevert(MoochVault.NotOwner.selector);
        vault.configureBase(rUsdc, address(six), 6, _limits(1, 1));

        vm.startPrank(owner);
        vm.expectRevert(MoochVault.ZeroAddress.selector);
        vault.configureBase(address(0), address(six), 6, _limits(1, 1));
        vm.expectRevert(MoochVault.ZeroAddress.selector);
        vault.configureBase(rUsdc, address(0), 6, _limits(1, 1));
        vm.expectRevert(abi.encodeWithSelector(MoochVault.DecimalsMismatch.selector, 6, 18));
        vault.configureBase(rUsdc, address(six), 18, _limits(1, 1));
        vm.expectRevert(MoochVault.InvalidBase.selector);
        vault.configureBase(rOther, address(weth), 18, _limits(1, 1)); // the local base is already mapped from another remote
        vm.expectRevert(MoochVault.InvalidBase.selector);
        vault.configureBase(rOther, address(tok), 18, _limits(1, 1)); // a mirrored token's local address
        vm.expectRevert(MoochVault.InvalidBase.selector);
        vault.configureBase(rTok, address(six), 6, _limits(1, 1)); // an allowlisted token's remote address
        vm.expectRevert(MoochVault.InvalidBase.selector);
        vault.configureBase(rWeth, address(six), 6, _limits(1, 1)); // an existing remote cannot change its local
        vm.expectRevert(MoochVault.InvalidLimits.selector);
        vault.configureBase(rUsdc, address(six), 6, _limits(0, 1));
        vm.stopPrank();
    }

    function test_removeBase_stopsMirroringKeepsInventoryAndCanBeRestored() public {
        _mirrored(_buy(3e17, 3e17));
        uint256 inv = vault.inventory(address(weth), address(tok));
        vm.prank(owner);
        vault.removeBase(rWeth);
        assertEq(uint256(_skipped(_buy(1e17, 1e17))), uint256(MoochVault.SkipReason.NotBasePair));
        assertEq(uint256(_skipped(_sell(1e17, 1e17))), uint256(MoochVault.SkipReason.NotBasePair));
        assertEq(vault.inventory(address(weth), address(tok)), inv, "inventory is kept");
        vm.prank(owner);
        vault.withdraw(address(tok), inv); // and is still the owner's to take
        vm.prank(owner);
        vault.configureBase(rWeth, address(weth), 18, _limits(CAP, 100)); // re-adding restores the same mapping
        _mirrored(_buy(1e17, 1e17));
    }

    function test_configureToken_unknownBaseAndRemoval() public {
        vm.startPrank(owner);
        vm.expectRevert(MoochVault.UnknownBase.selector);
        vault.configureToken(rTok, address(tok), 18, rOther, 3000, 60);
        vault.removeToken(rTok);
        vm.stopPrank();
        assertEq(uint256(_skipped(_buy(1e17, 1e17))), uint256(MoochVault.SkipReason.UnsupportedToken));
        // the local token can be mapped again after removal
        vm.prank(owner);
        vault.configureToken(rTok, address(tok), 18, rWeth, 3000, 60);
        _mirrored(_buy(1e17, 1e17));
    }

    // ------------------------------------------------------------------ limits struct

    function test_limits_structIsStoredInFull_perTokenFieldsAreStoredAndEnforced() public {
        MoochVault.Limits memory l = MoochVault.Limits({
            maxSlippageBps: 50,
            perTokenMaxSlippageBps: 50,
            rollingWindow: 3600,
            failureStreakThreshold: 4,
            exitSlippageBps: 400,
            exitLeaderFloorBps: 0,
            perTradeCap: 2e18,
            perTokenCap: 5e17, // enforced as of build 16
            maxOpenExposure: 9e18,
            rollingWindowBuyCap: 8e18,
            minBuySize: 1e15,
            maxDrawdown: 3e18
        });
        vm.prank(owner);
        vault.setLimits(rWeth, l);
        (
            uint16 slip,
            uint16 tokenSlip,
            uint32 window,
            uint16 threshold,
            uint16 exitSlip,
            uint16 exitLeaderFloor,
            uint256 cap,
            uint256 tokenCap,
            uint256 exposure,
            uint256 windowCap,
            uint256 minBuy,
            uint256 dd
        ) = vault.limits(rWeth);
        assertEq(slip, 50);
        assertEq(tokenSlip, 50);
        assertEq(window, 3600);
        assertEq(threshold, 4);
        assertEq(exitSlip, 400);
        assertEq(exitLeaderFloor, 0, "the exit leader floor is off by default");
        assertEq(cap, 2e18);
        assertEq(tokenCap, 5e17);
        assertEq(exposure, 9e18);
        assertEq(windowCap, 8e18);
        assertEq(minBuy, 1e15);
        assertEq(dd, 3e18);

        // The per-token cap (5e17) is tighter than the per-trade cap (2e18) and the leader's 5e18, so it binds.
        (,, uint256 spent,,,) = _decode(_buy(5e18, 5e18));
        assertEq(spent, tokenCap, "the tighter per-token cap applies");
    }

    function test_limits_validation() public {
        vm.startPrank(owner);
        vm.expectRevert(MoochVault.UnknownBase.selector);
        vault.setLimits(rOther, _limits(1, 1));
        vm.expectRevert(MoochVault.InvalidLimits.selector);
        vault.setLimits(rWeth, MoochVault.Limits(100, 0, 0, 0, 500, 0, 0, 0, 0, 0, 0, 0));
        vm.expectRevert(MoochVault.InvalidLimits.selector);
        vault.setLimits(rWeth, MoochVault.Limits(1001, 0, 0, 0, 1001, 0, 1e18, 0, 0, 0, 0, 0));
        vm.expectRevert(MoochVault.InvalidLimits.selector);
        vault.setLimits(rWeth, MoochVault.Limits(100, 1001, 0, 0, 500, 0, 1e18, 0, 0, 0, 0, 0));
        vault.setLimits(rWeth, MoochVault.Limits(1000, 1000, 0, 0, 1000, 0, 1e18, 0, 0, 0, 0, 0)); // the bounds themselves are allowed
        vm.stopPrank();
    }

    function test_skipReason_valuesAreStableAndReservedOnesAreAppended() public pure {
        assertEq(uint8(MoochVault.SkipReason.Duplicate), 0);
        assertEq(uint8(MoochVault.SkipReason.Disabled), 1);
        assertEq(uint8(MoochVault.SkipReason.WrongLeader), 2);
        assertEq(uint8(MoochVault.SkipReason.InvalidPayload), 3);
        assertEq(uint8(MoochVault.SkipReason.NotBasePair), 4);
        assertEq(uint8(MoochVault.SkipReason.UnsupportedToken), 5);
        assertEq(uint8(MoochVault.SkipReason.InsufficientFunds), 6);
        assertEq(uint8(MoochVault.SkipReason.InsufficientInventory), 7);
        assertEq(uint8(MoochVault.SkipReason.ZeroSize), 8);
        assertEq(uint8(MoochVault.SkipReason.GuardTripped), 9);
        assertEq(uint8(MoochVault.SkipReason.SwapFailed), 10);
        assertEq(uint8(MoochVault.SkipReason.ExposureExceeded), 11);
        assertEq(uint8(MoochVault.SkipReason.TokenCapExceeded), 12);
        assertEq(uint8(MoochVault.SkipReason.WindowCapExceeded), 13);
        assertEq(uint8(MoochVault.SkipReason.BreakerTripped), 14);
        assertEq(uint8(MoochVault.SkipReason.MarketUnfillable), 18);
        assertEq(uint8(MoochVault.SkipReason.RatioOutOfBand), 19);
    }

    // ------------------------------------------------------------------ provenance

    function test_provenance_isRecordedWithoutChangingBehavior() public {
        // the same fill with two provenance values trades identically; only the recorded value differs
        uint256 w0 = weth.balanceOf(address(vault));
        (bool b1,, uint256 in1, uint256 out1, bool c1, uint8 p1) =
            _decode(_mirrorWithProvenance(_tx(), rWeth, rTok, 3e17, 3e17, PROV));
        uint256 w1 = weth.balanceOf(address(vault));
        (bool b2,, uint256 in2, uint256 out2, bool c2, uint8 p2) =
            _decode(_mirrorWithProvenance(_tx(), rWeth, rTok, 3e17, 3e17, 7));
        assertEq(p1, PROV);
        assertEq(p2, 7, "an unknown provenance value is recorded as is");
        assertEq(b1, b2);
        assertEq(in1, in2);
        assertEq(c1, c2);
        assertApproxEqRel(out1, out2, 1e15, "same trade, same price (within pool movement)");
        assertEq(w0 - w1, w1 - weth.balanceOf(address(vault)), "same spend");
    }

    function test_provenance_unknownValuesNeverRevert_andSkipsRecordItToo() public {
        _mirrorWithProvenance(_tx(), rWeth, rTok, 1e17, 1e17, 255); // the largest uint8
        vm.prank(owner);
        vault.setEnabled(false);
        Vm.Log[] memory ev = _mirrorWithProvenance(_tx(), rWeth, rTok, 1e17, 1e17, 9);
        assertEq(ev.length, 1);
        assertEq(ev[0].topics[0], SKIPPED_SIG);
        (,, uint8 prov) = abi.decode(ev[0].data, (address, address, uint8));
        assertEq(prov, 9, "a skip records the provenance too");
    }

    // ================================================================== leader position, proportional exits, accounting

    bytes32 internal constant POSITION_SIG = keccak256("LeaderPositionUpdated(bytes32,address,uint256,uint256)");
    bytes32 internal constant REALIZED_SIG = keccak256("Realized(bytes32,address,address,uint256,int256)");
    address internal trader = makeAddr("trader");

    function _pos() internal view returns (uint256) {
        return vault.leaderPosition(rTok);
    }

    function _inv() internal view returns (uint256) {
        return vault.inventory(address(weth), address(tok));
    }

    function _cb() internal view returns (uint256) {
        return vault.costBasis(address(weth), address(tok));
    }

    function _total() internal view returns (uint256) {
        return vault.totalCostBasis(address(weth));
    }

    function _pnl() internal view returns (int256) {
        return vault.realizedPnl(address(weth));
    }

    /// @dev Move the vault's pool price by trading `amount` of `tokenIn` through it from a third party.
    function _movePool(address tokenIn, uint256 amount) internal {
        address other = tokenIn == address(weth) ? address(tok) : address(weth);
        MockERC20(tokenIn).mint(trader, amount);
        vm.startPrank(trader);
        MockERC20(tokenIn).approve(address(router), type(uint256).max);
        TestRouter.Hop[] memory h = new TestRouter.Hop[](1);
        h[0] = TestRouter.Hop(kPool, tokenIn < other, amount);
        router.swapPath(h);
        vm.stopPrank();
    }

    /// @dev Every event the vault emits for one mirror call (outcome and bookkeeping).
    function _mirrorAll(bytes32 txh, address sold, address bought, uint256 amtSold, uint256 amtBought)
        internal
        returns (Vm.Log[] memory mine)
    {
        vm.recordLogs();
        vm.prank(proxy);
        vault.mirror(watcher, txh, leader, sold, bought, amtSold, amtBought, PROV);
        Vm.Log[] memory all = vm.getRecordedLogs();
        uint256 n;
        for (uint256 i = 0; i < all.length; i++) {
            if (all[i].emitter == address(vault)) n++;
        }
        mine = new Vm.Log[](n);
        n = 0;
        for (uint256 i = 0; i < all.length; i++) {
            if (all[i].emitter == address(vault)) mine[n++] = all[i];
        }
    }

    function _realized(Vm.Log[] memory ev) internal pure returns (uint256 released, int256 pnl, uint256 count) {
        for (uint256 i = 0; i < ev.length; i++) {
            if (ev[i].topics[0] != REALIZED_SIG) continue;
            (, released, pnl) = abi.decode(ev[i].data, (address, uint256, int256));
            count++;
        }
    }

    function _positionEvent(Vm.Log[] memory ev) internal pure returns (uint256 before_, uint256 after_, uint256 count) {
        for (uint256 i = 0; i < ev.length; i++) {
            if (ev[i].topics[0] != POSITION_SIG) continue;
            (before_, after_) = abi.decode(ev[i].data, (uint256, uint256));
            count++;
        }
    }

    // ------------------------------------------------------------------ leader position

    function test_leaderPosition_buyAddsAmountBoughtSellSubtractsAmountSoldFlooredAtZero() public {
        assertEq(_pos(), 0);
        _buy(4e17, 4e17);
        assertEq(_pos(), 4e17);
        _buy(2e17, 3e17);
        assertEq(_pos(), 7e17, "adds the amount the leader received");
        _sell(1e17, 1e17);
        assertEq(_pos(), 6e17, "subtracts the amount the leader sold");
        _sell(50e18, 50e18);
        assertEq(_pos(), 0, "floored at zero when the leader sells more than it was seen to hold");
    }

    function test_leaderPosition_isKeyedByOriginTokenAndEmitsItsChange() public {
        Vm.Log[] memory ev = _mirrorAll(_tx(), rWeth, rTok, 3e17, 5e17);
        (uint256 before_, uint256 after_, uint256 count) = _positionEvent(ev);
        assertEq(count, 1);
        assertEq(before_, 0);
        assertEq(after_, 5e17);
        assertEq(vault.leaderPosition(rTok), 5e17);
        assertEq(vault.leaderPosition(address(tok)), 0, "keyed by the origin-chain token, not the local one");
    }

    function test_leaderPosition_advancesEvenWhenTheFollowerDoesNotTrade() public {
        // Disabled
        vm.prank(owner);
        vault.setEnabled(false);
        assertEq(uint256(_skipped(_buy(3e17, 3e17))), uint256(MoochVault.SkipReason.Disabled));
        assertEq(_pos(), 3e17, "disabled");
        vm.prank(owner);
        vault.setEnabled(true);

        // GuardTripped
        assertEq(
            uint256(_skipped(_mirror(_tx(), rWeth, rTok, 1e18, 2e18))), uint256(MoochVault.SkipReason.GuardTripped)
        );
        assertEq(_pos(), 3e17 + 2e18, "guard tripped");

        // ZeroSize (a leader price so low the minimum output rounds to zero)
        assertEq(uint256(_skipped(_mirror(_tx(), rWeth, rTok, 1e18, 1))), uint256(MoochVault.SkipReason.ZeroSize));
        assertEq(_pos(), 3e17 + 2e18 + 1, "zero size");

        // SwapFailed
        vm.mockCallRevert(address(weth), abi.encodeWithSelector(weth.transfer.selector), "frozen");
        assertEq(uint256(_skipped(_buy(1e17, 1e17))), uint256(MoochVault.SkipReason.SwapFailed));
        vm.clearMockedCalls();
        assertEq(_pos(), 3e17 + 2e18 + 1 + 1e17, "swap failed");

        // InsufficientFunds
        uint256 allWeth = weth.balanceOf(address(vault));
        vm.prank(owner);
        vault.withdraw(address(weth), allWeth);
        assertEq(uint256(_skipped(_buy(5e17, 5e17))), uint256(MoochVault.SkipReason.InsufficientFunds));
        assertEq(_pos(), 3e17 + 2e18 + 1 + 1e17 + 5e17, "no funds");

        // the one exception: with no configured pool the fill cannot be classified, so nothing is tracked
        assertEq(
            uint256(_skipped(_mirror(_tx(), rWeth, rOther, 1e18, 7e17))),
            uint256(MoochVault.SkipReason.UnsupportedToken)
        );
        assertEq(vault.leaderPosition(rOther), 0, "no configured pool: not tracked");

        // no inventory was ever created and nothing was accounted
        assertEq(_inv(), 0);
        assertEq(_cb(), 0);
        assertEq(_total(), 0);
    }

    function test_leaderPosition_isNotAdvancedForFillsThatCannotBeAttributed() public {
        // a different leader
        vm.recordLogs();
        vm.prank(proxy);
        vault.mirror(watcher, _tx(), stranger, rWeth, rTok, 1e18, 1e18, PROV);
        vm.getRecordedLogs();
        assertEq(_pos(), 0, "wrong leader");
        // zero amounts
        _buy(0, 1e18);
        _buy(1e18, 0);
        assertEq(_pos(), 0, "invalid payload");
        // neither or both sides a base
        _mirror(_tx(), rTok, rOther, 1e18, 1e18);
        assertEq(_pos(), 0, "no base");
        assertEq(vault.leaderPosition(rOther), 0);
        _addUsdcBase();
        _mirror(_tx(), rWeth, rUsdc, 1e18, 1e18);
        assertEq(vault.leaderPosition(rWeth), 0, "two bases");
        assertEq(vault.leaderPosition(rUsdc), 0, "two bases");
    }

    function test_leaderPosition_isTrackedPerTokenAcrossBases() public {
        _addUsdcBase();
        _buy(3e17, 3e17); // against WETH
        assertEq(_pos(), 3e17);
        // the leader exits half into USDC: the follower holds nothing against USDC, but the leader's position still falls
        assertEq(
            uint256(_skipped(_mirror(_tx(), rTok, rUsdc, 1e17, 1e17))),
            uint256(MoochVault.SkipReason.InsufficientInventory)
        );
        assertEq(_pos(), 2e17, "the leader's position is a fact about the leader, whichever base it exited into");
        assertGt(_inv(), 0, "the WETH inventory is untouched");
    }

    // ------------------------------------------------------------------ proportional exits

    function test_proportionalExit_followerSmallerThanLeader_leaderSellsHalf_followerSellsHalfOfItsOwn() public {
        // The leader buys 10 tokens' worth; the follower's cap holds it to 1 base.
        (, uint256 spent, uint256 got, bool clippedBuy) = _mirrored(_buy(10e18, 10e18));
        assertEq(spent, 1e18);
        assertTrue(clippedBuy);
        assertEq(_pos(), 10e18);

        // The leader sells half of its position. The leader's amount (5e18) is far more than the follower holds.
        (, uint256 sold,, bool clipped) = _mirrored(_sell(5e18, 5e18));
        assertEq(sold, got * 5e17 / 1e18, "half of the follower's OWN inventory");
        assertLt(sold, got, "not a full exit, which absolute sizing would have produced");
        assertFalse(clipped);
        assertEq(_inv(), got - sold);
        assertEq(_pos(), 5e18);
    }

    function test_proportionalExit_leaderFullExit_clampsToAFullFollowerExit_everyLedgerReachesZero() public {
        (,, uint256 got,) = _mirrored(_buy(10e18, 10e18));
        _mirrored(_sell(5e18, 5e18)); // half
        (, uint256 sold,, bool clipped) = _mirrored(_sell(5e18, 5e18)); // the rest
        assertFalse(clipped, "an exact full exit is f = 1, not a clamp");
        assertEq(_pos(), 0, "leader position");
        assertEq(_inv(), 0, "follower inventory");
        assertEq(tok.balanceOf(address(vault)), 0);
        assertEq(_cb(), 0, "this token's cost basis");
        assertEq(_total(), 0, "total cost basis");
        assertEq(got, got * 5e17 / 1e18 + sold, "the two exits sum to everything");
    }

    function test_proportionalExit_leaderSellsMoreThanTheTrackedPosition_clampsWithoutUnderflow() public {
        (,, uint256 got,) = _mirrored(_buy(2e18, 2e18)); // tracked position 2e18
        // The leader sells 5e18: part of it from a holding this vault never saw opened.
        (, uint256 sold,, bool clipped) = _mirrored(_sell(5e18, 5e18));
        assertEq(sold, got, "a full exit of what the follower holds");
        assertTrue(clipped, "the fraction was clamped to 1");
        assertEq(_pos(), 0, "the leader position floors at zero");
        assertEq(_inv(), 0);
        assertEq(_cb(), 0);
        assertEq(_total(), 0);
    }

    function test_proportionalExit_zeroLeaderPositionFallback_exitsTheWholeRemainingInventory() public {
        tok.mint(address(vault), 50e18); // held but never mirrored in: it must stay untouched
        (,, uint256 got,) = _mirrored(_buy(1e18, 1e18)); // position 1e18, inventory `got`
        // The leader's entire tracked position is sold at a fill price the pool cannot honour, so the follower's exit trips
        // the guard. The leader position is now zero while the follower still holds its inventory.
        assertEq(uint256(_skipped(_guardSell(1e18, 1e18))), uint256(MoochVault.SkipReason.GuardTripped));
        assertEq(_pos(), 0);
        assertEq(_inv(), got, "the follower is still holding");

        // A later leader sale of any size, with no tracked position to scale by, exits the entire remaining inventory.
        (, uint256 sold,, bool clipped) = _mirrored(_sell(1e12, 1e12));
        assertEq(sold, got, "the whole remaining inventory, not 1e12");
        assertTrue(clipped, "the zero-position branch is reported as clipped");
        assertEq(_inv(), 0);
        assertEq(_cb(), 0);
        assertEq(tok.balanceOf(address(vault)), 50e18, "tokens that were never mirrored in are untouched");
    }

    function test_proportionalExit_zeroPositionAndNoInventory_isSkipped() public {
        assertEq(uint256(_skipped(_sell(1e18, 1e18))), uint256(MoochVault.SkipReason.InsufficientInventory));
        assertEq(_pos(), 0);
        assertEq(_pnl(), 0);
    }

    // ------------------------------------------------------------------ dust and rounding

    function test_dust_aFractionThatRoundsToNothingIsSkippedAndTheLedgersDoNotMove() public {
        vm.prank(owner);
        vault.setLimits(rWeth, _limits(1e6, 100));
        _mirrored(_buy(1e6, 1e6)); // inventory about 997k, position 1e6
        uint256 inv = _inv();
        uint256 cb = _cb();
        assertGt(inv, 0);
        // The leader sells 1 of 1,000,000 units: f = 1e-6, and 997k * 1e-6 floors to 0
        assertEq(uint256(_skipped(_sell(1, 1))), uint256(MoochVault.SkipReason.ZeroSize));
        assertEq(_pos(), 1e6 - 1, "the leader's position still falls");
        assertEq(_inv(), inv, "inventory unchanged");
        assertEq(_cb(), cb, "cost basis unchanged");
        assertEq(_pnl(), 0, "no PnL");
        // the final exit still clears everything, so rounding does not strand a remainder
        (, uint256 sold,,) = _mirrored(_sell(1e6 - 1, 1e6 - 1));
        assertEq(sold, inv);
        assertEq(_inv(), 0);
        assertEq(_cb(), 0);
    }

    function test_dust_aSingleWeiOfInventoryBelowTheMinimumOutResolutionCannotBeSold_andNothingUnderflows() public {
        _mirrored(_buy(1e18, 1e18));
        uint256 bal = tok.balanceOf(address(vault));
        vm.prank(owner);
        vault.withdraw(address(tok), bal - 1); // leave 1 wei
        assertEq(_inv(), 1);
        assertLe(_cb(), 2, "cost basis shrank in proportion");
        assertEq(_total(), _cb());
        // a full leader exit: f = 1, amountIn = 1, but a 1 wei sale has a minimum output that rounds to zero
        assertEq(uint256(_skipped(_sell(1e18, 1e18))), uint256(MoochVault.SkipReason.ZeroSize));
        assertEq(_inv(), 1, "the dust remains; it is the owner's to withdraw");
        assertEq(_pos(), 0);
        assertEq(_total(), _cb());
    }

    // ------------------------------------------------------------------ cost basis and realized PnL

    function test_accounting_buyAddsTheBaseActuallySpentToTokenAndTotal() public {
        (, uint256 s1,,) = _mirrored(_buy(1e18, 1e18));
        (, uint256 s2,,) = _mirrored(_buy(5e17, 5e17));
        assertEq(_cb(), s1 + s2);
        assertEq(_total(), s1 + s2);
        assertEq(_pnl(), 0);
    }

    function test_accounting_buyBuyPartialSellFullSell_profitableExit() public {
        _mirrored(_buy(1e18, 1e18));
        _mirrored(_buy(1e18, 1e18));
        assertEq(_pos(), 2e18);
        uint256 cb0 = _cb();
        uint256 inv0 = _inv();
        assertEq(cb0, 2e18);
        assertEq(_total(), 2e18);

        _movePool(address(weth), 8e22); // the token becomes more expensive in WETH

        // partial exit: the leader sells half of its position (claimed fill price 1.0, the pool now pays more)
        Vm.Log[] memory ev = _mirrorAll(_tx(), rTok, rWeth, 1e18, 1e18);
        (, uint256 sold, uint256 out,) = _mirrored(_only(ev));
        (uint256 released, int256 pnl1, uint256 n) = _realized(ev);
        assertEq(n, 1);
        assertEq(sold, inv0 * 5e17 / 1e18, "half of the follower's inventory");
        assertEq(released, cb0 * sold / inv0, "average cost: cost basis x executed input / inventory before");
        assertEq(pnl1, int256(out) - int256(released));
        assertGt(pnl1, 0, "sold into a higher price: a profit");
        assertEq(_cb(), cb0 - released);
        assertEq(_total(), cb0 - released);
        assertEq(_inv(), inv0 - sold);
        assertEq(_pnl(), pnl1);
        assertEq(_pos(), 1e18);

        // full exit: the rest
        ev = _mirrorAll(_tx(), rTok, rWeth, 1e18, 1e18);
        (, uint256 sold2, uint256 out2,) = _mirrored(_only(ev));
        (uint256 released2, int256 pnl2,) = _realized(ev);
        assertEq(sold2, inv0 - sold, "everything that was left");
        assertEq(released2, cb0 - released, "the last release takes all remaining cost basis");
        assertEq(pnl2, int256(out2) - int256(released2));
        assertEq(_pnl(), pnl1 + pnl2);
        assertGt(_pnl(), 0, "profitable overall");
        assertEq(_cb(), 0);
        assertEq(_total(), 0);
        assertEq(_inv(), 0);
        assertEq(_pos(), 0);
    }

    function test_accounting_buyBuyPartialSellFullSell_losingExit() public {
        _mirrored(_buy(1e18, 1e18));
        _mirrored(_buy(1e18, 1e18));
        uint256 cb0 = _cb();
        uint256 inv0 = _inv();

        _movePool(address(tok), 8e22); // the token becomes cheaper in WETH

        // the leader's fill is claimed at 0.8 so the guard (relative to the leader's price) lets the follower exit
        Vm.Log[] memory ev = _mirrorAll(_tx(), rTok, rWeth, 1e18, 8e17);
        (, uint256 sold, uint256 out,) = _mirrored(_only(ev));
        (uint256 released, int256 pnl1,) = _realized(ev);
        assertEq(sold, inv0 / 2);
        assertEq(released, cb0 * sold / inv0);
        assertLt(out, released, "sold below cost");
        assertLt(pnl1, 0, "a loss");
        assertEq(_pnl(), pnl1);

        ev = _mirrorAll(_tx(), rTok, rWeth, 1e18, 8e17);
        (, uint256 sold2, uint256 out2,) = _mirrored(_only(ev));
        (uint256 released2, int256 pnl2,) = _realized(ev);
        assertEq(sold2, inv0 - sold);
        assertEq(released + released2, cb0, "all cost basis released across the two exits");
        assertEq(pnl2, int256(out2) - int256(released2));
        assertLt(_pnl(), 0, "a loss overall");
        assertEq(_pnl(), pnl1 + pnl2);
        assertEq(_cb(), 0);
        assertEq(_total(), 0);
        assertEq(_inv(), 0);
    }

    function test_accounting_aSkippedSellChangesNoLedgerExceptTheLeaderPosition() public {
        _mirrored(_buy(1e18, 1e18));
        uint256 cb = _cb();
        uint256 total = _total();
        uint256 inv = _inv();
        assertEq(uint256(_skipped(_guardSell(5e17, 5e17))), uint256(MoochVault.SkipReason.GuardTripped));
        assertEq(_cb(), cb);
        assertEq(_total(), total);
        assertEq(_inv(), inv);
        assertEq(_pnl(), 0);
        assertEq(_pos(), 5e17, "only the leader position moved");
    }

    function test_accounting_ownerWithdrawalReleasesCostBasisInProportionAndLeavesPnlAlone() public {
        _mirrored(_buy(1e18, 1e18));
        uint256 cb0 = _cb();
        uint256 inv0 = _inv();
        uint256 bal = tok.balanceOf(address(vault));
        vm.prank(owner);
        vault.withdraw(address(tok), bal / 2);
        uint256 kept = bal - bal / 2;
        assertEq(_inv(), kept);
        assertEq(_cb(), cb0 * kept / inv0, "cost basis scaled with the inventory");
        assertEq(_total(), _cb());
        assertEq(_pnl(), 0, "taking tokens out is not a gain or a loss");
        // exiting what is left releases exactly what is left
        Vm.Log[] memory ev = _mirrorAll(_tx(), rTok, rWeth, 1e18, 1e18);
        (uint256 released,,) = _realized(ev);
        assertEq(released, cb0 * kept / inv0);
        assertEq(_cb(), 0);
        assertEq(_total(), 0);
    }

    /// @dev The thin pool (liquidity within +-60 ticks) absorbs about 3e15 of base. A spend of 3.5e15 is filled to about 86%,
    ///      above the 75% the wide local floor requires, so the partial fill executes and the accounting is what is tested.
    uint256 internal constant PARTIAL_SPEND = 35e14;

    function test_accounting_partialFillUsesTheInputThatActuallyLeftTheVault() public {
        // A pool with liquidity only within +-60 ticks: a large buy fills only the part the pool can absorb.
        MockERC20 thin = _token("THIN", 18);
        address rThin = makeAddr("rThin");
        _fund(thin, lp, address(router), 1e30);
        PoolKey memory kThin = _key(address(weth), address(thin), 3000, 60);
        pm.initialize(kThin, SQRT_1_1);
        vm.prank(lp);
        router.modify(kThin, -60, 60, int256(1e18));
        vm.prank(owner);
        vault.configureToken(rThin, address(thin), 18, rWeth, 3000, 60);

        uint256 wethBefore = weth.balanceOf(address(vault));
        // a fill price so low that the minimum output is trivial: this isolates the accounting from the guard
        Vm.Log[] memory ev = _mirror(_tx(), rWeth, rThin, PARTIAL_SPEND, 1e12);
        (, uint256 spent, uint256 out,) = _decodeLoose(ev);
        uint256 left = wethBefore - weth.balanceOf(address(vault));
        assertEq(spent, left, "the event and the ledgers use the input that actually left the vault");
        assertLt(spent, PARTIAL_SPEND, "only part of the requested amount could be filled");
        assertGt(spent, 0);
        assertEq(vault.costBasis(address(weth), address(thin)), spent, "cost basis is what was actually spent");
        assertEq(vault.totalCostBasis(address(weth)), spent);
        assertEq(vault.inventory(address(weth), address(thin)), out);
        assertEq(thin.balanceOf(address(vault)), out);
    }

    // ------------------------------------------------------------------ replay

    function test_dedup_aReplayNeverDoubleUpdatesPositionOrCostBasis() public {
        bytes32 buyTx = _tx();
        _mirror(buyTx, rWeth, rTok, 5e17, 5e17);
        uint256 pos = _pos();
        uint256 cb = _cb();
        uint256 total = _total();
        uint256 inv = _inv();
        assertEq(uint256(_skipped(_mirror(buyTx, rWeth, rTok, 5e17, 5e17))), uint256(MoochVault.SkipReason.Duplicate));
        assertEq(_pos(), pos);
        assertEq(_cb(), cb);
        assertEq(_total(), total);
        assertEq(_inv(), inv);

        bytes32 sellTx = _tx();
        _mirrored(_mirror(sellTx, rTok, rWeth, 2e17, 2e17));
        uint256 pos2 = _pos();
        uint256 cb2 = _cb();
        int256 pnl = _pnl();
        uint256 inv2 = _inv();
        Vm.Log[] memory replay = _mirrorAll(sellTx, rTok, rWeth, 2e17, 2e17);
        (,, uint256 posEvents) = _positionEvent(replay);
        (,, uint256 realizedEvents) = _realized(replay);
        assertEq(posEvents, 0, "no position event on a replay");
        assertEq(realizedEvents, 0);
        assertEq(_pos(), pos2);
        assertEq(_cb(), cb2);
        assertEq(_pnl(), pnl);
        assertEq(_inv(), inv2);
    }

    // ------------------------------------------------------------------ stateful invariants

    /// @dev A random sequence of buys, sells and owner withdrawals across two tokens. After every step: inventory never
    ///      exceeds the balance, an empty inventory has no cost basis, total cost basis is exactly the sum of the tokens',
    ///      and the leader position equals an independent shadow of the leader's fills.
    function testFuzz_accountingInvariantsHoldAcrossRandomSequences(uint256 seed) public {
        MockERC20 tok2 = _token("TOK2", 18);
        address rTok2 = makeAddr("rTok2");
        _fund(tok2, lp, address(router), 1e30);
        _seed(pm, router, _key(address(weth), address(tok2), 3000, 60), lp, 1e24, 0);
        vm.prank(owner);
        vault.configureToken(rTok2, address(tok2), 18, rWeth, 3000, 60);
        weth.mint(address(vault), 1000e18);

        uint256 shadow1;
        uint256 shadow2;
        for (uint256 i = 0; i < 16; i++) {
            uint256 h = uint256(keccak256(abi.encode(seed, i)));
            uint256 op = h % 6;
            uint256 amount = bound(h >> 8, 1e12, 5e18);
            uint256 pct = 90 + ((h >> 40) % 21); // the leader's fill price, 0.90 to 1.10
            if (op == 0 || op == 1) {
                address t = op == 0 ? rTok : rTok2;
                uint256 bought = amount * pct / 100;
                _mirror(_tx(), rWeth, t, amount, bought);
                if (op == 0) shadow1 += bought;
                else shadow2 += bought;
            } else if (op == 2 || op == 3) {
                address t = op == 2 ? rTok : rTok2;
                uint256 gotBase = amount * pct / 100;
                _mirror(_tx(), t, rWeth, amount, gotBase);
                if (op == 2) shadow1 = shadow1 > amount ? shadow1 - amount : 0;
                else shadow2 = shadow2 > amount ? shadow2 - amount : 0;
            } else {
                MockERC20 t = op == 4 ? tok : tok2;
                uint256 bal = t.balanceOf(address(vault));
                if (bal > 0) {
                    vm.prank(owner);
                    vault.withdraw(address(t), bal * (1 + (h >> 60) % 99) / 100);
                }
            }
            for (uint256 k = 0; k < 2; k++) {
                address lt = k == 0 ? address(tok) : address(tok2);
                assertLe(
                    vault.inventory(address(weth), lt), MockERC20(lt).balanceOf(address(vault)), "inventory <= balance"
                );
                if (vault.inventory(address(weth), lt) == 0) {
                    assertEq(vault.costBasis(address(weth), lt), 0, "empty inventory, no cost basis");
                }
            }
            assertEq(
                vault.totalCostBasis(address(weth)),
                vault.costBasis(address(weth), address(tok)) + vault.costBasis(address(weth), address(tok2)),
                "total = sum"
            );
            assertEq(vault.leaderPosition(rTok), shadow1, "leader position, token 1");
            assertEq(vault.leaderPosition(rTok2), shadow2, "leader position, token 2");
        }
    }

    // ------------------------------------------------------------------ helpers for the section above

    /// @dev The single outcome event out of a mixed event list.
    function _only(Vm.Log[] memory all) internal view returns (Vm.Log[] memory one) {
        uint256 n;
        for (uint256 i = 0; i < all.length; i++) {
            if (_isOutcome(all[i])) n++;
        }
        one = new Vm.Log[](n);
        n = 0;
        for (uint256 i = 0; i < all.length; i++) {
            if (_isOutcome(all[i])) one[n++] = all[i];
        }
    }

    /// @dev Like `_mirrored` but for any base and token (no assertions about which).
    function _decodeLoose(Vm.Log[] memory ev)
        internal
        pure
        returns (bool isBuy, uint256 amountIn, uint256 amountOut, bool clipped)
    {
        require(ev.length == 1 && ev[0].topics[0] == MIRRORED_SIG, "expected one Mirrored");
        (isBuy,, amountIn, amountOut, clipped,) = abi.decode(ev[0].data, (bool, address, uint256, uint256, bool, uint8));
    }

    // ------------------------------------------------------------------ fraction on very large amounts

    /// @dev The tracked position is 1 and the leader's sale is `type(uint256).max`. Computing the fraction as
    ///      mulDiv(amountSold, 1e18, 1) would not fit in 256 bits and would revert the whole callback; the vault saturates
    ///      to a full exit first, so the largest possible amount cannot make a callback fail.
    function test_fraction_aSaleOfTheLargestPossibleAmountAgainstATinyPositionIsAFullExitNotARevert() public {
        _mirrored(_buy(1e18, 1e18)); // position 1e18, inventory about 0.997e18
        // reduce the tracked position to exactly 1 without touching inventory (a sale the guard rejects)
        assertEq(uint256(_skipped(_guardSell(1e18 - 1, 1e18 - 1))), uint256(MoochVault.SkipReason.GuardTripped));
        assertEq(_pos(), 1);
        uint256 inv = _inv();
        assertGt(inv, 0);
        (, uint256 sold,, bool clipped) = _mirrored(_sell(type(uint256).max, type(uint256).max));
        assertEq(sold, inv, "a full exit");
        assertTrue(clipped, "the leader sold more than its tracked position");
        assertEq(_inv(), 0);
        assertEq(_pos(), 0);
        assertEq(_cb(), 0);
    }

    /// @dev Amounts at the largest size the watcher can forward (it drops any leg above uint128) against a position of the
    ///      same scale: the fraction is exact to the last digit and nothing overflows.
    function test_fraction_isExactAtTheLargestAmountsTheWatcherCanForward() public {
        _mirrored(_buy(1e18, 1e18));
        // a huge leader buy the vault does not follow (guard tripped): skipped, but the position is recorded
        assertEq(
            uint256(_skipped(_mirror(_tx(), rWeth, rTok, 1e18, type(uint128).max))),
            uint256(MoochVault.SkipReason.GuardTripped)
        );
        uint256 pos = _pos();
        assertEq(pos, 1e18 + uint256(type(uint128).max));
        uint256 inv = _inv();
        uint256 sale = type(uint128).max / 2;
        (, uint256 sold,, bool clipped) = _mirrored(_sell(sale, sale));
        uint256 fraction = sale * 1e18 / pos; // fits in 256 bits here, so the plain expression is the reference
        assertEq(sold, inv * fraction / 1e18);
        assertFalse(clipped);
        assertEq(_pos(), pos - sale);
    }

    // ------------------------------------------------------------------ build 5: buy controls

    function _lim() internal view returns (MoochVault.Limits memory l) {
        (
            l.maxSlippageBps,
            l.perTokenMaxSlippageBps,
            l.rollingWindow,
            l.failureStreakThreshold,
            l.exitSlippageBps,
            l.exitLeaderFloorBps,
            l.perTradeCap,
            l.perTokenCap,
            l.maxOpenExposure,
            l.rollingWindowBuyCap,
            l.minBuySize,
            l.maxDrawdown
        ) = vault.limits(rWeth);
    }

    function _setLim(MoochVault.Limits memory l) internal {
        vm.prank(owner);
        vault.setLimits(rWeth, l);
    }

    function _controls() internal view returns (MoochVault.BuyControls memory) {
        return vault.buyControls(rWeth);
    }

    function _resume() internal {
        vm.prank(owner);
        vault.resumeBuys(rWeth);
    }

    /// @dev A HARD swap failure: the base token refuses the transfer that settles the swap, so the swap reverts.
    function _failingBuy() internal returns (Vm.Log[] memory ev) {
        vm.mockCallRevert(address(weth), abi.encodeWithSelector(weth.transfer.selector), "frozen");
        ev = _buy(1e17, 1e17);
        vm.clearMockedCalls();
    }

    /// @dev EXIT side only: the pool as the vault reads it just before the swap looks 4x better than what the swap then gets,
    ///      the effect of a price that moved between the read and the swap. `isBuy` selects the direction of the swap.
    function _inflatePreTradeQuote(bool isBuy) internal {
        bool inputIsToken0 = isBuy ? address(weth) < address(tok) : address(tok) < address(weth);
        _mockReportedSqrtPrice(pm, kPool, 2, inputIsToken0); // sqrt x2 is price x4; for the other direction, /2 gives 1/price x4
    }

    /// @dev A buy guard trip: the leader's fill price is far better than the pool's, so the swap misses the floor.
    function _guardBuy() internal returns (Vm.Log[] memory) {
        return _buy(1e17, 1e30); // the leader's price is far better than the pool's
    }

    function _guardSell(uint256 tokens, uint256 base) internal returns (Vm.Log[] memory ev) {
        _inflatePreTradeQuote(false);
        ev = _sell(tokens, base);
        vm.clearMockedCalls();
    }

    function _roundTripLoss() internal {
        _mirrored(_buy(1e18, 1e18));
        _mirrored(_sell(1e18, 1e18)); // the fee on both legs makes this a small realized loss
    }

    function test_b5_defaultsImposeNoRestriction() public {
        MoochVault.BuyControls memory c = _controls();
        assertEq(c.exposureRoom, type(uint256).max);
        assertEq(c.windowRemaining, type(uint256).max);
        for (uint256 i = 0; i < 6; i++) {
            _failingBuy();
        }
        assertFalse(_controls().breakerTripped, "threshold 0 never trips");
        _mirrored(_buy(1e17, 1e17));
    }

    function test_b5_exposureCap_clipsBlocksAndReopensAfterExit() public {
        MoochVault.Limits memory l = _lim();
        l.maxOpenExposure = 15e17;
        _setLim(l);
        (, uint256 spent,, bool clipped) = _mirrored(_buy(1e18, 1e18));
        assertEq(spent, 1e18);
        assertFalse(clipped);
        (, spent,, clipped) = _mirrored(_buy(1e18, 1e18));
        assertEq(spent, 5e17, "clipped to the remaining room");
        assertTrue(clipped);
        assertEq(_total(), 15e17);
        assertEq(uint256(_skipped(_buy(1e18, 1e18))), uint256(MoochVault.SkipReason.ExposureExceeded));
        assertEq(_controls().exposureRoom, 0);
        uint256 p = _pos();
        _mirrored(_sell(p / 2, p / 2)); // the leader exits half; cost basis falls
        assertLt(_total(), 15e17, "cost basis fell");
        assertGt(_controls().exposureRoom, 0, "room reopens after an exit");
        _mirrored(_buy(1e16, 1e16));
    }

    function test_b5_failureStreak_incrementsResetsTripsAndResumes() public {
        MoochVault.Limits memory l = _lim();
        l.failureStreakThreshold = 3;
        _setLim(l);
        assertEq(uint256(_skipped(_failingBuy())), uint256(MoochVault.SkipReason.SwapFailed));
        _failingBuy();
        assertEq(_controls().failureStreak, 2);
        _mirrored(_buy(1e17, 1e17)); // a success before the threshold resets the streak
        assertEq(_controls().failureStreak, 0);
        _failingBuy();
        _failingBuy();
        assertFalse(_controls().breakerTripped);
        vm.expectEmit(true, false, false, true, address(vault));
        emit MoochVault.BuyBreakerTripped(address(weth), 3, 3);
        _failingBuy();
        assertTrue(_controls().breakerTripped);
        assertEq(uint256(_skipped(_buy(1e17, 1e17))), uint256(MoochVault.SkipReason.BreakerTripped));
        _resume();
        assertFalse(_controls().breakerTripped);
        assertEq(_controls().failureStreak, 0);
        _mirrored(_buy(1e17, 1e17));
    }

    function test_b5_aSkipBeforeExecutionIsNotAnExecutionFailure() public {
        MoochVault.Limits memory l = _lim();
        l.failureStreakThreshold = 1;
        _setLim(l);
        vm.prank(owner);
        vault.removePool(rTok, rWeth); // leaves the allowlist: that is a skip, not a failure
        assertEq(uint256(_skipped(_buy(1e17, 1e17))), uint256(MoochVault.SkipReason.UnsupportedToken));
        assertEq(_controls().failureStreak, 0, "a skip before execution is not an execution failure");
    }

    function test_b5_drawdown_tripsOnCumulativeLossAndResumeRebases() public {
        MoochVault.Limits memory l = _lim();
        l.maxDrawdown = 1e15;
        _setLim(l);
        _roundTripLoss();
        assertLt(_pnl(), -1e15);
        vm.expectEmit(true, false, false, false, address(vault));
        emit MoochVault.DrawdownHaltTripped(address(weth), 0, 0, 0);
        assertEq(uint256(_skipped(_buy(1e17, 1e17))), uint256(MoochVault.SkipReason.DrawdownTripped));
        assertTrue(_controls().drawdownTripped);
        assertEq(uint256(_skipped(_buy(1e17, 1e17))), uint256(MoochVault.SkipReason.DrawdownTripped));
        _resume();
        assertEq(_controls().realizedSinceResume, 0, "baseline rebased");
        _mirrored(_buy(1e17, 1e17)); // does not re-trip at once
        assertFalse(_controls().drawdownTripped);
    }

    function test_b5_drawdown_disabledNeverTrips() public {
        _roundTripLoss();
        _roundTripLoss();
        assertLt(_pnl(), 0);
        _mirrored(_buy(1e17, 1e17));
        assertFalse(_controls().drawdownTripped);
    }

    function test_b5_window_accumulatesClipsBlocksResetsAndCountsOnlySuccess() public {
        MoochVault.Limits memory l = _lim();
        l.rollingWindow = 1000;
        l.rollingWindowBuyCap = 15e17;
        _setLim(l);
        vm.warp(10_000);
        _mirrored(_buy(1e18, 1e18));
        assertEq(_controls().windowSpent, 1e18);
        _failingBuy();
        assertEq(_controls().windowSpent, 1e18, "a failed buy spends no window");
        (, uint256 spent,, bool clipped) = _mirrored(_buy(1e18, 1e18));
        assertEq(spent, 5e17);
        assertTrue(clipped);
        assertEq(uint256(_skipped(_buy(1e17, 1e17))), uint256(MoochVault.SkipReason.WindowCapExceeded));
        assertEq(_controls().windowRemaining, 0);
        vm.warp(10_000 + 999);
        assertEq(uint256(_skipped(_buy(1e17, 1e17))), uint256(MoochVault.SkipReason.WindowCapExceeded));
        vm.warp(10_000 + 1000);
        assertEq(_controls().windowRemaining, 15e17, "view shows the elapsed window as empty");
        _mirrored(_buy(1e18, 1e18));
        assertEq(_controls().windowSpent, 1e18);
    }

    function test_b5_minBuySize_turnsDustIntoSkip() public {
        MoochVault.Limits memory l = _lim();
        l.maxOpenExposure = 1e18 + 1e14;
        l.minBuySize = 1e15;
        _setLim(l);
        _mirrored(_buy(1e18, 1e18));
        assertEq(
            uint256(_skipped(_buy(1e18, 1e18))), uint256(MoochVault.SkipReason.ExposureExceeded), "room 1e14 < min"
        );
        assertEq(_total(), 1e18);
        l.maxOpenExposure = 0;
        _setLim(l);
        assertEq(uint256(_skipped(_buy(5e14, 5e14))), uint256(MoochVault.SkipReason.BelowMinBuy), "leader's own size");
    }

    function test_b5_reasonPriority_tightestWinsTieGoesToEarlier() public {
        MoochVault.Limits memory l = _lim();
        l.maxOpenExposure = 5e17;
        l.rollingWindow = 1000;
        l.rollingWindowBuyCap = 5e17;
        _setLim(l);
        vm.warp(5000);
        _mirrored(_buy(5e17, 5e17));
        // both exposure and window are full (tie): the earlier in the order, exposure, is reported
        assertEq(uint256(_skipped(_buy(1e17, 1e17))), uint256(MoochVault.SkipReason.ExposureExceeded));
        l.maxOpenExposure = 0;
        _setLim(l);
        assertEq(uint256(_skipped(_buy(1e17, 1e17))), uint256(MoochVault.SkipReason.WindowCapExceeded));
    }

    function test_b5_clippedToZeroIsNotAnExecutionFailure() public {
        MoochVault.Limits memory l = _lim();
        l.maxOpenExposure = 1e17;
        l.failureStreakThreshold = 1;
        _setLim(l);
        _mirrored(_buy(1e17, 1e17));
        for (uint256 i = 0; i < 3; i++) {
            assertEq(uint256(_skipped(_buy(1e17, 1e17))), uint256(MoochVault.SkipReason.ExposureExceeded));
        }
        assertEq(_controls().failureStreak, 0);
        assertFalse(_controls().breakerTripped);
    }

    /// @dev The two latches cannot both be set through the public flow: the drawdown latch is set only by a buy that passes
    ///      the breaker check, and the breaker is set only by a buy that passes the drawdown checks. So the invariant is
    ///      checked with each latch in turn, together with a full exposure ceiling and a full window.
    function _gatedState(bool viaBreaker) internal {
        MoochVault.Limits memory l = _lim();
        l.maxOpenExposure = 2e18; // room for the failing buy; lowered below once the latch is set
        l.rollingWindow = 1000;
        l.rollingWindowBuyCap = 2e18;
        l.failureStreakThreshold = viaBreaker ? 1 : 0;
        l.maxDrawdown = viaBreaker ? 0 : 1;
        _setLim(l);
        vm.warp(5000);
        _mirrored(_buy(1e18, 1e18));
        if (viaBreaker) {
            _failingBuy();
            assertTrue(_controls().breakerTripped);
        } else {
            _mirrored(_sell(1e18 / 4, 1e18 / 4)); // a realized loss (fees)
            assertEq(uint256(_skipped(_buy(1e17, 1e17))), uint256(MoochVault.SkipReason.DrawdownTripped));
            assertTrue(_controls().drawdownTripped);
        }
        // exposure ceiling and window both at or below what is already used
        l.maxOpenExposure = _total();
        l.rollingWindowBuyCap = _controls().windowSpent;
        _setLim(l);
        assertEq(_controls().windowRemaining, 0);
        assertEq(_controls().exposureRoom, 0);
    }

    function _assertProportionalExitWhileGated() internal {
        uint256 invBefore = _inv();
        uint256 posBefore = _pos();
        uint256 sale = posBefore / 2;
        (, uint256 sold,,) = _mirrored(_sell(sale, sale));
        assertEq(sold, invBefore * (sale * 1e18 / posBefore) / 1e18, "proportional exit while gated");
        assertEq(_pos(), posBefore - sale);
        _mirrored(_sell(posBefore - sale, posBefore - sale));
        assertEq(_inv(), 0);
        assertEq(_total(), 0);
    }

    function test_b5_allGates_breakerLatched_aLeaderSellStillExitsProportionally() public {
        _gatedState(true);
        _assertProportionalExitWhileGated();
    }

    function test_b5_allGates_drawdownLatched_aLeaderSellStillExitsProportionally() public {
        _gatedState(false);
        _assertProportionalExitWhileGated();
    }

    function test_b5_leaderPositionAdvancesOnAGatedBuy() public {
        MoochVault.Limits memory l = _lim();
        l.failureStreakThreshold = 1;
        _setLim(l);
        _failingBuy();
        assertTrue(_controls().breakerTripped);
        uint256 p = _pos();
        _skipped(_buy(1e17, 2e17));
        assertEq(_pos(), p + 2e17);
        _resume();
        l.maxOpenExposure = 1; // clipped to zero too
        _setLim(l);
        _skipped(_buy(1e17, 3e17));
        assertEq(_pos(), p + 5e17);
    }

    function test_b5_setLimitsValidation() public {
        MoochVault.Limits memory l = _lim();
        l.rollingWindow = 100; // a window without a cap
        vm.prank(owner);
        vm.expectRevert(MoochVault.InvalidLimits.selector);
        vault.setLimits(rWeth, l);
        l.rollingWindow = 0;
        l.rollingWindowBuyCap = 1; // a cap without a window
        vm.prank(owner);
        vm.expectRevert(MoochVault.InvalidLimits.selector);
        vault.setLimits(rWeth, l);
        l.rollingWindowBuyCap = 0;
        l.minBuySize = l.perTradeCap + 1; // a floor above the cap would skip everything
        vm.prank(owner);
        vm.expectRevert(MoochVault.InvalidLimits.selector);
        vault.setLimits(rWeth, l);
    }

    function test_b5_resumeBuys_isOwnerOnlyAndNeedsAKnownBase() public {
        vm.prank(stranger);
        vm.expectRevert(MoochVault.NotOwner.selector);
        vault.resumeBuys(rWeth);
        vm.prank(owner);
        vm.expectRevert(MoochVault.UnknownBase.selector);
        vault.resumeBuys(rOther);
    }

    function test_b5_latchSurvivesLimitChange() public {
        MoochVault.Limits memory l = _lim();
        l.failureStreakThreshold = 1;
        _setLim(l);
        _failingBuy();
        l.failureStreakThreshold = 0;
        _setLim(l);
        assertTrue(_controls().breakerTripped, "changing a limit never resumes buys");
        assertEq(uint256(_skipped(_buy(1e17, 1e17))), uint256(MoochVault.SkipReason.BreakerTripped));
    }

    function test_b5_drawdown_boundaryIsInclusive() public {
        _roundTripLoss();
        uint256 loss = uint256(-_pnl());
        MoochVault.Limits memory l = _lim();
        l.maxDrawdown = loss + 1; // one unit more than the loss: not reached
        _setLim(l);
        _mirrored(_buy(1e15, 1e15));
        assertFalse(_controls().drawdownTripped);
        l.maxDrawdown = loss; // exactly the loss: reached
        _setLim(l);
        assertEq(uint256(_skipped(_buy(1e15, 1e15))), uint256(MoochVault.SkipReason.DrawdownTripped));
    }

    function test_b5_drawdownLatchStaysSetEvenIfTheLimitIsLaterRaised() public {
        MoochVault.Limits memory l = _lim();
        l.maxDrawdown = 1e15;
        _setLim(l);
        _roundTripLoss();
        assertEq(uint256(_skipped(_buy(1e17, 1e17))), uint256(MoochVault.SkipReason.DrawdownTripped));
        l.maxDrawdown = 100e18; // the condition no longer holds, but only resumeBuys clears the latch
        _setLim(l);
        assertEq(uint256(_skipped(_buy(1e17, 1e17))), uint256(MoochVault.SkipReason.DrawdownTripped));
        _resume();
        _mirrored(_buy(1e17, 1e17));
    }

    function test_b5_gas_buyWithEveryControlEnabled() public {
        MoochVault.Limits memory l = _lim();
        l.maxOpenExposure = 100e18;
        l.rollingWindow = 1000;
        l.rollingWindowBuyCap = 100e18;
        l.failureStreakThreshold = 3;
        l.minBuySize = 1e12;
        l.maxDrawdown = 50e18;
        _setLim(l);
        vm.warp(5000);
        vm.prank(proxy);
        uint256 g = gasleft();
        vault.mirror(watcher, _tx(), leader, rWeth, rTok, 1e17, 1e17, PROV);
        uint256 firstGas = g - gasleft();
        emit log_named_uint("first BUY gas, every control on", firstGas);
        // The watcher's minimum request less what the Base Sepolia callback proxy withholds (80,000 + 50,000, read from the
        // proxy on 2026-11-18) is what the vault actually receives. Keep 100k of margin over the worst measured callback.
        uint256 effective = WATCHER_MIN_CALLBACK_GAS - 130_000; // tied to the watcher by its own test
        assertLt(
            firstGas + 100_000, effective, "the worst measured callback keeps 100k of margin under the effective gas"
        );
        vm.prank(proxy);
        g = gasleft();
        vault.mirror(watcher, _tx(), leader, rWeth, rTok, 1e17, 1e17, PROV);
        emit log_named_uint("steady BUY gas, every control on", g - gasleft());
    }

    function test_b5_guardTripsNeverTouchTheStreakOrTheBreaker() public {
        MoochVault.Limits memory l = _lim();
        l.failureStreakThreshold = 2;
        _setLim(l);
        for (uint256 i = 0; i < 5; i++) {
            assertEq(uint256(_skipped(_guardBuy())), uint256(MoochVault.SkipReason.GuardTripped));
        }
        assertEq(_controls().failureStreak, 0);
        assertFalse(_controls().breakerTripped);
        _mirrored(_buy(1e17, 1e17)); // buys still run
    }

    function test_b5_guardTripLeavesAHardFailureStreakAsItWas() public {
        MoochVault.Limits memory l = _lim();
        l.failureStreakThreshold = 3;
        _setLim(l);
        _failingBuy();
        _failingBuy();
        _guardBuy(); // neither grows nor resets the streak
        assertEq(_controls().failureStreak, 2);
        assertFalse(_controls().breakerTripped);
        _failingBuy(); // the third hard failure still trips it
        assertTrue(_controls().breakerTripped);
    }

    // ------------------------------------------------------------------ build 6: local execution price

    function _setSlips(uint16 buy, uint16 exit_) internal {
        MoochVault.Limits memory l = _lim();
        l.maxSlippageBps = buy;
        l.exitSlippageBps = exit_;
        _setLim(l);
    }

    /// @dev A token with `decimals_` whose address is below (`below`) or above the base's, so both pool orderings are hit.
    function _tokenOnSide(uint8 decimals_, bool below) internal returns (MockERC20 t) {
        for (uint256 i = 0; i < 64; i++) {
            t = _token("T", decimals_);
            if ((address(t) < address(weth)) == below) return t;
        }
        revert("no token on the requested side");
    }

    /// @dev A pool of `t` against the base, initialized exactly at `sqrtP` with liquidity around the price, and configured.
    function _poolAt(MockERC20 t, address remote, uint160 sqrtP) internal returns (PoolKey memory k) {
        k = _key(address(weth), address(t), 3000, 60);
        pm.initialize(k, sqrtP);
        int24 tick = TickMath.getTickAtSqrtPrice(sqrtP);
        int24 lo = (tick / 60 - 20) * 60;
        _fund(t, lp, address(router), 1e45);
        _fund(weth, lp, address(router), 1e45);
        vm.prank(lp);
        router.modify(k, lo, lo + 2400, int256(1e22));
        uint8 d = t.decimals();
        vm.prank(owner);
        vault.configureToken(remote, address(t), d, rWeth, 3000, 60);
    }

    /// @dev The minimum output the vault must pass to the swap, hand computed from an exact rational price. The pool price
    ///      is token1/token0 in raw units. `num2/den2` is that price (a square of the sqrt ratio). The vault's tolerance is
    ///      applied with the same two floors as the contract: the expected output, then the tolerance.
    function _handMinOut(uint256 amountIn, bool inputIsToken0, uint256 num2, uint256 den2, uint256 slip)
        internal
        pure
        returns (uint256)
    {
        uint256 expected = inputIsToken0 ? amountIn * num2 / den2 : amountIn * den2 / num2;
        return expected * (10_000 - slip) / 10_000;
    }

    struct PricePoint {
        uint8 decimals;
        bool below; // the token's address is below the base's, so the token is token0
        uint160 sqrtP;
        uint256 num2; // price = num2 / den2 exactly
        uint256 den2;
    }

    function _checkPricePoint(PricePoint memory pp, uint256 idx) internal {
        MockERC20 t = _tokenOnSide(pp.decimals, pp.below);
        address remote = makeAddr(string.concat("rPoint", vm.toString(idx)));
        PoolKey memory k = _poolAt(t, remote, pp.sqrtP);
        // Whether the base is token0 decides the direction of each leg.
        bool baseIsToken0 = !pp.below;
        // BUY leg, two floors, the higher wins. The leader's fill ratio gives `leaderOut * (10000 - 100) / 10000`; this pool's
        // own spot gives the wide local floor `quote * (10000 - 2500) / 10000`.
        uint256 spend = 1e15;
        uint256 leaderOut = _handMinOut(spend, baseIsToken0, pp.num2, pp.den2, 0) + 12_345;
        // (a) pool at its true price, which is the price the leader got: the leader floor binds, exactly as before.
        _mockExactSqrtPrice(pm, k, pp.sqrtP);
        vm.expectCall(
            address(vault),
            abi.encodeCall(
                vault.executeSwap, (address(weth), address(t), 3000, 60, spend, leaderOut * (10_000 - 100) / 10_000, 0)
            )
        );
        _mirror(_tx(), rWeth, remote, spend, leaderOut);
        vm.clearMockedCalls();
        // (b) pool pinned at sqrt x3 (price x9) against the unchanged leader ratio: the floor is the higher of the leader floor
        // and the local floor computed from the pinned price (hand computed at price x9).
        _mockExactSqrtPrice(pm, k, pp.sqrtP * 3);
        uint256 leaderFloor = leaderOut * (10_000 - 100) / 10_000;
        uint256 localFloor = _handMinOut(spend, baseIsToken0, pp.num2 * 9, pp.den2, 2500);
        vm.expectCall(
            address(vault),
            abi.encodeCall(
                vault.executeSwap,
                (address(weth), address(t), 3000, 60, spend, leaderFloor > localFloor ? leaderFloor : localFloor, 0)
            )
        );
        _mirror(_tx(), rWeth, remote, spend, leaderOut);
        vm.clearMockedCalls();

        // The sell: first acquire inventory with a tolerant buy at the real price, then pin the read and exit it all.
        _setSlips(1000, 1000);
        _mirror(_tx(), rWeth, remote, 1e17, _handMinOut(1e17, baseIsToken0, pp.num2, pp.den2, 0));
        _setSlips(100, 500);
        uint256 inv = vault.inventory(address(weth), address(t));
        if (inv == 0) return; // a price so low the buy bought nothing: nothing to exit
        _mockExactSqrtPrice(pm, k, pp.sqrtP);
        vm.expectCall(
            address(vault),
            abi.encodeWithSelector(vault.executeSwap.selector, address(t), address(weth), 3000, 60, inv, _handMinOut(inv, !baseIsToken0, pp.num2, pp.den2, 500))
        );
        _mirror(_tx(), remote, rWeth, type(uint128).max, 1);
        vm.clearMockedCalls();
    }

    /// @dev The minimum output is computed from the pool's own slot0 for both legs, with the buy and exit tolerances, at
    ///      several sqrt prices, both token orderings, and 6, 8 and 18 decimals. Prices are exact squares of rational sqrt
    ///      ratios so the expectation is independent integer arithmetic, not the contract's formula.
    function test_price_minOutMatchesHandComputedValuesAcrossPricesOrderingsAndDecimals() public {
        uint160 q = SQRT_1_1;
        PricePoint[8] memory pts = [
            PricePoint(18, true, q * 2, 4, 1), // price 4
            PricePoint(18, false, q * 2, 4, 1),
            PricePoint(18, true, q / 2, 1, 4), // price 1/4
            PricePoint(18, false, q / 2, 1, 4),
            PricePoint(6, true, q / 1024 / 1024, 1, 2 ** 40), // 18-decimal base against a 6-decimal token: raw price 2^-40
            PricePoint(6, false, q / 1024 / 1024, 1, 2 ** 40),
            PricePoint(8, true, q * 1024, 2 ** 20, 1), // raw price 2^20
            PricePoint(8, false, q * 1024, 2 ** 20, 1)
        ];
        for (uint256 i = 0; i < pts.length; i++) {
            _checkPricePoint(pts[i], i);
        }
    }

    function test_price_theExitQuoteIsExactAboveTheX128Threshold() public {
        // A sqrt price above 2^128 takes the X128 branch; the exit floor must still be exact for a power of two price.
        uint160 hi = uint160(uint256(SQRT_1_1) << 40); // price 2^80, above the 2^128 sqrt threshold
        MockERC20 t = _tokenOnSide(18, false); // the base is token0, the token is token1: price is token1 per base
        address remote = makeAddr("rHigh");
        PoolKey memory k = _poolAt(t, remote, hi);
        _setSlips(1000, 1000);
        _mirror(_tx(), rWeth, remote, 1e6, 1e6 * 2 ** 80); // the leader's price equals the pool's: the buy executes
        uint256 inv = vault.inventory(address(weth), address(t));
        assertGt(inv, 0);
        _setSlips(100, 500);
        _mockExactSqrtPrice(pm, k, hi);
        // the exit sells token1 for base (token0): out = in / 2^80
        vm.expectCall(
            address(vault),
            abi.encodeWithSelector(vault.executeSwap.selector, address(t), address(weth), 3000, 60, inv, (inv / 2 ** 80) * 9500 / 10_000)
        );
        _mirror(_tx(), remote, rWeth, type(uint128).max, 1);
        vm.clearMockedCalls();
    }

    function test_exit_aSellThatFailsUnderTheBuyToleranceCompletesUnderTheExitTolerance() public {
        // Make the pool thin enough that a 2e22 trade moves the price a couple of percent.
        weth.mint(address(vault), 1e23);
        MoochVault.Limits memory l = _lim();
        l.perTradeCap = 1e23;
        l.maxSlippageBps = 500;
        l.exitSlippageBps = 500;
        _setLim(l);
        _mirrored(_buy(2e22, 2e22)); // acquired under a tolerance wide enough for the impact
        uint256 inv = _inv();
        // a sell of everything: impact plus fee is above 1%
        l.maxSlippageBps = 100;
        l.exitSlippageBps = 100;
        _setLim(l);
        // under the tight exit tolerance only part fits: that part is sold and the rest is carried
        (, uint256 part,,) = _mirrored(_sell(2e22, 2e22));
        assertGt(part, 0);
        assertLt(part, inv, "not all of it fits within 1 percent");
        assertEq(_inv(), inv - part);
        assertEq(vault.exitBacklog(address(weth), address(tok)), inv - part);
        // under the wider exit tolerance the next leader sale, however small, completes the rest
        l.exitSlippageBps = 500;
        _setLim(l);
        (, uint256 sold,,) = _mirrored(_sell(1e12, 1e12));
        assertEq(sold, inv - part);
        assertEq(_inv(), 0);
        assertEq(vault.exitBacklog(address(weth), address(tok)), 0);
    }

    function test_exit_isNeverBlockedByTheLeadersPrice() public {
        _setSlips(100, 500);
        _mirrored(_buy(1e18, 1e18));
        // the leader's sale price is absurd in either direction; the exit uses only the local price
        (, uint256 sold,,) = _mirrored(_sell(2e17, 1));
        assertGt(sold, 0);
        (, sold,,) = _mirrored(_sell(2e17, type(uint128).max));
        assertGt(sold, 0);
    }

    function test_exit_failuresNeverTouchTheBreaker() public {
        MoochVault.Limits memory l = _lim();
        l.failureStreakThreshold = 1;
        _setLim(l);
        _mirrored(_buy(1e18, 1e18));
        _guardSell(1e17, 1e17); // guard trip on an exit
        vm.mockCallRevert(address(tok), abi.encodeWithSelector(tok.transfer.selector), "frozen");
        assertEq(uint256(_skipped(_sell(1e17, 1e17))), uint256(MoochVault.SkipReason.SwapFailed)); // hard failure on an exit
        vm.clearMockedCalls();
        assertEq(_controls().failureStreak, 0);
        assertFalse(_controls().breakerTripped);
    }

    function test_limits_exitMustNotBeTighterThanBuy() public {
        MoochVault.Limits memory l = _lim();
        l.maxSlippageBps = 300;
        l.exitSlippageBps = 299;
        vm.prank(owner);
        vm.expectRevert(MoochVault.InvalidLimits.selector);
        vault.setLimits(rWeth, l);
        l.exitSlippageBps = 1001;
        vm.prank(owner);
        vm.expectRevert(MoochVault.InvalidLimits.selector);
        vault.setLimits(rWeth, l);
    }

    // ------------------------------------------------------------------ build 7: decimals guard, window on a partial fill

    function test_decimals_aMismatchedTokenIsRefusedAndAMatchingOneIsAccepted() public {
        // a pool for the 6-decimal token against the base exists, so only the decimals decide
        PoolKey memory k6 = _key(address(weth), address(six), 3000, 60);
        _fund(six, lp, address(router), 1e30);
        _fund(weth, lp, address(router), 1e30);
        pm.initialize(k6, SQRT_1_1);
        vm.startPrank(owner);
        vm.expectRevert(abi.encodeWithSelector(MoochVault.DecimalsMismatch.selector, 6, 18));
        vault.configureToken(rOther, address(six), 18, rWeth, 3000, 60); // stated 18 on the leader's chain, 6 here
        vm.expectRevert(abi.encodeWithSelector(MoochVault.DecimalsMismatch.selector, 6, 8));
        vault.configureToken(rOther, address(six), 8, rWeth, 3000, 60);
        vault.configureToken(rOther, address(six), 6, rWeth, 3000, 60); // equal decimals: accepted
        vm.stopPrank();
        assertTrue(_isConfigured(rOther));
    }

    function _isConfigured(address remote) internal view returns (bool active) {
        (, active) = vault.tokens(remote);
    }

    function test_decimals_aTokenWithoutReadableDecimalsRevertsWithAClearError() public {
        vm.startPrank(owner);
        address eoa = makeAddr("notAToken");
        vm.expectRevert(abi.encodeWithSelector(MoochVault.DecimalsUnavailable.selector, eoa));
        vault.configureToken(rOther, eoa, 18, rWeth, 3000, 60);
        vm.expectRevert(abi.encodeWithSelector(MoochVault.DecimalsUnavailable.selector, address(router)));
        vault.configureToken(rOther, address(router), 18, rWeth, 3000, 60); // a contract with no decimals()
        // a token whose decimals() returns something that is not a uint8 must not be truncated into a match
        MockERC20 odd = _token("ODD", 18);
        vm.mockCall(address(odd), abi.encodeWithSelector(odd.decimals.selector), abi.encode(uint256(256 + 18)));
        vm.expectRevert(abi.encodeWithSelector(MoochVault.DecimalsUnavailable.selector, address(odd)));
        vault.configureToken(rOther, address(odd), 18, rWeth, 3000, 60);
        vm.stopPrank();
    }

    function test_decimals_theSameGuardRunsForBaseAssets() public {
        vm.startPrank(owner);
        address rUsdc = makeAddr("rUsdc");
        vm.expectRevert(abi.encodeWithSelector(MoochVault.DecimalsMismatch.selector, 6, 18));
        vault.configureBase(rUsdc, address(six), 18, _limits(1, 1));
        address eoa = makeAddr("notABase");
        vm.expectRevert(abi.encodeWithSelector(MoochVault.DecimalsUnavailable.selector, eoa));
        vault.configureBase(rUsdc, eoa, 6, _limits(1, 1));
        vault.configureBase(rUsdc, address(six), 6, _limits(1, 1));
        vm.stopPrank();
    }

    /// @dev Reachable partial fill: V4Swapper swaps with no price limit other than the pool's extreme sqrt price, so the full
    ///      input is consumed only if the pool has liquidity to absorb it. A pool whose liquidity is concentrated in a narrow
    ///      range consumes only part of a large input. The window spend and the cost basis must both use what actually
    ///      left the vault, not the requested amount.
    function test_window_aPartialFillCountsOnlyTheExecutedBaseAmount() public {
        MockERC20 thin = _token("THIN", 18);
        address rThin = makeAddr("rThin");
        _fund(thin, lp, address(router), 1e30);
        PoolKey memory kThin = _key(address(weth), address(thin), 3000, 60);
        pm.initialize(kThin, SQRT_1_1);
        vm.prank(lp);
        router.modify(kThin, -60, 60, int256(1e18));
        vm.prank(owner);
        vault.configureToken(rThin, address(thin), 18, rWeth, 3000, 60);
        MoochVault.Limits memory l = _lim();
        l.rollingWindow = 1000;
        l.rollingWindowBuyCap = 5e18;
        _setLim(l);
        vm.warp(10_000);

        uint256 wethBefore = weth.balanceOf(address(vault));
        _mirror(_tx(), rWeth, rThin, PARTIAL_SPEND, 1e12); // a low leader price keeps the leader floor out of the way
        uint256 left = wethBefore - weth.balanceOf(address(vault));
        assertGt(left, 0);
        assertLt(left, PARTIAL_SPEND, "the pool consumed only part of the requested input");
        assertEq(_controls().windowSpent, left, "the window counts the executed amount");
        assertEq(vault.costBasis(address(weth), address(thin)), left, "and so does the cost basis");
        assertEq(_controls().windowRemaining, 5e18 - left);
    }

    function test_decimals_theGuardAlsoRunsWhenAnAlreadyConfiguredTokenGetsASecondPool() public {
        PoolKey memory k = _key(address(six), address(tok), 3000, 60);
        _fund(six, lp, address(router), 1e30);
        _fund(tok, lp, address(router), 1e30);
        pm.initialize(k, SQRT_1_1);
        vm.startPrank(owner);
        vault.configureBase(rUsdc, address(six), 6, _limits(1e12, 100));
        vm.expectRevert(abi.encodeWithSelector(MoochVault.DecimalsMismatch.selector, 18, 6));
        vault.configureToken(rTok, address(tok), 6, rUsdc, 3000, 60); // rTok is already configured with 18
        vault.configureToken(rTok, address(tok), 18, rUsdc, 3000, 60);
        vm.stopPrank();
    }

    // ------------------------------------------------------------------ build 12: out-of-gas is a capacity skip

    /// @dev Deliver a mirror callback with a fixed gas allowance, as the callback proxy does, and return the outcome events.
    function _mirrorWithGas(
        bytes32 txh,
        address sold,
        address bought,
        uint256 amtSold,
        uint256 amtBought,
        uint256 gasLimit
    ) internal returns (Vm.Log[] memory mine, bool ok) {
        vm.recordLogs();
        vm.prank(proxy);
        (ok,) = address(vault).call{gas: gasLimit}(
            abi.encodeCall(vault.mirror, (watcher, txh, leader, sold, bought, amtSold, amtBought, PROV))
        );
        Vm.Log[] memory all = vm.getRecordedLogs();
        uint256 n;
        for (uint256 i = 0; i < all.length; i++) {
            if (_isOutcome(all[i])) n++;
        }
        mine = new Vm.Log[](n);
        n = 0;
        for (uint256 i = 0; i < all.length; i++) {
            if (_isOutcome(all[i])) mine[n++] = all[i];
        }
    }

    /// @dev A token whose transfer burns 400k gas, with a real pool against the base, allowlisted.
    function _hogToken() internal returns (GasHogERC20 hog, address rHog) {
        hog = new GasHogERC20("HOG", "HOG", 18, 400_000);
        rHog = makeAddr("rHog");
        _fund(hog, lp, address(router), 1e30);
        _seed(pm, router, _key(address(weth), address(hog), 3000, 60), lp, 1e24, 0);
        vm.prank(owner);
        vault.configureToken(rHog, address(hog), 18, rWeth, 3000, 60);
    }

    uint256 internal constant CALLBACK_GAS = 520_000; // the least the vault gets: the minimum 650k request less the 130k withheld

    function test_capacity_aSwapThatRunsOutOfGasIsACapacitySkipAndNeverFeedsTheBreaker() public {
        MoochVault.Limits memory l = _lim();
        l.failureStreakThreshold = 2;
        _setLim(l);
        (GasHogERC20 hog, address rHog) = _hogToken();
        uint256 wethBefore = weth.balanceOf(address(vault));
        for (uint256 i = 0; i < 5; i++) {
            (Vm.Log[] memory ev, bool ok) = _mirrorWithGas(_tx(), rWeth, rHog, 1e17, 1e17, CALLBACK_GAS);
            assertTrue(ok, "the mirror itself never runs out of gas");
            assertEq(uint256(_skipped(ev)), uint256(MoochVault.SkipReason.CapacityExceeded));
        }
        assertEq(_controls().failureStreak, 0, "capacity skips do not count");
        assertFalse(_controls().breakerTripped, "five of them with a threshold of two: still not latched");
        assertEq(weth.balanceOf(address(vault)), wethBefore, "nothing was spent");
        assertEq(vault.inventory(address(weth), address(hog)), 0);
        assertEq(_total(), 0);
        // every other token on the base still works
        _mirrored(_buy(1e17, 1e17));
    }

    function test_capacity_theMirrorFinishesItsBookkeepingWhenTheSwapRunsOutOfGas() public {
        (, address rHog) = _hogToken();
        bytes32 txh = _tx();
        (Vm.Log[] memory ev, bool ok) = _mirrorWithGas(txh, rWeth, rHog, 1e17, 1e17, CALLBACK_GAS);
        assertTrue(ok);
        assertEq(uint256(_skipped(ev)), uint256(MoochVault.SkipReason.CapacityExceeded), "the event was emitted");
        assertTrue(vault.processed(txh), "the leader transaction is marked handled");
        assertEq(vault.leaderPosition(rHog), 1e17, "the leader position still advanced");
        assertEq(_controls().windowSpent, 0, "no window spend");
        assertEq(_total(), 0, "no cost basis");
        // a replay is a duplicate, not a second attempt
        (Vm.Log[] memory again,) = _mirrorWithGas(txh, rWeth, rHog, 1e17, 1e17, CALLBACK_GAS);
        assertEq(uint256(_skipped(again)), uint256(MoochVault.SkipReason.Duplicate));
    }

    function test_capacity_aCallbackWithTooLittleGasIsReportedNotAttempted() public {
        // 250k leaves under 50k for the swap after the reserve and the checks: the vault reports instead of calling
        (Vm.Log[] memory ev, bool ok) = _mirrorWithGas(_tx(), rWeth, rTok, 1e17, 1e17, 250_000);
        assertTrue(ok);
        assertEq(uint256(_skipped(ev)), uint256(MoochVault.SkipReason.CapacityExceeded));
        assertEq(_controls().failureStreak, 0);
        assertEq(_inv(), 0);
    }

    function test_capacity_aGenuineRevertUnderTheSameGasCapStillCountsAndLatches() public {
        MoochVault.Limits memory l = _lim();
        l.failureStreakThreshold = 2;
        _setLim(l);
        vm.mockCallRevert(address(weth), abi.encodeWithSelector(weth.transfer.selector), "frozen");
        for (uint256 i = 0; i < 2; i++) {
            (Vm.Log[] memory ev,) = _mirrorWithGas(_tx(), rWeth, rTok, 1e17, 1e17, CALLBACK_GAS);
            assertEq(
                uint256(_skipped(ev)), uint256(MoochVault.SkipReason.SwapFailed), "an early revert is not capacity"
            );
        }
        vm.clearMockedCalls();
        assertEq(_controls().failureStreak, 2);
        assertTrue(_controls().breakerTripped, "latched at the threshold, as before");
    }

    function test_capacity_anOrdinaryBuyIsUnaffectedAndFitsTheDeliverableGas() public {
        uint256 g = gasleft();
        (Vm.Log[] memory ev, bool ok) = _mirrorWithGas(_tx(), rWeth, rTok, 1e17, 1e17, CALLBACK_GAS);
        g = g - gasleft();
        assertTrue(ok);
        (, uint256 spent,,) = _mirrored(ev);
        assertEq(spent, 1e17);
        assertLt(
            g, 400_000, "comparable to the uncapped first buy (this figure includes the log recording of the helper)"
        );
        // and an exit under the same allowance
        (Vm.Log[] memory ev2,) = _mirrorWithGas(_tx(), rTok, rWeth, 5e16, 5e16, CALLBACK_GAS);
        _mirrored(ev2);
    }

    /// @dev The case the reserve exists for. The swap would FINISH if it were handed everything the EVM allows (63/64 of the
    ///      gas left), but then too little would remain for the bookkeeping, and the whole mirror would run out of gas and
    ///      revert, losing the report and the leader position. With the cap the swap is stopped first, and the mirror
    ///      completes.
    function test_capacity_aSwapThatWouldFinishButStarveTheBookkeepingIsStoppedByTheCap() public {
        (GasHogERC20 hog, address rHog) = _hogToken();
        hog.setBurn(250_000);
        bytes32 txh = _tx();
        (Vm.Log[] memory ev, bool ok) = _mirrorWithGas(txh, rWeth, rHog, 1e17, 1e17, CALLBACK_GAS);
        assertTrue(ok, "the mirror completed instead of running out of gas itself");
        assertEq(uint256(_skipped(ev)), uint256(MoochVault.SkipReason.CapacityExceeded));
        assertTrue(vault.processed(txh));
        assertEq(vault.leaderPosition(rHog), 1e17);
        assertEq(vault.inventory(address(weth), address(hog)), 0, "and nothing was half written");
    }

    // ------------------------------------------------------------------ build 14: dual floors

    function _thinPool() internal returns (address rThin) {
        MockERC20 thin = _token("THIN14", 18);
        rThin = makeAddr("rThin14");
        _fund(thin, lp, address(router), 1e30);
        PoolKey memory kThin = _key(address(weth), address(thin), 3000, 60);
        pm.initialize(kThin, SQRT_1_1);
        vm.prank(lp);
        router.modify(kThin, -60, 60, int256(1e18));
        vm.prank(owner);
        vault.configureToken(rThin, address(thin), 18, rWeth, 3000, 60);
    }

    function _push(bool zeroForOne, uint256 amt) internal returns (address a) {
        a = makeAddr("atk14");
        _fund(weth, a, address(router), 1e30);
        _fund(tok, a, address(router), 1e30);
        TestRouter.Hop[] memory h = new TestRouter.Hop[](1);
        h[0] = TestRouter.Hop(kPool, zeroForOne, amt);
        vm.prank(a);
        router.swapPath(h);
    }

    /// @dev Pin the pool's reported price to exactly 1 so the expected floors are exact integers.
    function _pinParity() internal {
        _mockExactSqrtPrice(pm, kPool, SQRT_1_1);
    }

    function test_b14_buyFloor_slackForASaneLeaderRatio_bindsOnlyWhenTheLeaderRatioIsAbsurd() public {
        _pinParity();
        // sane: the leader got 1:1, the pool is at 1:1. Leader floor 0.99 binds, the local floor (0.75) is slack.
        vm.expectCall(
            address(vault), abi.encodeCall(vault.executeSwap, (address(weth), address(tok), 3000, 60, 1e17, 99e15, 0))
        );
        _mirror(_tx(), rWeth, rTok, 1e17, 1e17);
        // a leader 20% worse than the pool (normal cross-chain basis, extreme): leader floor 0.792 still above 0.75
        vm.expectCall(
            address(vault), abi.encodeCall(vault.executeSwap, (address(weth), address(tok), 3000, 60, 1e17, 792e14, 0))
        );
        _mirror(_tx(), rWeth, rTok, 1e17, 8e16);
        // a leader ratio 30% below the pool: leader floor 0.693 is under 0.75, so the local floor is the effective one
        vm.expectCall(
            address(vault), abi.encodeCall(vault.executeSwap, (address(weth), address(tok), 3000, 60, 1e17, 75e15, 0))
        );
        _mirror(_tx(), rWeth, rTok, 1e17, 7e16);
        // an absurd ratio (1e-7 of the price): the leader floor is nothing and the local floor is 0.75
        vm.expectCall(
            address(vault), abi.encodeCall(vault.executeSwap, (address(weth), address(tok), 3000, 60, 1e17, 75e15, 0))
        );
        _mirror(_tx(), rWeth, rTok, 1e17, 1e10);
        vm.clearMockedCalls();
    }

    function test_b14_buyFloor_refusesAGrossFillWhenTheLeaderRatioIsAbsurdlyLow() public {
        address rThin = _thinPool();
        uint256 wethBefore = weth.balanceOf(address(vault));
        // the thin pool absorbs only a sliver of 1e18; the leader's absurd ratio would have allowed the partial fill
        Vm.Log[] memory ev = _mirror(_tx(), rWeth, rThin, 1e18, 1e12);
        assertEq(uint256(_skipped(ev)), uint256(MoochVault.SkipReason.GuardTripped));
        assertEq(weth.balanceOf(address(vault)), wethBefore, "nothing spent");
        assertEq(vault.totalCostBasis(address(weth)), 0);
        assertEq(_controls().failureStreak, 0, "a guard trip is not a hard failure");
        // the same pool and the same absurd ratio, sized within what the pool absorbs, executes
        _decodeLoose(_mirror(_tx(), rWeth, rThin, PARTIAL_SPEND, 1e12));
        assertGt(vault.totalCostBasis(address(weth)), 0);
    }

    function test_b14_buyFloor_anHonestBuyWithinNormalBasisAndImpactStillFires() public {
        // a 2e22 buy in the standard pool moves the price a couple of percent; the leader got the same price
        weth.mint(address(vault), 1e23);
        MoochVault.Limits memory l = _lim();
        l.perTradeCap = 1e23;
        l.maxSlippageBps = 500;
        l.exitSlippageBps = 500;
        _setLim(l);
        _mirrored(_buy(2e22, 2e22));
        // and a following buy at the now 2% worse price, inside the 5% buy tolerance, is still followed
        _mirrored(_buy(1e18, 1e18));
    }

    /// @dev The stated limit of the local floor: the reference is the pool's own spot, so a pool moved BEFORE the callback
    ///      moves the reference with it. With an absurd leader ratio the buy still fills at the pumped price. The leader floor,
    ///      not this one, is what refuses a pre-moved pool when the leader's ratio is honest (see P02 of REVIEW-vault.md).
    function test_b14_buyFloor_doesNotDetectAPreMovedSpot_itOnlyBoundsExecutionAgainstTheSpotItSaw() public {
        _push(address(weth) < address(tok), 3e23); // attacker pumps the tok price before the callback
        assertEq(
            uint256(_skipped(_buy(1e18, 1e18))),
            uint256(MoochVault.SkipReason.GuardTripped),
            "an honest ratio is refused"
        );
        (,, uint256 got,) = _mirrored(_buy(1e18, 1e12)); // an absurd ratio is not
        assertLt(got, 8e17, "filled at the pumped price");
    }

    function test_b14_exitFloor_isOffByDefault_andExitsPriceOffTheLocalSpotAlone() public {
        (,,,,, uint16 floorBps,,,,,,) = vault.limits(rWeth);
        assertEq(floorBps, 0);
        _mirrored(_buy(1e18, 1e18));
        uint256 inv = _inv();
        _pinParity();
        // the leader sells at a tight 1:1: with the floor off only the local floor (0.95) is passed
        vm.expectCall(
            address(vault),
            abi.encodeWithSelector(vault.executeSwap.selector, address(tok), address(weth), 3000, 60, inv, inv * 9500 / 10_000)
        );
        _mirror(_tx(), rTok, rWeth, 1e18, 1e18);
        vm.clearMockedCalls();
    }

    function test_b14_exitFloor_on_isTheHigherOfTheTwoFloors() public {
        _mirrored(_buy(1e18, 1e18));
        uint256 inv = _inv();
        MoochVault.Limits memory l = _lim();
        l.exitLeaderFloorBps = 200;
        _setLim(l);
        _pinParity();
        // leader ratio 1:1, tolerance 2%: leader floor 0.98 is above the local 0.95 and binds
        vm.expectCall(
            address(vault),
            abi.encodeWithSelector(vault.executeSwap.selector, address(tok), address(weth), 3000, 60, inv, inv * 9800 / 10_000)
        );
        _mirror(_tx(), rTok, rWeth, 1e18, 1e18);
        vm.clearMockedCalls();
    }

    function test_b14_exitFloor_on_localFloorBindsWhenTheLeaderRatioIsLow() public {
        _mirrored(_buy(2e18, 2e18));
        uint256 inv = _inv();
        MoochVault.Limits memory l = _lim();
        l.exitLeaderFloorBps = 200;
        _setLim(l);
        _pinParity();
        // the leader got half the pool's price: leader floor 0.49 is under the local 0.95, which stays effective
        vm.expectCall(
            address(vault),
            abi.encodeWithSelector(vault.executeSwap.selector, address(tok), address(weth), 3000, 60, inv / 2, (inv / 2) * 9500 / 10_000)
        );
        _mirror(_tx(), rTok, rWeth, 1e18, 5e17);
        vm.clearMockedCalls();
    }

    function test_b14_exitFloor_on_aSandwichedExitSkipsInsteadOfDumping_off_itDumps() public {
        _mirrored(_buy(1e18, 1e18));
        uint256 inv = _inv();
        _push(address(tok) < address(weth), 1e23); // attacker drives the tok price down about 18%
        MoochVault.Limits memory l = _lim();
        l.exitLeaderFloorBps = 1000;
        _setLim(l);
        assertEq(uint256(_skipped(_sell(1e18, 1e18))), uint256(MoochVault.SkipReason.GuardTripped));
        assertEq(_inv(), inv, "nothing sold into the sandwich");
        assertEq(_controls().failureStreak, 0);
        // the floor off: the same exit completes at the manipulated price (today's completion-biased behavior)
        l.exitLeaderFloorBps = 0;
        _setLim(l);
        (, uint256 sold, uint256 got,) = _mirrored(_sell(1e18, 1e18));
        assertEq(sold, inv);
        assertLt(got, inv * 85 / 100, "dumped well below what the leader got");
    }

    function test_b14_exitFloor_on_aNormalExitStillCompletes() public {
        _mirrored(_buy(1e18, 1e18));
        MoochVault.Limits memory l = _lim();
        l.exitLeaderFloorBps = 1000;
        _setLim(l);
        uint256 inv = _inv();
        (, uint256 sold, uint256 got,) = _mirrored(_sell(1e18, 1e18));
        assertEq(sold, inv);
        assertGt(got, inv * 99 / 100);
        assertEq(_inv(), 0);
    }

    function test_b14_exitFloor_validation() public {
        MoochVault.Limits memory l = _lim();
        l.exitLeaderFloorBps = 5000;
        _setLim(l); // the bound itself is allowed
        l.exitLeaderFloorBps = 5001;
        vm.prank(owner);
        vm.expectRevert(MoochVault.InvalidLimits.selector);
        vault.setLimits(rWeth, l);
        l.exitLeaderFloorBps = 0;
        _setLim(l);
    }

    // ------------------------------------------------------------------ build 15: price-limit market skip

    /// @dev PoolManager error raised by Pool.swap when the pool already sits at or beyond the swap's price limit.
    bytes4 internal constant PRICE_LIMIT_ALREADY_EXCEEDED =
        bytes4(keccak256("PriceLimitAlreadyExceeded(uint160,uint160)"));

    function _breakerLimits() internal {
        MoochVault.Limits memory l = _lim();
        l.failureStreakThreshold = 3;
        _setLim(l);
    }

    /// @dev Finding 3 re-examined after build 14: the wide local floor sits AFTER the swap's own checks, so a pool already
    ///      at its price limit reverts inside PoolManager.swap before any output floor is evaluated.
    function test_b15_poolAtItsPriceLimit_buyIsAMarketSkipAndNeverLatchesTheBreaker() public {
        _breakerLimits();
        _push(address(weth) < address(tok), 1e33); // price pushed to the limit in the vault's buy direction
        for (uint256 i = 0; i < 4; i++) {
            Vm.Log[] memory ev = _buy(1e17, 1e17);
            assertEq(uint256(_skipped(ev)), uint256(MoochVault.SkipReason.MarketUnfillable), "market skip");
        }
        assertEq(_controls().failureStreak, 0, "the failure streak is untouched");
        assertFalse(_controls().breakerTripped, "the breaker is not latched on a healthy vault");
        assertEq(vault.totalCostBasis(address(weth)), 0);
    }

    /// @dev An exit into a pool at its limit never reaches the swap: at the lowest price in the exit direction the token is
    ///      worth nothing, the local quote rounds to zero and the exit is already a `ZeroSize` skip (build 14 review, P01 large
    ///      push). It is not a hard failure and never touches the streak.
    function test_b15_poolAtItsPriceLimit_exitIsASafeSkipAndNeverTouchesTheStreak() public {
        _mirrored(_buy(1e18, 1e18));
        uint256 inv = _inv();
        _push(address(tok) < address(weth), 1e33); // pushed to the limit in the vault's exit direction
        assertEq(uint256(_skipped(_sell(5e17, 5e17))), uint256(MoochVault.SkipReason.ZeroSize));
        assertEq(_inv(), inv, "nothing sold");
        assertEq(_controls().failureStreak, 0);
    }

    function test_b15_aGenuineRevertStillCountsAndStillLatches() public {
        _breakerLimits();
        for (uint256 i = 0; i < 3; i++) {
            assertEq(uint256(_skipped(_failingBuy())), uint256(MoochVault.SkipReason.SwapFailed));
        }
        assertEq(_controls().failureStreak, 3);
        assertTrue(_controls().breakerTripped);
    }

    /// @dev A token that reverts with the price-limit error data while the pool is NOT at its limit is not a market
    ///      condition: the on-chain state check rejects the spoof and the failure counts.
    function test_b15_aSpoofedPriceLimitRevertFromATokenStillCounts() public {
        _breakerLimits();
        vm.mockCallRevert(
            address(weth),
            abi.encodeWithSelector(weth.transfer.selector),
            abi.encodeWithSelector(PRICE_LIMIT_ALREADY_EXCEEDED, uint160(1), uint160(1))
        );
        for (uint256 i = 0; i < 3; i++) {
            assertEq(uint256(_skipped(_buy(1e17, 1e17))), uint256(MoochVault.SkipReason.SwapFailed));
        }
        vm.clearMockedCalls();
        assertEq(_controls().failureStreak, 3);
        assertTrue(_controls().breakerTripped);
    }

    function test_b15_aMarketSkipLeavesAnExistingStreakAsItWasAndOrdinaryBuysStillFire() public {
        _breakerLimits();
        _failingBuy();
        _failingBuy();
        assertEq(_controls().failureStreak, 2);
        address a = _push(address(weth) < address(tok), 1e33);
        assertEq(uint256(_skipped(_buy(1e17, 1e17))), uint256(MoochVault.SkipReason.MarketUnfillable));
        assertEq(_controls().failureStreak, 2, "neither grown nor reset");
        assertFalse(_controls().breakerTripped);
        // the market recovers (the attacker trades back exactly what it bought); an ordinary buy fires and resets the streak
        uint256 bought = tok.balanceOf(a) - 1e30;
        TestRouter.Hop[] memory h = new TestRouter.Hop[](1);
        h[0] = TestRouter.Hop(kPool, address(tok) < address(weth), bought);
        vm.prank(a);
        router.swapPath(h);
        _mirrored(_buy(1e17, 5e16));
        assertEq(_controls().failureStreak, 0);
    }

    function test_b15_theSelectorMatchesTheV4PoolError() public pure {
        assertEq(PRICE_LIMIT_ALREADY_EXCEEDED, Pool.PriceLimitAlreadyExceeded.selector);
    }

    function _b15Spoof(bool below) internal {
        MockERC20 t = _tokenOnSide(18, below);
        address remote = makeAddr(below ? "rSpoofBelow" : "rSpoofAbove");
        _poolAt(t, remote, SQRT_1_1);
        _breakerLimits();
        // PoolManager.swap reverts with the price-limit error data while the pool sits mid-range: not a market condition
        vm.mockCallRevert(
            address(pm),
            abi.encodeWithSelector(IPoolManager.swap.selector),
            abi.encodeWithSelector(PRICE_LIMIT_ALREADY_EXCEEDED, uint160(1), uint160(1))
        );
        for (uint256 i = 0; i < 3; i++) {
            assertEq(
                uint256(_skipped(_mirror(_tx(), rWeth, remote, 1e17, 1e17))), uint256(MoochVault.SkipReason.SwapFailed)
            );
        }
        vm.clearMockedCalls();
        assertEq(_controls().failureStreak, 3, "a look-alike revert from a pool that is not at its limit counts");
        assertTrue(_controls().breakerTripped);
    }

    function test_b15_lookAlikePriceLimitRevertWithThePoolMidRange_countsInBothTokenOrderings() public {
        _b15Spoof(true);
    }

    function test_b15_lookAlikePriceLimitRevertWithThePoolMidRange_countsInBothTokenOrderings_other() public {
        _b15Spoof(false);
    }

    function _b15Limit(bool below) internal {
        MockERC20 t = _tokenOnSide(18, below);
        address remote = makeAddr(below ? "rLimBelow" : "rLimAbove");
        PoolKey memory k = _poolAt(t, remote, SQRT_1_1);
        _breakerLimits();
        address a = makeAddr("atkLim");
        _fund(weth, a, address(router), 1e40);
        _fund(t, a, address(router), 1e40);
        TestRouter.Hop[] memory h = new TestRouter.Hop[](1);
        h[0] = TestRouter.Hop(k, address(weth) < address(t), 1e35); // the vault's buy direction, to the limit
        vm.prank(a);
        router.swapPath(h);
        for (uint256 i = 0; i < 4; i++) {
            assertEq(
                uint256(_skipped(_mirror(_tx(), rWeth, remote, 1e17, 1e17))),
                uint256(MoochVault.SkipReason.MarketUnfillable)
            );
        }
        assertEq(_controls().failureStreak, 0);
        assertFalse(_controls().breakerTripped);
    }

    function test_b15_poolAtItsLimit_isAMarketSkipWhicheverSideTheTokenIsOn() public {
        _b15Limit(true);
    }

    function test_b15_poolAtItsLimit_isAMarketSkipWhicheverSideTheTokenIsOn_other() public {
        _b15Limit(false);
    }

    // ------------------------------------------------------------------ build 16: per-token caps, guards, ownership cancel

    function _tokenLim(uint256 tokenCap, uint16 tokenSlip) internal {
        MoochVault.Limits memory l = _lim();
        l.perTokenCap = tokenCap;
        l.perTokenMaxSlippageBps = tokenSlip;
        _setLim(l);
    }

    function test_b16_perTokenCap_clipsBelowThePerBaseCapAndThenBlocksWithItsOwnReason() public {
        _tokenLim(3e17, 0); // per-trade cap is 1e18, the per-token cap is tighter
        (, uint256 spent,, bool clipped) = _mirrored(_buy(1e18, 1e18));
        assertEq(spent, 3e17, "clipped to the per-token cap");
        assertTrue(clipped);
        assertEq(vault.costBasis(address(weth), address(tok)), 3e17);
        assertEq(uint256(_skipped(_buy(1e17, 1e17))), uint256(MoochVault.SkipReason.TokenCapExceeded));
        assertEq(vault.costBasis(address(weth), address(tok)), 3e17, "nothing more deployed into the token");
    }

    function test_b16_perTokenCap_zeroIsOffAndPerBaseBehaviorIsUnchanged() public {
        _tokenLim(0, 0);
        (, uint256 spent,, bool clipped) = _mirrored(_buy(5e18, 5e18));
        assertEq(spent, CAP, "the per-trade cap alone clips");
        assertTrue(clipped);
    }

    function test_b16_perTokenCap_composesWithThePerBaseClipsTheTighterBinds() public {
        // per-token 5e17 against exposure room 2e17: the exposure ceiling binds and reports its own reason
        MoochVault.Limits memory l = _lim();
        l.perTokenCap = 5e17;
        l.maxOpenExposure = 2e17;
        _setLim(l);
        (, uint256 spent,,) = _mirrored(_buy(1e18, 1e18));
        assertEq(spent, 2e17);
        assertEq(uint256(_skipped(_buy(1e17, 1e17))), uint256(MoochVault.SkipReason.ExposureExceeded));
        // per-token 5e17 against a per-trade cap of 1e17: the per-trade cap binds
        l.maxOpenExposure = 0;
        l.perTradeCap = 1e17;
        _setLim(l);
        (, spent,,) = _mirrored(_buy(1e18, 1e18));
        assertEq(spent, 1e17);
    }

    function test_b16_perTokenCap_isPerTokenNotShared() public {
        _tokenLim(3e17, 0);
        MockERC20 b = _tokenOnSide(18, true);
        address rB = makeAddr("rTokenB");
        _poolAt(b, rB, SQRT_1_1);
        _mirrored(_buy(1e18, 1e18)); // token A to its cap
        assertEq(uint256(_skipped(_buy(1e17, 1e17))), uint256(MoochVault.SkipReason.TokenCapExceeded));
        (, uint256 spent,,) = _mirrored(_mirror(_tx(), rWeth, rB, 1e18, 1e18)); // token B has its own room
        assertEq(spent, 3e17);
        // an exit of A frees A's room again
        _mirrored(_sell(1e18, 1e18));
        _mirrored(_buy(1e17, 1e17));
    }

    function test_b16_perTokenSlippage_tighterOneBindsLooserOneNeverLoosens() public {
        MoochVault.Limits memory l = _lim();
        l.maxSlippageBps = 300;
        l.exitSlippageBps = 500;
        l.perTokenMaxSlippageBps = 10; // tighter: a 1:1 fill (out about 0.997) cannot clear a 0.1% tolerance
        _setLim(l);
        assertEq(uint256(_skipped(_buy(1e17, 1e17))), uint256(MoochVault.SkipReason.GuardTripped));
        l.perTokenMaxSlippageBps = 0; // none: the per-base 3% applies
        _setLim(l);
        _mirrored(_buy(1e17, 1e17));
        // a looser per-token value (5%) does not loosen the per-base 3%: a leader 4% better than the pool still trips
        l.perTokenMaxSlippageBps = 500;
        _setLim(l);
        assertEq(uint256(_skipped(_buy(1e17, 104e15))), uint256(MoochVault.SkipReason.GuardTripped));
    }

    function test_b16_maxDrawdown_isBoundedToInt256Max() public {
        MoochVault.Limits memory l = _lim();
        l.maxDrawdown = uint256(type(int256).max);
        _setLim(l); // the bound itself is allowed and a buy works
        _mirrored(_buy(1e17, 1e17));
        l.maxDrawdown = uint256(type(int256).max) + 1;
        vm.startPrank(owner);
        vm.expectRevert(MoochVault.InvalidLimits.selector);
        vault.setLimits(rWeth, l);
        vm.expectRevert(MoochVault.InvalidLimits.selector);
        vault.configureBase(rWeth, address(weth), 18, l);
        vm.stopPrank();
        (,,,,,,,,,,, uint256 dd) = vault.limits(rWeth);
        assertEq(dd, uint256(type(int256).max), "the rejected value was not stored");
    }

    function test_b16_maxDrawdown_rejectedInTheConstructorToo() public {
        MoochVault.Limits memory l = _limits(CAP, 100);
        l.maxDrawdown = type(uint256).max;
        vm.expectRevert(MoochVault.InvalidLimits.selector);
        new MoochVaultAnyPool(IPayable(payable(proxy)), watcher, pm, owner, leader, address(weth), rWeth, 18, l);
    }

    function mulDivExt(uint256 a, uint256 b, uint256 d) external pure returns (uint256) {
        return FullMath.mulDiv(a, b, d);
    }

    function _pinExtreme(bool zeroForOne) internal {
        _mockExactSqrtPrice(pm, kPool, zeroForOne ? TickMath.MAX_SQRT_PRICE - 1 : TickMath.MIN_SQRT_PRICE + 1);
    }

    function _setInventory(uint256 v) internal {
        stdstore.target(address(vault))
            .sig("inventory(address,address)")
            .with_key(address(weth))
            .with_key(address(tok))
            .checked_write(v);
    }

    function test_b16_quote_anExitAtAnExtremePriceWithHugeInventoryIsASkipNotARevert() public {
        bool zfo = address(tok) < address(weth); // the exit sells tok
        // the arithmetic really is out of range: the old unguarded mulDiv would have reverted the whole callback
        vm.expectRevert();
        this.mulDivExt(1e40, zfo ? uint256(1) << 128 : uint256(1) << 192, zfo ? uint256(1) : uint256(1) << 64);
        _mirrored(_buy(1e17, 1e17));
        _setInventory(1e40);
        _pinExtreme(zfo);
        Vm.Log[] memory ev = _sell(1e18, 1e18); // no tracked position left after a full sale of it: exits all inventory
        assertEq(uint256(_skipped(ev)), uint256(MoochVault.SkipReason.MarketUnfillable));
        vm.clearMockedCalls();
    }

    function test_b16_quote_aBuyAtAnExtremePriceWithAHugeSpendIsASkipNotARevert() public {
        MoochVault.Limits memory l = _lim();
        l.perTradeCap = 1e40;
        _setLim(l);
        weth.mint(address(vault), 1e41);
        _pinExtreme(address(weth) < address(tok));
        assertEq(uint256(_skipped(_buy(1e40, 1e40))), uint256(MoochVault.SkipReason.MarketUnfillable));
        vm.clearMockedCalls();
        assertEq(_controls().failureStreak, 0);
    }

    function test_b16_exitLeaderFloor_aRatioThatDoesNotFitIsAnInvalidPayloadSkipNotARevert() public {
        _mirrored(_buy(1e18, 1e18));
        MoochVault.Limits memory l = _lim();
        l.exitLeaderFloorBps = 1000;
        _setLim(l);
        stdstore.target(address(vault)).sig("leaderPosition(address)").with_key(rTok).checked_write(uint256(0));
        // zero tracked position: the exit is the whole inventory (about 1e18); 1e18 * 2^256 / 1 does not fit
        assertEq(
            uint256(_skipped(_mirror(_tx(), rTok, rWeth, 1, type(uint256).max))),
            uint256(MoochVault.SkipReason.InvalidPayload)
        );
        assertGt(_inv(), 0);
    }

    function test_b16_ownership_aPendingTransferCanBeCancelled() public {
        address next = makeAddr("nextOwner");
        vm.prank(owner);
        vault.transferOwnership(next);
        vm.prank(stranger);
        vm.expectRevert(MoochVault.NotOwner.selector);
        vault.cancelOwnershipTransfer();
        vm.expectEmit(true, true, false, false, address(vault));
        emit MoochVault.OwnershipTransferCancelled(owner, next);
        vm.prank(owner);
        vault.cancelOwnershipTransfer();
        assertEq(vault.pendingOwner(), address(0));
        vm.prank(next);
        vm.expectRevert(MoochVault.NotPendingOwner.selector);
        vault.acceptOwnership();
        assertEq(vault.owner(), owner);
        // nothing pending: cancelling again is refused
        vm.prank(owner);
        vm.expectRevert(MoochVault.NotPendingOwner.selector);
        vault.cancelOwnershipTransfer();
        // and a fresh transfer still works
        vm.prank(owner);
        vault.transferOwnership(next);
        vm.prank(next);
        vault.acceptOwnership();
        assertEq(vault.owner(), next);
    }

    // ------------------------------------------------------------------ R7: the reference band on legs-detected buys

    /// @dev Mirror with the legs provenance, the only one the watcher now sends.
    function _legsBuy(uint256 base, uint256 tokens) internal returns (Vm.Log[] memory) {
        return _mirrorWithProvenance(_tx(), rWeth, rTok, base, tokens, PROVENANCE_LEGS);
    }

    function _legsSell(uint256 tokens, uint256 base) internal returns (Vm.Log[] memory) {
        return _mirrorWithProvenance(_tx(), rTok, rWeth, tokens, base, PROVENANCE_LEGS);
    }

    function _mirroredBuy(Vm.Log[] memory ev) internal pure returns (bool isBuy, uint256 spent, uint8 prov) {
        require(ev.length == 1 && ev[0].topics[0] == MIRRORED_SIG, "expected one Mirrored");
        (isBuy,, spent,,, prov) = abi.decode(ev[0].data, (bool, address, uint256, uint256, bool, uint8));
    }

    function test_r7_defaultBandsAreSetOnTheBaseAndEmitted() public {
        assertEq(vault.refBandBps(rWeth), vault.REF_BAND_DEFAULT_BPS());
        assertEq(
            vault.REF_BAND_DEFAULT_BPS(), 2_000, "20 percent, sized from divergence plus the leader's own price impact"
        );
        assertEq(vault.exitBandBps(rWeth), vault.EXIT_BAND_DEFAULT_BPS());
        assertEq(vault.EXIT_BAND_DEFAULT_BPS(), 2_000);
        assertEq(vault.MIN_EXIT_BAND_BPS(), 1_000);
        MoochVault fresh = new MoochVaultAnyPool(
            IPayable(payable(proxy)), watcher, pm, owner, leader, address(weth), rWeth, 18, _limits(CAP, 100)
        );
        assertEq(fresh.refBandBps(rWeth), 2_000, "the constructor's base gets the defaults");
        assertEq(fresh.exitBandBps(rWeth), 2_000);
        address rOtherBase = makeAddr("rOtherBase");
        MockERC20 other = _token("OTH", 18);
        vm.expectEmit(true, false, false, true, address(fresh));
        emit MoochVault.RefBandSet(rOtherBase, 2_000);
        vm.expectEmit(true, false, false, true, address(fresh));
        emit MoochVault.ExitBandSet(rOtherBase, 2_000);
        vm.prank(owner);
        fresh.configureBase(rOtherBase, address(other), 18, _limits(CAP, 100));
        // updating an existing base does not reset bands the owner chose
        vm.startPrank(owner);
        fresh.setRefBand(rOtherBase, 123);
        fresh.setExitBand(rOtherBase, 1_500);
        fresh.configureBase(rOtherBase, address(other), 18, _limits(CAP, 100));
        vm.stopPrank();
        assertEq(fresh.refBandBps(rOtherBase), 123);
        assertEq(fresh.exitBandBps(rOtherBase), 1_500);
    }

    function test_exitBand_setExitBand_isOwnerOnlyBoundedWithAFloorAndForKnownBasesOnly() public {
        vm.prank(stranger);
        vm.expectRevert(MoochVault.NotOwner.selector);
        vault.setExitBand(rWeth, 2_000);
        vm.startPrank(owner);
        vm.expectRevert(MoochVault.UnknownBase.selector);
        vault.setExitBand(rOther, 2_000);
        vm.expectRevert(MoochVault.InvalidLimits.selector);
        vault.setExitBand(rWeth, 999); // below the floor
        vm.expectRevert(MoochVault.InvalidLimits.selector);
        vault.setExitBand(rWeth, 5_001);
        vm.expectEmit(true, false, false, true, address(vault));
        emit MoochVault.ExitBandSet(rWeth, 1_000);
        vault.setExitBand(rWeth, 1_000); // the floor itself is accepted
        vault.setExitBand(rWeth, 5_000);
        vault.setExitBand(rWeth, 0); // off
        vm.stopPrank();
        assertEq(vault.exitBandBps(rWeth), 0);
    }

    function test_r7_setRefBand_isOwnerOnlyBoundedAndForKnownBasesOnly() public {
        vm.prank(stranger);
        vm.expectRevert(MoochVault.NotOwner.selector);
        vault.setRefBand(rWeth, 100);
        vm.startPrank(owner);
        vm.expectRevert(MoochVault.UnknownBase.selector);
        vault.setRefBand(rOther, 100);
        vm.expectRevert(MoochVault.InvalidLimits.selector);
        vault.setRefBand(rWeth, 5_001);
        vm.expectEmit(true, false, false, true, address(vault));
        emit MoochVault.RefBandSet(rWeth, 5_000);
        vault.setRefBand(rWeth, 5_000);
        vault.setRefBand(rWeth, 0);
        vm.stopPrank();
        assertEq(vault.refBandBps(rWeth), 0);
        assertEq(vault.MAX_REF_BAND_BPS(), 5_000);
    }

    function test_r7_aFillInsideTheBandIsMirroredAndRecordsTheLegsProvenance() public {
        (bool isBuy, uint256 spent, uint8 prov) = _mirroredBuy(_legsBuy(1e18, 1e18));
        assertTrue(isBuy);
        assertEq(spent, 1e18);
        assertEq(prov, PROVENANCE_LEGS);
    }

    function test_r7_aLegitimateCrossChainDivergenceInsideTheBandPasses() public {
        // measured divergence between a leader's pool and a vault's pool was at most about 1.5 percent: the leader got
        // 1.5 percent fewer tokens than this pool's spot quotes, with the live 3 percent buy tolerance
        vm.prank(owner);
        vault.setLimits(rWeth, _limits(CAP, 300));
        (bool isBuy,,) = _mirroredBuy(_legsBuy(1e18, 0.985e18));
        assertTrue(isBuy, "1.5 percent below spot is a normal price");
        (isBuy,,) = _mirroredBuy(_legsBuy(1e18, 1.015e18));
        assertTrue(isBuy, "and 1.5 percent above passes the band and the leader floor");
    }

    function test_r7_theBandEdgesAreExact() public {
        // The pool quotes exactly 1e18 for 1e18 at its spot and the band is set to +/- 5 percent. Each probe starts from
        // the same untouched pool (a snapshot), because a real buy moves the price a little.
        vm.prank(owner);
        vault.setRefBand(rWeth, 500);
        uint256 snap = vm.snapshotState();
        (bool isBuy,,) = _mirroredBuy(_legsBuy(1e18, 0.95e18));
        assertTrue(isBuy, "exactly on the lower edge is inside");
        vm.revertToState(snap);
        snap = vm.snapshotState();
        assertEq(uint256(_skipped(_legsBuy(1e18, 0.95e18 - 1))), uint256(MoochVault.SkipReason.RatioOutOfBand));
        vm.revertToState(snap);
        snap = vm.snapshotState();
        // the upper edge: inside the band, then the leader-ratio floor (not the band) refuses it as unreachable
        assertEq(uint256(_skipped(_legsBuy(1e18, 1.05e18))), uint256(MoochVault.SkipReason.GuardTripped));
        vm.revertToState(snap);
        assertEq(uint256(_skipped(_legsBuy(1e18, 1.05e18 + 1))), uint256(MoochVault.SkipReason.RatioOutOfBand));
    }

    function test_r7_aCraftedOffMarketRatioIsRejectedAndTouchesNothing() public {
        uint256 w0 = weth.balanceOf(address(vault));
        uint256 t0 = tok.balanceOf(address(vault));
        uint256 posBefore = vault.leaderPosition(rTok);
        // the leader "paid" 1 base for half a token, and for one fifth of a token, then for a hundred tokens
        assertEq(uint256(_skipped(_legsBuy(1e18, 0.5e18))), uint256(MoochVault.SkipReason.RatioOutOfBand));
        assertEq(uint256(_skipped(_legsBuy(1e18, 0.2e18))), uint256(MoochVault.SkipReason.RatioOutOfBand));
        assertEq(uint256(_skipped(_legsBuy(1e18, 100e18))), uint256(MoochVault.SkipReason.RatioOutOfBand));
        _unchanged(w0, t0, 0);
        assertEq(vault.leaderPosition(rTok), posBefore, "a band-rejected buy does not enter the tracked position");
        MoochVault.BuyControls memory c = vault.buyControls(rWeth);
        assertEq(c.failureStreak, 0, "a band skip is not a malfunction");
        assertFalse(c.breakerTripped);
        assertEq(c.windowSpent, 0);
        assertEq(c.currentExposure, 0);
    }

    function test_r7_aClippedBuyIsComparedPerUnitSpent_notAgainstTheLeadersWholeNotional() public {
        // the leader sold 3 base for 2.97 tokens; the cap clips the vault's spend to 1. The ratio (0.99) is market-like, so the
        // clipped buy passes. (Comparing the leader's whole output with the quote for the clipped spend would reject it.)
        (bool isBuy, uint256 spent,) = _mirroredBuy(_legsBuy(3e18, 2.97e18));
        assertTrue(isBuy);
        assertEq(spent, CAP, "clipped to the per-trade cap and still inside the band");
    }

    function test_r7_withTheBandOffTheSameCraftedBuyExecutes() public {
        // the residual stated plainly: with no band the only guards are the leader floor (lax for a low ratio) and the
        // 25 percent local floor
        vm.prank(owner);
        vault.setRefBand(rWeth, 0);
        (bool isBuy, uint256 spent,) = _mirroredBuy(_legsBuy(1e18, 0.5e18));
        assertTrue(isBuy);
        assertEq(spent, 1e18);
    }

    function test_exitBand_anExitInsideTheBandIsMirrored() public {
        _mirroredBuy(_legsBuy(1e18, 1e18));
        // the leader sold the whole tracked position at about 5 percent below the pool's spot: inside a 20 percent band
        uint256 pos = vault.leaderPosition(rTok);
        (bool isBuy,, uint8 prov) = _mirroredBuy(_legsSell(pos, (pos * 95) / 100));
        assertFalse(isBuy);
        assertEq(prov, PROVENANCE_LEGS);
        assertEq(vault.inventory(address(weth), address(tok)), 0);
    }

    function test_exitBand_aPhantomExitFarFromTheSpotIsSkippedAndNotCountedAsAFailure() public {
        _mirroredBuy(_legsBuy(1e18, 1e18));
        uint256 inv = vault.inventory(address(weth), address(tok));
        uint256 pos = vault.leaderPosition(rTok);
        // an off-market sale: the leader "sold" the whole position for 5 percent of its value
        assertEq(uint256(_skipped(_legsSell(pos, pos / 20))), uint256(MoochVault.SkipReason.RatioOutOfBand));
        assertEq(vault.inventory(address(weth), address(tok)), inv, "nothing was sold");
        MoochVault.BuyControls memory c = vault.buyControls(rWeth);
        assertEq(c.failureStreak, 0, "a band skip is not a malfunction");
        assertFalse(c.breakerTripped);
        // and the same sale far ABOVE the spot is also out of band (two-sided)
        _buy(0.5e18, 0.5e18);
        pos = vault.leaderPosition(rTok);
        assertEq(uint256(_skipped(_legsSell(pos / 2, pos * 3))), uint256(MoochVault.SkipReason.RatioOutOfBand));
    }

    function test_exitBand_theEdgesAreWhereTheBandSays() public {
        _mirroredBuy(_legsBuy(1e18, 1e18));
        vm.prank(owner);
        vault.setExitBand(rWeth, 1_000); // 10 percent
        // the buy moved the pool a hair, so probe half a percent either side of each edge instead of the exact wei
        uint256 pos = vault.leaderPosition(rTok);
        uint256 snap = vm.snapshotState();
        (bool isBuy,,) = _mirroredBuy(_legsSell(pos, (pos * 905) / 1000)); // 9.5 percent below spot: inside
        assertFalse(isBuy);
        vm.revertToState(snap);
        snap = vm.snapshotState();
        assertEq(uint256(_skipped(_legsSell(pos, (pos * 895) / 1000))), uint256(MoochVault.SkipReason.RatioOutOfBand));
        vm.revertToState(snap);
        snap = vm.snapshotState();
        // the upper edge: 9.5 percent above is inside the band (the optional leader floor is off, so the exit executes)
        (isBuy,,) = _mirroredBuy(_legsSell(pos, (pos * 1095) / 1000));
        assertFalse(isBuy);
        vm.revertToState(snap);
        assertEq(uint256(_skipped(_legsSell(pos, (pos * 1105) / 1000))), uint256(MoochVault.SkipReason.RatioOutOfBand));
    }

    function test_exitBand_aLeaderSaleLargerThanTheVaultsHoldingIsComparedPerUnit() public {
        _mirroredBuy(_legsBuy(1e18, 1e18));
        // the leader sold 4 tokens (more than the vault holds) at the pool's price: per unit it is at the spot, so the exit
        // (clamped to the vault's whole inventory) passes the band. Comparing the leader's whole output with the quote for
        // the smaller amount actually sold would block it.
        (bool isBuy,,) = _mirroredBuy(_legsSell(4e18, 3.99e18));
        assertFalse(isBuy);
        assertEq(vault.inventory(address(weth), address(tok)), 0);
    }

    function test_exitBand_off_lettheSamePhantomExitThrough() public {
        _mirroredBuy(_legsBuy(1e18, 1e18));
        vm.prank(owner);
        vault.setExitBand(rWeth, 0);
        uint256 pos = vault.leaderPosition(rTok);
        (bool isBuy,,) = _mirroredBuy(_legsSell(pos, pos / 20));
        assertFalse(isBuy, "with the band off the exit completes at the local price, as before");
        assertEq(vault.inventory(address(weth), address(tok)), 0);
    }

    function test_exitBand_aBlockedExitStillDecrementsThePosition_andTheNextSaleSellsEverything() public {
        _mirroredBuy(_legsBuy(1e18, 1e18));
        uint256 inv = vault.inventory(address(weth), address(tok));
        uint256 pos = vault.leaderPosition(rTok);
        // a full exit during a dislocation: blocked, but the leader really sold, so the position goes to zero
        assertEq(uint256(_skipped(_legsSell(pos, pos / 20))), uint256(MoochVault.SkipReason.RatioOutOfBand));
        assertEq(vault.leaderPosition(rTok), 0, "the position still counts the leader's sale: the safe direction");
        assertEq(vault.inventory(address(weth), address(tok)), inv, "the vault still holds the inventory");
        // the existing zero-position branch: the next leader sale of the token, however small, sells the whole inventory
        (bool isBuy,,) = _mirroredBuy(_legsSell(1e12, 1e12));
        assertFalse(isBuy);
        assertEq(vault.inventory(address(weth), address(tok)), 0, "the retry sold everything that remained");
    }

    function test_exitBand_ownerCanAlwaysRecoverABlockedPositionWithWithdraw() public {
        _mirroredBuy(_legsBuy(1e18, 1e18));
        uint256 inv = vault.inventory(address(weth), address(tok));
        uint256 pos = vault.leaderPosition(rTok);
        assertEq(uint256(_skipped(_legsSell(pos, pos / 20))), uint256(MoochVault.SkipReason.RatioOutOfBand));
        // the leader has left entirely: there is no later sale. The owner takes the tokens out at any time, at any price.
        uint256 before_ = tok.balanceOf(owner);
        vm.prank(owner);
        vault.withdraw(address(tok), inv);
        assertEq(tok.balanceOf(owner) - before_, inv);
        assertEq(vault.inventory(address(weth), address(tok)), 0);
    }

    function test_exitBand_doesNotApplyToTheRetiredProvenance_butAnUnknownOneGetsIt() public {
        _mirroredBuy(_legsBuy(1e18, 1e18));
        uint256 pos = vault.leaderPosition(rTok);
        uint256 snap = vm.snapshotState();
        // the retired value is exempt: an absurd exit executes
        (bool isBuy,, uint8 prov) =
            _mirroredBuy(_mirrorWithProvenance(_tx(), rTok, rWeth, pos, pos / 20, PROVENANCE_DIRECT));
        assertFalse(isBuy);
        assertEq(prov, PROVENANCE_DIRECT);
        vm.revertToState(snap);
        // unknown values (0, 3, 255) are the weakest evidence: the band applies and nothing reverts
        uint8[3] memory unknown = [uint8(0), 3, 255];
        for (uint256 k = 0; k < 3; k++) {
            snap = vm.snapshotState();
            assertEq(
                uint256(_skipped(_mirrorWithProvenance(_tx(), rTok, rWeth, pos, pos / 20, unknown[k]))),
                uint256(MoochVault.SkipReason.RatioOutOfBand)
            );
            vm.revertToState(snap);
        }
    }

    function test_r7_aBlockedBuyNeverTouchesThePosition_noPositionEvent() public {
        _mirroredBuy(_legsBuy(1e18, 1e18));
        uint256 posBefore = vault.leaderPosition(rTok);
        vm.recordLogs();
        vm.prank(proxy);
        vault.mirror(watcher, _tx(), leader, rWeth, rTok, 1e18, 0.1e18, PROVENANCE_LEGS);
        (,, uint256 n) = _positionEvent(_vaultEvents(vm.getRecordedLogs()));
        assertEq(n, 0, "classified before anything is recorded: no event, so nothing to correct");
        assertEq(vault.leaderPosition(rTok), posBefore);
    }

    function test_r7_aBlockedBuyDoesNotLeaveALaterExitUndersized() public {
        _mirroredBuy(_legsBuy(1e18, 1e18)); // a real mirrored buy: tracked position 1e18, inventory about 1e18
        // an absurd buy is rejected and (with the undo) leaves the position at 1e18; without it the position would be 101e18
        assertEq(uint256(_skipped(_legsBuy(1e18, 100e18))), uint256(MoochVault.SkipReason.RatioOutOfBand));
        uint256 inv = vault.inventory(address(weth), address(tok));
        // the leader then really sells half of what it holds
        _mirroredBuy(_legsSell(0.5e18, 0.5e18));
        uint256 sold = inv - vault.inventory(address(weth), address(tok));
        assertApproxEqRel(sold, inv / 2, 0.01e18, "the vault sold half of its inventory, not one percent");
    }

    function test_r7_doesNotApplyToTheRetiredDirectProvenance() public {
        (bool isBuy,, uint8 prov) =
            _mirroredBuy(_mirrorWithProvenance(_tx(), rWeth, rTok, 1e18, 0.5e18, PROVENANCE_DIRECT));
        assertTrue(isBuy, "the band is for legs-detected payloads only");
        assertEq(prov, PROVENANCE_DIRECT);
    }

    function test_r7_aWiderBandLetsAWiderRatioThrough() public {
        vm.prank(owner);
        vault.setRefBand(rWeth, 3_000);
        (bool isBuy,,) = _mirroredBuy(_legsBuy(1e18, 0.75e18));
        assertTrue(isBuy, "25 percent below passes a 30 percent band");
        assertEq(uint256(_skipped(_legsBuy(1e18, 0.69e18))), uint256(MoochVault.SkipReason.RatioOutOfBand));
    }

    // ------------------------------------------------------------------ vault pass: classify first

    /// @dev The reproduction from REPORT-verification.md. Before the fix the vault kept 99.9 percent of its holding.
    function test_regression_aPhantomDeliveredWhileFrozenDoesNotUndersizeTheLeadersFullExit() public {
        _mirroredBuy(_legsBuy(1e17, 99e15));
        vm.prank(owner);
        vault.setEnabled(false);
        assertEq(
            uint256(_skipped(_legsBuy(1e17, 100e18))), // about 1000 times off the pool's spot
            uint256(MoochVault.SkipReason.RatioOutOfBand),
            "classified before the freeze is looked at"
        );
        vm.prank(owner);
        vault.setEnabled(true);
        assertEq(_pos(), 99e15, "the phantom never entered the position");
        _mirroredBuy(_legsSell(99e15, 98e15)); // the leader sells its whole real position
        assertEq(_inv(), 0, "so the vault sells everything it holds");
    }

    /// @dev One gate: an out-of-band buy is `RatioOutOfBand` and untracked; an in-band buy is tracked and then stopped by
    ///      the gate; neither moves a token.
    function _checkGate(MoochVault.SkipReason gate) internal {
        uint256 pos = _pos();
        uint256 wethBefore = weth.balanceOf(address(vault));
        uint256 tokBefore = tok.balanceOf(address(vault));
        uint256 invBefore = _inv();

        uint256[2] memory offMarket = [uint256(100e18), 1e15]; // far above and far below the spot
        for (uint256 i = 0; i < 2; i++) {
            vm.recordLogs();
            vm.prank(proxy);
            vault.mirror(watcher, _tx(), leader, rWeth, rTok, 1e17, offMarket[i], PROVENANCE_LEGS);
            Vm.Log[] memory all = vm.getRecordedLogs();
            (,, uint256 events) = _positionEvent(_vaultEvents(all));
            assertEq(events, 0, "no position event for an out-of-band buy");
            uint256 outcomes;
            for (uint256 k = 0; k < all.length; k++) {
                if (_isOutcome(all[k])) {
                    outcomes++;
                    assertEq(uint256(all[k].topics[2]), uint256(MoochVault.SkipReason.RatioOutOfBand));
                }
            }
            assertEq(outcomes, 1);
            assertEq(_pos(), pos, "an out-of-band buy never advances the position");
        }

        assertEq(uint256(_skipped(_legsBuy(1e17, 1e17))), uint256(gate), "the in-band buy reaches the gate");
        assertEq(_pos(), pos + 1e17, "and is tracked");
        _unchanged(wethBefore, tokBefore, invBefore);
    }

    function _oneRealBuy() internal {
        _mirroredBuy(_legsBuy(5e17, 5e17));
    }

    function test_classify_underTheFreeze() public {
        _oneRealBuy();
        vm.prank(owner);
        vault.setEnabled(false);
        _checkGate(MoochVault.SkipReason.Disabled);
    }

    function test_classify_underExitOnly() public {
        _oneRealBuy();
        vm.prank(owner);
        vault.setExitOnly(true);
        _checkGate(MoochVault.SkipReason.ExitOnly);
    }

    function test_classify_underALatchedBreaker() public {
        _gatedState(true);
        _checkGate(MoochVault.SkipReason.BreakerTripped);
    }

    function test_classify_underALatchedDrawdownHalt() public {
        _gatedState(false);
        _checkGate(MoochVault.SkipReason.DrawdownTripped);
    }

    function test_classify_underInsufficientFunds() public {
        _oneRealBuy();
        uint256 all = weth.balanceOf(address(vault));
        vm.prank(owner);
        vault.withdraw(address(weth), all);
        _checkGate(MoochVault.SkipReason.InsufficientFunds);
    }

    function test_classify_underTheExposureCeiling() public {
        _oneRealBuy();
        MoochVault.Limits memory l = _lim();
        l.maxOpenExposure = _total();
        _setLim(l);
        _checkGate(MoochVault.SkipReason.ExposureExceeded);
    }

    function test_classify_underThePerTokenCap() public {
        _oneRealBuy();
        _tokenLim(_cb(), 0);
        _checkGate(MoochVault.SkipReason.TokenCapExceeded);
    }

    function test_classify_underTheWindowCap() public {
        MoochVault.Limits memory l = _lim();
        l.rollingWindow = 1000;
        l.rollingWindowBuyCap = 5e17;
        _setLim(l);
        vm.warp(5000);
        _oneRealBuy();
        _checkGate(MoochVault.SkipReason.WindowCapExceeded);
    }

    function test_classify_underTheMinimumBuySize() public {
        _oneRealBuy();
        MoochVault.Limits memory l = _lim();
        l.minBuySize = 5e17;
        _setLim(l);
        _checkGate(MoochVault.SkipReason.BelowMinBuy);
    }

    function test_classify_judgesTheLeadersWholeFillNotTheClippedSpend() public {
        // the leader's notional is 10x the vault's cap: the ratio is what is judged, and it is on market
        (bool isBuy, uint256 spent,) = _mirroredBuy(_legsBuy(10e18, 10e18));
        assertTrue(isBuy);
        assertEq(spent, 1e18);
        assertEq(_pos(), 10e18);
    }

    /// @dev At a 1:1 price a quote in the wrong direction looks the same, so judge at 4:1. Frozen, so nothing swaps.
    function test_classify_quotesInTheDirectionOfTheBuy_atAPriceFarFromParity() public {
        vm.prank(owner);
        vault.setEnabled(false);
        _mockExactSqrtPrice(pm, kPool, SQRT_1_1 * 2); // currency1 per currency0 is 4
        bool baseIsToken0 = address(weth) < address(tok);
        uint256 onMarket = baseIsToken0 ? 4e17 : 25e15; // tokens for 1e17 base
        uint256 inverted = baseIsToken0 ? 25e15 : 4e17;
        assertEq(uint256(_skipped(_legsBuy(1e17, inverted))), uint256(MoochVault.SkipReason.RatioOutOfBand));
        assertEq(_pos(), 0);
        assertEq(uint256(_skipped(_legsBuy(1e17, onMarket))), uint256(MoochVault.SkipReason.Disabled));
        assertEq(_pos(), onMarket);
    }

    function test_classify_aTokenWithNoConfiguredPoolIsNeverTracked() public {
        // never configured
        assertEq(
            uint256(_skipped(_mirrorWithProvenance(_tx(), rWeth, rOther, 1e17, 1e17, PROVENANCE_LEGS))),
            uint256(MoochVault.SkipReason.UnsupportedToken)
        );
        assertEq(vault.leaderPosition(rOther), 0);
        // a token with a pool against one base only, bought with another base
        _addUsdcBase();
        vm.prank(owner);
        vault.removePool(rTok, rUsdc);
        assertEq(
            uint256(_skipped(_mirrorWithProvenance(_tx(), rUsdc, rTok, 1e6, 1e17, PROVENANCE_LEGS))),
            uint256(MoochVault.SkipReason.UnsupportedToken)
        );
        assertEq(_pos(), 0, "no pool against the base the leader paid with");
        // the token removed altogether
        vm.prank(owner);
        vault.removeToken(rTok);
        assertEq(uint256(_skipped(_legsBuy(1e17, 1e17))), uint256(MoochVault.SkipReason.UnsupportedToken));
        assertEq(_pos(), 0);
        // while frozen the reported reason is the freeze, and still nothing is tracked
        vm.prank(owner);
        vault.setEnabled(false);
        assertEq(uint256(_skipped(_legsBuy(1e17, 1e17))), uint256(MoochVault.SkipReason.Disabled));
        assertEq(_pos(), 0);
    }

    function test_classify_anInactivePoolIsNotTrackedEvenWithTheTokenActive() public {
        vm.prank(owner);
        vault.removePool(rTok, rWeth);
        assertEq(uint256(_skipped(_legsBuy(1e17, 1e17))), uint256(MoochVault.SkipReason.UnsupportedToken));
        assertEq(_pos(), 0);
    }

    function test_classify_aSellStillLowersThePositionWithoutAPool() public {
        _mirroredBuy(_legsBuy(1e18, 1e18));
        vm.prank(owner);
        vault.removePool(rTok, rWeth);
        assertEq(uint256(_skipped(_legsSell(4e17, 4e17))), uint256(MoochVault.SkipReason.UnsupportedToken));
        assertEq(_pos(), 6e17, "the leader did sell: not lowering it would over-count once the pool is back");
    }

    function test_classify_anUnrepresentableQuoteIsReportedAndNotTracked_evenWhileFrozen() public {
        vm.prank(owner);
        vault.setEnabled(false);
        _mockExactSqrtPrice(pm, kPool, address(weth) < address(tok) ? type(uint160).max : uint160(1));
        assertEq(uint256(_skipped(_legsBuy(type(uint128).max, 1e18))), uint256(MoochVault.SkipReason.MarketUnfillable));
        assertEq(_pos(), 0, "a fill that cannot be judged is not tracked");
    }

    function test_classify_anUnreadablePriceIsReportedAndNotTracked() public {
        vm.prank(owner);
        vault.setExitOnly(true);
        _mockExactSqrtPrice(pm, kPool, 0);
        assertEq(uint256(_skipped(_legsBuy(1e17, 1e17))), uint256(MoochVault.SkipReason.SwapFailed));
        assertEq(_pos(), 0);
    }

    function test_classify_bandOffOrExemptProvenanceIsTrackedWithoutAQuote() public {
        vm.prank(owner);
        vault.setEnabled(false);
        _mockExactSqrtPrice(pm, kPool, 0); // no price can be read
        _skipped(_mirrorWithProvenance(_tx(), rWeth, rTok, 1e17, 5e18, PROVENANCE_DIRECT));
        assertEq(_pos(), 5e18, "exempt provenance");
        vm.prank(owner);
        vault.setRefBand(rWeth, 0);
        _skipped(_legsBuy(1e17, 7e18));
        assertEq(_pos(), 12e18, "band off");
    }

    function test_classify_anUnknownProvenanceIsClassified() public {
        vm.prank(owner);
        vault.setEnabled(false);
        assertEq(
            uint256(_skipped(_mirrorWithProvenance(_tx(), rWeth, rTok, 1e17, 100e18, 77))),
            uint256(MoochVault.SkipReason.RatioOutOfBand)
        );
        assertEq(_pos(), 0);
    }

    function test_classify_aRejectedBuyIsStillConsumed() public {
        bytes32 h = _tx();
        _skipped(_mirrorWithProvenance(h, rWeth, rTok, 1e17, 100e18, PROVENANCE_LEGS));
        assertTrue(vault.processed(h));
        assertEq(
            uint256(_skipped(_mirrorWithProvenance(h, rWeth, rTok, 1e17, 1e17, PROVENANCE_LEGS))),
            uint256(MoochVault.SkipReason.Duplicate)
        );
        assertEq(_pos(), 0);
    }

    // ------------------------------------------------------------------ vault pass: exit-only

    function test_exitOnly_isOffByDefault_ownerOnly_andAnnounced() public {
        assertFalse(vault.exitOnly());
        vm.prank(stranger);
        vm.expectRevert(MoochVault.NotOwner.selector);
        vault.setExitOnly(true);
        vm.expectEmit(address(vault));
        emit MoochVault.ExitOnlyChanged(true);
        vm.prank(owner);
        vault.setExitOnly(true);
        assertTrue(vault.exitOnly());
        vm.prank(owner);
        vault.setExitOnly(false);
        assertFalse(vault.exitOnly());
        _mirroredBuy(_legsBuy(1e17, 1e17)); // buys again
    }

    function test_exitOnly_sharesTheSlotWithTheFreezeFlag() public {
        vm.prank(owner);
        vault.setExitOnly(true);
        uint256 word = uint256(vm.load(address(vault), bytes32(uint256(1))));
        assertEq((word >> 160) & 0xff, 1, "enabled");
        assertEq((word >> 168) & 0xff, 1, "exitOnly");
        assertEq(uint256(MoochVault.SkipReason.ExitOnly), 20, "appended: earlier values are unchanged");
        assertEq(uint256(MoochVault.SkipReason.RatioOutOfBand), 19);
        assertEq(vault.VERSION(), 2);
    }

    function test_exitOnly_skippedBuysAreTrackedSoTheLaterExitIsProportional() public {
        _mirroredBuy(_legsBuy(5e17, 5e17));
        uint256 held = _inv();
        vm.prank(owner);
        vault.setExitOnly(true);
        assertEq(uint256(_skipped(_legsBuy(5e17, 5e17))), uint256(MoochVault.SkipReason.ExitOnly));
        assertEq(_pos(), 1e18);
        // the leader sells half of everything, the half the vault never bought included: the vault sells half of its own
        (bool isBuy, uint256 sold,) = _mirroredBuy(_legsSell(5e17, 5e17));
        assertFalse(isBuy, "exits work in exit-only mode");
        assertEq(sold, held / 2);
        assertEq(_pos(), 5e17);
    }

    function test_exitOnly_withdrawWorks() public {
        _mirroredBuy(_legsBuy(5e17, 5e17));
        vm.startPrank(owner);
        vault.setExitOnly(true);
        vault.withdraw(address(tok), _inv());
        vault.withdraw(address(weth), weth.balanceOf(address(vault)));
        vm.stopPrank();
        assertEq(_inv(), 0);
        assertEq(tok.balanceOf(address(vault)), 0);
    }

    function test_exitOnly_theFreezeTakesPrecedence() public {
        _mirroredBuy(_legsBuy(5e17, 5e17));
        vm.startPrank(owner);
        vault.setExitOnly(true);
        vault.setEnabled(false);
        vm.stopPrank();
        uint256 inv = _inv();
        assertEq(uint256(_skipped(_legsBuy(1e17, 1e17))), uint256(MoochVault.SkipReason.Disabled));
        assertEq(uint256(_skipped(_legsSell(1e17, 1e17))), uint256(MoochVault.SkipReason.Disabled), "exits too");
        assertEq(_inv(), inv);
    }

    function test_exitOnly_comesAfterThePayloadGates() public {
        vm.prank(owner);
        vault.setExitOnly(true);
        assertEq(
            uint256(_skipped(_mirrorWithProvenance(_tx(), rWeth, rOther, 1e17, 1e17, PROVENANCE_LEGS))),
            uint256(MoochVault.SkipReason.UnsupportedToken)
        );
        assertEq(uint256(_skipped(_legsBuy(0, 1e17))), uint256(MoochVault.SkipReason.InvalidPayload));
    }

    function test_exitOnly_evaluatesAndLatchesNothing() public {
        MoochVault.Limits memory l = _lim();
        l.maxDrawdown = 1;
        l.rollingWindow = 1000;
        l.rollingWindowBuyCap = 2e18;
        _setLim(l);
        vm.warp(5000);
        _mirrored(_buy(1e18, 1e18));
        _mirrored(_sell(1e18 / 4, 1e18 / 4)); // a realized loss: the drawdown condition now holds, not yet latched
        assertFalse(_controls().drawdownTripped);
        uint64 windowStart = _controls().windowStart;
        vm.warp(9000);
        vm.prank(owner);
        vault.setExitOnly(true);
        assertEq(uint256(_skipped(_legsBuy(1e17, 1e17))), uint256(MoochVault.SkipReason.ExitOnly));
        assertFalse(_controls().drawdownTripped, "no latch set by a buy the mode refused");
        assertEq(_controls().windowStart, windowStart, "the window is not restarted");
    }

    // ------------------------------------------------------------------ vault pass: health

    function test_health_reportsEverythingInOneRead() public {
        vm.deal(address(vault), 3e15);
        MoochVault.Limits memory l = _lim();
        l.failureStreakThreshold = 2;
        _setLim(l);
        _mirrored(_buy(5e17, 5e17));
        _failingBuy();
        MoochVault.Health memory h = vault.health(rWeth);
        assertEq(h.ethBalance, 3e15);
        assertTrue(h.enabled);
        assertFalse(h.exitOnly);
        assertEq(h.controls.currentExposure, _total());
        assertGt(h.controls.currentExposure, 0);
        assertEq(h.controls.failureStreak, 1);
        assertFalse(h.controls.breakerTripped);
        assertFalse(h.controls.drawdownTripped);
        assertEq(keccak256(abi.encode(h.controls)), keccak256(abi.encode(vault.buyControls(rWeth))));
        _failingBuy();
        vm.startPrank(owner);
        vault.setExitOnly(true);
        vault.setEnabled(false);
        vault.setEthLowThreshold(1 ether);
        vm.stopPrank();
        h = vault.health(rWeth);
        assertTrue(h.controls.breakerTripped);
        assertEq(h.controls.failureStreak, 2);
        assertFalse(h.enabled);
        assertTrue(h.exitOnly);
        assertEq(h.ethLowThreshold, 1 ether);
        assertTrue(h.ethLow);
    }

    function test_health_showsTheDrawdownLatch() public {
        _gatedState(false);
        assertTrue(vault.health(rWeth).controls.drawdownTripped);
    }

    function test_health_ethLowIsComputedNow() public {
        vm.deal(address(vault), 2 ether);
        vm.prank(owner);
        vault.setEthLowThreshold(1 ether);
        assertFalse(vault.health(rWeth).ethLow);
        vm.deal(address(vault), 1 ether);
        assertFalse(vault.health(rWeth).ethLow, "at the threshold is not low");
        vm.deal(address(vault), 1 ether - 1);
        assertTrue(vault.health(rWeth).ethLow, "even though no callback has observed it yet");
        assertFalse(vault.ethLowSignalled());
        vm.prank(owner);
        vault.setEthLowThreshold(0);
        vm.deal(address(vault), 0);
        assertFalse(vault.health(rWeth).ethLow, "off");
    }

    function test_health_proxyDebt_knownOnlyWhenTheProxyAnswers() public {
        // the test proxy is a plain address: nothing to read, and the view must not revert
        MoochVault.Health memory h = vault.health(rWeth);
        assertFalse(h.proxyDebtKnown);
        assertEq(h.proxyDebt, 0);
        // a proxy that reverts
        vm.mockCallRevert(proxy, abi.encodeWithSelector(IPayable.debt.selector), "no");
        assertFalse(vault.health(rWeth).proxyDebtKnown);
        vm.clearMockedCalls();
        _mockProxy().setDebt(address(vault), 123);
        h = vault.health(rWeth);
        assertTrue(h.proxyDebtKnown);
        assertEq(h.proxyDebt, 123);
        // a short answer is not a debt figure
        vm.mockCall(proxy, abi.encodeWithSelector(IPayable.debt.selector), hex"01");
        assertFalse(vault.health(rWeth).proxyDebtKnown);
    }

    function test_health_anUnknownBaseReadsAsEmptyControls() public view {
        MoochVault.Health memory h = vault.health(rOther);
        assertEq(h.controls.currentExposure, 0);
        assertTrue(h.enabled);
    }

    // ------------------------------------------------------------------ vault pass: low-ETH signal

    function _ethLowEvents(Vm.Log[] memory all) internal view returns (uint256 n, uint256 bal, uint256 threshold) {
        for (uint256 i = 0; i < all.length; i++) {
            if (all[i].emitter == address(vault) && all[i].topics[0] == MoochVault.EthLow.selector) {
                n++;
                (bal, threshold) = abi.decode(all[i].data, (uint256, uint256));
            }
        }
    }

    /// @dev One delivery (an unsupported token, so nothing trades), counting `EthLow`.
    function _tick() internal returns (uint256 n, uint256 bal, uint256 threshold) {
        vm.recordLogs();
        vm.prank(proxy);
        vault.mirror(watcher, _tx(), leader, rWeth, rOther, 1e17, 1e17, PROVENANCE_LEGS);
        return _ethLowEvents(vm.getRecordedLogs());
    }

    function _setThreshold(uint128 t) internal returns (uint256 n) {
        vm.recordLogs();
        vm.prank(owner);
        vault.setEthLowThreshold(t);
        (n,,) = _ethLowEvents(vm.getRecordedLogs());
    }

    function test_ethLow_isOffByDefault() public {
        assertEq(vault.ethLowThreshold(), 0);
        vm.deal(address(vault), 0);
        (uint256 n,,) = _tick();
        assertEq(n, 0);
    }

    function test_ethLow_ownerOnly_andSettingItBelowTheBalanceSignalsAtOnce() public {
        vm.prank(stranger);
        vm.expectRevert(MoochVault.NotOwner.selector);
        vault.setEthLowThreshold(1);
        vm.deal(address(vault), 5);
        vm.expectEmit(address(vault));
        emit MoochVault.EthLowThresholdSet(4);
        vm.prank(owner);
        vault.setEthLowThreshold(4);
        assertFalse(vault.ethLowSignalled());
        assertEq(_setThreshold(6), 1);
        assertTrue(vault.ethLowSignalled());
        assertEq(_setThreshold(7), 1, "a new threshold re-arms: it is a new crossing");
        assertEq(_setThreshold(0), 0);
        assertFalse(vault.ethLowSignalled());
    }

    function test_ethLow_oneEventPerDownwardCrossing_rearmedByATopUp() public {
        vm.deal(address(vault), 2 ether);
        assertEq(_setThreshold(1 ether), 0);
        (uint256 n,,) = _tick();
        assertEq(n, 0);
        // the proxy collects gas for that callback: below the threshold, seen by the next one
        vm.prank(proxy);
        vault.pay(1 ether + 1);
        uint256 bal;
        uint256 threshold;
        (n, bal, threshold) = _tick();
        assertEq(n, 1);
        assertEq(bal, 1 ether - 1);
        assertEq(threshold, 1 ether);
        (n,,) = _tick();
        assertEq(n, 0, "only once per dip");
        // topped back up to exactly the threshold (a plain transfer, as from a wallet): re-armed by the next observation
        vm.deal(stranger, 1);
        vm.prank(stranger);
        payable(address(vault)).transfer(1);
        (n,,) = _tick();
        assertEq(n, 0);
        assertFalse(vault.ethLowSignalled(), "at the threshold re-arms");
        vm.prank(proxy);
        vault.pay(1);
        (n,,) = _tick();
        assertEq(n, 1, "the second dip signals again");
    }

    function test_ethLow_everyDeliveryObserves_duplicatesAndFrozenIncluded() public {
        vm.deal(address(vault), 2);
        _setThreshold(2);
        bytes32 h = _tx();
        _mirror(h, rWeth, rOther, 1e17, 1e17);
        vm.prank(proxy);
        vault.pay(1);
        vm.recordLogs();
        _mirrorNoRecord(h);
        (uint256 n,,) = _ethLowEvents(vm.getRecordedLogs());
        assertEq(n, 1, "a duplicate delivery");
        vm.deal(address(vault), 2);
        vm.prank(owner);
        vault.setEnabled(false);
        _tick();
        vm.prank(proxy);
        vault.pay(1);
        (n,,) = _tick();
        assertEq(n, 1, "a frozen vault still pays for callbacks");
    }

    function _mirrorNoRecord(bytes32 h) internal {
        vm.prank(proxy);
        vault.mirror(watcher, h, leader, rWeth, rOther, 1e17, 1e17, PROV);
    }

    function test_ethLow_anEthWithdrawalSignalsAndSeesAnUnobservedTopUp() public {
        vm.deal(address(vault), 10);
        _setThreshold(5);
        vm.recordLogs();
        vm.prank(owner);
        vault.withdraw(address(0), 6);
        (uint256 n,,) = _ethLowEvents(vm.getRecordedLogs());
        assertEq(n, 1, "crossed by the withdrawal itself");
        vm.deal(address(vault), 10); // topped up, no callback in between
        vm.recordLogs();
        vm.prank(owner);
        vault.withdraw(address(0), 6);
        (n,,) = _ethLowEvents(vm.getRecordedLogs());
        assertEq(n, 1, "re-armed before the transfer, then signalled again");
    }

    // ------------------------------------------------------------------ vault pass: coverDebt

    function _mockProxy() internal returns (MockCallbackProxy) {
        vm.etch(proxy, address(new MockCallbackProxy()).code);
        return MockCallbackProxy(payable(proxy));
    }

    function test_coverDebt_anyoneCanClearItAndExactlyTheDebtLeaves() public {
        MockCallbackProxy p = _mockProxy();
        vm.deal(address(vault), 1 ether);
        p.setDebt(address(vault), 3e17);
        vm.prank(stranger);
        vault.coverDebt();
        assertEq(p.debt(address(vault)), 0);
        assertEq(address(vault).balance, 7e17);
        assertEq(proxy.balance, 3e17);
        assertEq(stranger.balance, 0);
    }

    function test_coverDebt_aStrangerCanFundAndClearInOneCall_theExcessStaysInTheVault() public {
        MockCallbackProxy p = _mockProxy();
        vm.deal(address(vault), 0);
        p.setDebt(address(vault), 5);
        vm.expectRevert(abi.encodeWithSelector(AbstractPayer.InsufficientFunds.selector, 5, 4));
        vm.deal(stranger, 100);
        vm.prank(stranger);
        vault.coverDebt{value: 4}();
        assertEq(stranger.balance, 100, "a call that cannot cover the debt reverts whole");
        vm.prank(stranger);
        vault.coverDebt{value: 8}();
        assertEq(p.debt(address(vault)), 0, "never stuck in debt");
        assertEq(address(vault).balance, 3);
        assertEq(proxy.balance, 5);
    }

    function test_coverDebt_revertsWhenTheBalanceIsShort_andSucceedsAfterAPlainTopUp() public {
        MockCallbackProxy p = _mockProxy();
        vm.deal(address(vault), 1);
        p.setDebt(address(vault), 2);
        vm.expectRevert(abi.encodeWithSelector(AbstractPayer.InsufficientFunds.selector, 2, 1));
        vault.coverDebt();
        vm.deal(address(vault), 2);
        vault.coverDebt();
        assertEq(p.debt(address(vault)), 0);
    }

    function test_coverDebt_withNoDebtMovesNothing_evenWhileFrozen() public {
        _mockProxy();
        vm.deal(address(vault), 1 ether);
        vm.prank(owner);
        vault.setEnabled(false);
        vm.prank(stranger);
        vault.coverDebt();
        assertEq(address(vault).balance, 1 ether);
        assertEq(proxy.balance, 0);
    }

    function test_coverDebt_signalsLowEthAndSeesTheTopUpItCarries() public {
        MockCallbackProxy p = _mockProxy();
        vm.deal(address(vault), 10);
        _setThreshold(5);
        p.setDebt(address(vault), 6);
        vm.recordLogs();
        vault.coverDebt();
        (uint256 n,,) = _ethLowEvents(vm.getRecordedLogs());
        assertEq(n, 1);
        // value that only passes through to the proxy is not a top-up: still the same dip, no second event
        p.setDebt(address(vault), 6);
        vm.deal(address(this), 100);
        vm.recordLogs();
        vault.coverDebt{value: 6}(); // 4 before, 4 after
        (n,,) = _ethLowEvents(vm.getRecordedLogs());
        assertEq(n, 0, "one alert per dip");
        assertTrue(vault.ethLowSignalled());
        // value that stays does lift the balance: re-armed
        vm.recordLogs();
        vault.coverDebt{value: 20}();
        (n,,) = _ethLowEvents(vm.getRecordedLogs());
        assertEq(n, 0);
        assertFalse(vault.ethLowSignalled());
        // and an earlier plain top-up that nothing has observed is still seen before the debt is paid
        vm.deal(address(vault), 4);
        _setThreshold(5);
        vm.deal(address(vault), 10);
        p.setDebt(address(vault), 6);
        vm.recordLogs();
        vault.coverDebt();
        (n,,) = _ethLowEvents(vm.getRecordedLogs());
        assertEq(n, 1, "re-armed by the unobserved top-up, then crossed again by the payment");
    }

    // ------------------------------------------------------------------ vault pass: position reset

    function test_reset_isOwnerOnly_zeroesAndAnnounces_andMovesNothing() public {
        _mirroredBuy(_legsBuy(1e18, 1e18));
        uint256 inv = _inv();
        uint256 cb = _cb();
        vm.prank(stranger);
        vm.expectRevert(MoochVault.NotOwner.selector);
        vault.resetLeaderPosition(rTok);
        vm.expectEmit(address(vault));
        emit MoochVault.LeaderPositionReset(rTok, 1e18);
        vm.prank(owner);
        vault.resetLeaderPosition(rTok);
        assertEq(_pos(), 0);
        assertEq(_inv(), inv);
        assertEq(_cb(), cb);
    }

    function test_reset_recoversFromAnInBandPhantomThatOverCounted() public {
        _mirroredBuy(_legsBuy(1e18, 1e18));
        vm.prank(owner);
        vault.setExitOnly(true);
        // a phantom priced on market passes classification: the documented residual
        _skipped(_legsBuy(99e18, 99e18));
        uint256 inv = _inv();
        _mirroredBuy(_legsSell(1e18, 1e18)); // the leader's whole real holding
        assertApproxEqRel(inv - _inv(), inv / 100, 0.01e18, "undersized: the vault sold about one percent");
        vm.prank(owner);
        vault.resetLeaderPosition(rTok);
        _mirroredBuy(_legsSell(1e12, 1e12));
        assertEq(_inv(), 0, "after the reset the next leader sale exits everything");
    }

    /// @dev The property that makes the reset safe: whatever follows, a reset never makes a later exit sell less.
    function testFuzz_reset_neverMakesALaterExitSmaller(uint256 later, uint256 sale) public {
        _mirroredBuy(_legsBuy(1e18, 1e18));
        later = bound(later, 0, 1e18);
        sale = bound(sale, 1, 3e18);
        if (later > 1e12) _mirroredBuy(_legsBuy(later, later)); // clipped to the cap, fully tracked
        uint256 snap = vm.snapshotState();
        uint256 inv = _inv();
        _legsSell(sale, sale);
        uint256 soldWithout = inv - _inv();
        vm.revertToState(snap);
        vm.prank(owner);
        vault.resetLeaderPosition(rTok);
        _legsSell(sale, sale);
        assertGe(inv - _inv(), soldWithout);
    }

    // ------------------------------------------------------------------ vault pass: gas

    /// @dev One cold delivery with exactly the gas the vault really receives. Returns the gas used and the outcome:
    ///      `traded`, or the skip reason.
    function _coldMirror(address sold, address bought, uint256 a, uint256 b)
        internal
        returns (uint256 used, bool traded, uint256 reason)
    {
        bytes32 h = _tx();
        vm.cool(address(vault));
        vm.cool(address(pm));
        vm.cool(address(weth));
        vm.cool(address(tok));
        vm.recordLogs();
        vm.prank(proxy);
        uint256 g = gasleft();
        vault.mirror{gas: 520_000}(watcher, h, leader, sold, bought, a, b, PROVENANCE_LEGS);
        used = g - gasleft();
        Vm.Log[] memory all = vm.getRecordedLogs();
        for (uint256 i = 0; i < all.length; i++) {
            if (!_isOutcome(all[i])) continue;
            traded = all[i].topics[0] == MIRRORED_SIG;
            if (!traded) reason = uint256(all[i].topics[2]);
        }
    }

    /// @dev The budget is the LEAST the vault receives: the watcher's minimum request, 650,000, less the proxy's 130,000. The
    ///      deploy default (800,000) gives it more.
    function test_gas_vaultPassWorstCasesFitTheCallbackBudget() public {
        MoochVault.Limits memory l = _lim();
        l.maxOpenExposure = 10e18;
        l.perTokenCap = 10e18;
        l.rollingWindow = 1000;
        l.rollingWindowBuyCap = 10e18;
        l.failureStreakThreshold = 3;
        l.maxDrawdown = 1e18;
        _setLim(l);
        vm.warp(5000);
        vm.deal(address(vault), 2);
        _setThreshold(2);
        vm.prank(proxy);
        vault.pay(1); // so the first callback also fires `EthLow`: a fresh flag write and an event
        (uint256 firstBuy, bool traded,) = _coldMirror(rWeth, rTok, 5e17, 5e17);
        assertTrue(traded, "the first buy executes inside the budget, no capacity skip");
        assertTrue(vault.ethLowSignalled());
        (uint256 steadyBuy, bool traded2,) = _coldMirror(rWeth, rTok, 1e17, 1e17);
        assertTrue(traded2);
        (uint256 exit_, bool traded3,) = _coldMirror(rTok, rWeth, 3e17, 3e17);
        assertTrue(traded3);
        (uint256 rejected,, uint256 why) = _coldMirror(rWeth, rTok, 1e17, 100e18);
        assertEq(why, uint256(MoochVault.SkipReason.RatioOutOfBand));
        vm.prank(owner);
        vault.setExitOnly(true);
        (uint256 exitOnlySkip,, uint256 why2) = _coldMirror(rWeth, rTok, 1e17, 1e17);
        assertEq(why2, uint256(MoochVault.SkipReason.ExitOnly));
        console2.log("gas first buy, all controls on, EthLow firing", firstBuy);
        console2.log("gas steady buy", steadyBuy);
        console2.log("gas proportional exit", exit_);
        console2.log("gas out-of-band skip", rejected);
        console2.log("gas exit-only skip", exitOnlySkip);
        assertLt(firstBuy, 520_000 - 100_000, "100k of margin under the callback budget");
        assertLt(steadyBuy, 420_000);
        assertLt(exit_, 420_000);
    }
}
