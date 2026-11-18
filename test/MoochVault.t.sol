// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.29;

import {Vm} from "forge-std/Test.sol";
import {console2} from "forge-std/console2.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {IPayable} from "reactive-lib-omni/interfaces/IPayable.sol";
import {AbstractCallback} from "reactive-lib-omni/base/AbstractCallback.sol";
import {AbstractPayer} from "reactive-lib-omni/base/AbstractPayer.sol";

import {MoochVault} from "../src/MoochVault.sol";
import {V4Swapper} from "../src/libs/V4Swapper.sol";
import {PROVENANCE_DIRECT} from "../src/interfaces/IMoochVault.sol";
import {MockERC20} from "./utils/MockERC20.sol";
import {TestRouter} from "./utils/TestRouter.sol";
import {V4Fixture} from "./utils/V4Fixture.sol";

/// @dev The vault against a real Uniswap v4 PoolManager. The callback proxy and the watcher are plain addresses here;
///      the watcher-to-vault path is covered in MoochIntegration.t.sol.
contract MoochVaultTest is V4Fixture {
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

        vault = new MoochVault(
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
        return MoochVault.Limits(slippage, 0, 0, cap, 0, 0, 0);
    }

    function _cap() internal view returns (uint256 cap) {
        (,,, cap,,,) = vault.limits(rWeth);
    }

    function _slip() internal view returns (uint16 bps) {
        (bps,,,,,,) = vault.limits(rWeth);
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
            if (all[i].emitter == address(vault)) n++;
        }
        mine = new Vm.Log[](n);
        n = 0;
        for (uint256 i = 0; i < all.length; i++) {
            if (all[i].emitter == address(vault)) mine[n++] = all[i];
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
            if (all[i].emitter == address(vault)) n++;
        }
        mine = new Vm.Log[](n);
        n = 0;
        for (uint256 i = 0; i < all.length; i++) {
            if (all[i].emitter == address(vault)) mine[n++] = all[i];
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
        MoochVault fresh = new MoochVault(
            IPayable(payable(proxy)), watcher, pm, owner, leader, address(weth), rWeth, 18, _limits(CAP, 100)
        );
        assertFalse(fresh.enabled());
    }

    function test_constructor_rejectsBadArguments() public {
        vm.expectRevert(MoochVault.ZeroAddress.selector);
        new MoochVault(
            IPayable(payable(address(0))), watcher, pm, owner, leader, address(weth), rWeth, 18, _limits(CAP, 100)
        );
        vm.expectRevert(MoochVault.ZeroAddress.selector);
        new MoochVault(
            IPayable(payable(proxy)), address(0), pm, owner, leader, address(weth), rWeth, 18, _limits(CAP, 100)
        );
        vm.expectRevert(MoochVault.ZeroAddress.selector);
        new MoochVault(
            IPayable(payable(proxy)), watcher, pm, address(0), leader, address(weth), rWeth, 18, _limits(CAP, 100)
        );
        vm.expectRevert(MoochVault.ZeroAddress.selector);
        new MoochVault(
            IPayable(payable(proxy)), watcher, pm, owner, address(0), address(weth), rWeth, 18, _limits(CAP, 100)
        );
        vm.expectRevert(MoochVault.ZeroAddress.selector);
        new MoochVault(
            IPayable(payable(proxy)), watcher, pm, owner, leader, address(weth), address(0), 18, _limits(CAP, 100)
        );
        vm.expectRevert(abi.encodeWithSelector(MoochVault.DecimalsMismatch.selector, 18, 6));
        new MoochVault(IPayable(payable(proxy)), watcher, pm, owner, leader, address(weth), rWeth, 6, _limits(CAP, 100));
        vm.expectRevert(MoochVault.InvalidLimits.selector);
        new MoochVault(IPayable(payable(proxy)), watcher, pm, owner, leader, address(weth), rWeth, 18, _limits(0, 100));
        vm.expectRevert(MoochVault.InvalidLimits.selector);
        new MoochVault(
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
        vault.executeSwap(address(weth), address(tok), 3000, 60, 1e18, 0);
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
        Vm.Log[] memory ev = _sell(5e17, 5e17); // the leader sells 0.5 token for 0.5 base: not clipped
        (bool isBuy, uint256 amountIn, uint256 amountOut, bool clipped) = _mirrored(ev);
        assertFalse(isBuy);
        assertEq(amountIn, 5e17);
        assertFalse(clipped);
        assertEq(vault.inventory(address(weth), address(tok)), got - 5e17);
        assertEq(weth.balanceOf(address(vault)), wethBefore + amountOut);
        assertEq(tok.balanceOf(address(vault)), got - 5e17);
    }

    function test_sell_largerThanInventory_isClippedToInventory() public {
        Vm.Log[] memory b = _buy(1e18, 1e18);
        (,, uint256 got,) = _mirrored(b);
        Vm.Log[] memory ev = _sell(1e18, 1e18); // the leader sells 1 token; inventory is about 0.997
        (, uint256 amountIn,, bool clipped) = _mirrored(ev);
        assertEq(amountIn, got, "sells all of the inventory and no more");
        assertTrue(clipped);
        assertEq(vault.inventory(address(weth), address(tok)), 0);
        assertEq(tok.balanceOf(address(vault)), 0);
    }

    /// @dev Exits are bounded by inventory, never by the per-trade cap. With a tiny cap and several small mirrored buys,
    ///      a leader sell larger than the cap (in either token or base terms) sells the leader's full token amount.
    function test_sell_isBoundedByInventoryNotByThePerTradeCap() public {
        vm.prank(owner);
        vault.setLimits(rWeth, _limits(1e17, 100)); // cap 0.1 base per buy
        _buy(1e17, 1e17);
        _buy(1e17, 1e17);
        _buy(1e17, 1e17);
        uint256 inv = vault.inventory(address(weth), address(tok)); // about 0.299
        assertGt(inv, 2.9e17);
        Vm.Log[] memory ev = _sell(2.5e17, 2.5e17); // the leader sells 0.25 tokens: above the 0.1 cap, below inventory
        (, uint256 amountIn,, bool clipped) = _mirrored(ev);
        assertEq(amountIn, 2.5e17, "the leader's full sell amount, not the cap");
        assertGt(amountIn, _cap(), "larger than the cap");
        assertFalse(clipped, "clipped only when clamped to inventory");
        assertEq(vault.inventory(address(weth), address(tok)), inv - 2.5e17);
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

    function test_guard_skipsWhenTheLeadersPriceIsFarFromThePool() public {
        // The leader claims 1 base bought 2 tokens; this pool gives about 1. Minimum output is far above the pool's.
        (uint256 w0, uint256 t0, uint256 i0) = (
            weth.balanceOf(address(vault)), tok.balanceOf(address(vault)), vault.inventory(address(weth), address(tok))
        );
        bytes32 txh = _tx();
        Vm.Log[] memory ev = _mirror(txh, rWeth, rTok, 1e18, 2e18);
        assertEq(uint256(_skipped(ev)), uint256(MoochVault.SkipReason.GuardTripped));
        _unchanged(w0, t0, i0);
        assertTrue(vault.processed(txh), "a guarded trade is not retried");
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
        Vm.Log[] memory ev = _sell(1e18, 2e18); // the leader got 2 base per token; the pool pays about 1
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
            if (all[i].emitter == address(vault)) n++;
        }
        mine = new Vm.Log[](n);
        n = 0;
        for (uint256 i = 0; i < all.length; i++) {
            if (all[i].emitter == address(vault)) mine[n++] = all[i];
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

    function test_limits_structIsStoredInFullButOnlyCapAndSlippageAreEnforced() public {
        MoochVault.Limits memory l = MoochVault.Limits({
            perTradeCap: 2e18,
            maxSlippageBps: 50,
            perTokenCap: 5e17, // stored, not enforced yet
            perTokenMaxSlippageBps: 30,
            maxOpenExposure: 1e17, // stored, not enforced yet (smaller than a single buy)
            rollingWindow: 3600,
            rollingWindowBuyCap: 1e17 // stored, not enforced yet
        });
        vm.prank(owner);
        vault.setLimits(rWeth, l);
        (
            uint16 slip,
            uint16 tokenSlip,
            uint32 window,
            uint256 cap,
            uint256 tokenCap,
            uint256 exposure,
            uint256 windowCap
        ) = vault.limits(rWeth);
        assertEq(cap, 2e18);
        assertEq(slip, 50);
        assertEq(tokenCap, 5e17);
        assertEq(tokenSlip, 30);
        assertEq(exposure, 1e17);
        assertEq(window, 3600);
        assertEq(windowCap, 1e17);

        // The per-trade cap is enforced...
        (,, uint256 spent,,,) = _decode(_buy(5e18, 5e18));
        assertEq(spent, 2e18, "the new per-trade cap applies");
        // ...and the stored-only fields change nothing: this buy exceeds the stored per-token cap, exposure and window cap.
        assertGt(spent, tokenCap);
        assertGt(spent, exposure);
    }

    function test_limits_validation() public {
        vm.startPrank(owner);
        vm.expectRevert(MoochVault.UnknownBase.selector);
        vault.setLimits(rOther, _limits(1, 1));
        vm.expectRevert(MoochVault.InvalidLimits.selector);
        vault.setLimits(rWeth, MoochVault.Limits(100, 0, 0, 0, 0, 0, 0));
        vm.expectRevert(MoochVault.InvalidLimits.selector);
        vault.setLimits(rWeth, MoochVault.Limits(1001, 0, 0, 1e18, 0, 0, 0));
        vm.expectRevert(MoochVault.InvalidLimits.selector);
        vault.setLimits(rWeth, MoochVault.Limits(100, 1001, 0, 1e18, 0, 0, 0));
        vault.setLimits(rWeth, MoochVault.Limits(1000, 1000, 0, 1e18, 0, 0, 0)); // the bounds themselves are allowed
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
}
