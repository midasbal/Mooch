// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.29;

import {MoochVaultAnyPool} from "./utils/MoochVaultAnyPool.sol";
import {Vm} from "forge-std/Test.sol";
import {console2} from "forge-std/console2.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {Currency} from "v4-core/types/Currency.sol";
import {IPayable} from "reactive-lib-omni/interfaces/IPayable.sol";

import {MoochVault} from "../src/MoochVault.sol";
import {MoochWatcher} from "../src/MoochWatcher.sol";
import {PROVENANCE_LEGS} from "../src/interfaces/IMoochVault.sol";
import {MockERC20} from "./utils/MockERC20.sol";
import {MockSystem} from "./utils/MockSystem.sol";
import {MockCallbackProxy} from "./utils/MockCallbackProxy.sol";
import {TestRouter} from "./utils/TestRouter.sol";
import {V4Fixture} from "./utils/V4Fixture.sol";

/// @dev The full loop in one process: a leader swaps on an "origin" PoolManager, the watcher turns the logs into a callback
///      request, and that exact payload (with the reactive address injected, as the Reactive system does) drives a vault that
///      trades on a second "destination" PoolManager. Two PoolManagers, two sets of tokens, one price level.
uint256 constant PROXY_SKIM = 130_000;

contract MoochIntegrationTest is V4Fixture {
    uint256 internal constant ORIGIN = 1301;
    uint256 internal constant DEST = 84532;
    bytes32 internal constant MIRRORED_SIG =
        keccak256("Mirrored(bytes32,bool,address,address,uint256,uint256,bool,uint8)");
    bytes32 internal constant SKIPPED_SIG = keccak256("Skipped(bytes32,uint8,address,address,uint8)");

    MockSystem internal sys;
    IPoolManager internal pmU; // origin chain
    IPoolManager internal pmB; // destination chain
    TestRouter internal routerU;
    TestRouter internal routerB;
    MockERC20 internal uWeth;
    MockERC20 internal uTok;
    MockERC20 internal bWeth;
    MockERC20 internal bTok;
    PoolKey internal kU;
    PoolKey internal kB;
    MoochWatcher internal watcher;
    MoochVault internal vault;

    address internal leader = makeAddr("leader");
    address internal lp = makeAddr("lp");
    address internal owner = makeAddr("owner");
    address internal proxy = makeAddr("proxy");
    address internal other = makeAddr("other");
    uint256 internal nonce;

    /// @dev The vault's outcome events only: `Mirrored` or `Skipped`. Bookkeeping events (`LeaderPositionUpdated`,
    ///      `Realized`) are read separately where a test cares about them.
    function _isOutcome(Vm.Log memory l) internal view returns (bool) {
        return l.emitter == address(vault) && l.topics.length > 0
            && (l.topics[0] == MIRRORED_SIG || l.topics[0] == SKIPPED_SIG);
    }

    function setUp() public {
        sys = _etchSystem();
        pmU = _deployPoolManager();
        pmB = _deployPoolManager();
        routerU = new TestRouter(pmU);
        routerB = new TestRouter(pmB);
        uWeth = _token("uWETH", 18);
        uTok = _token("uTOK", 18);
        bWeth = _token("bWETH", 18);
        bTok = _token("bTOK", 18);
        _fund(uWeth, lp, address(routerU), 1e30);
        _fund(uTok, lp, address(routerU), 1e30);
        _fund(bWeth, lp, address(routerB), 1e30);
        _fund(bTok, lp, address(routerB), 1e30);
        _fund(uWeth, leader, address(routerU), 1e30);
        _fund(uTok, leader, address(routerU), 1e30);
        kU = _key(address(uWeth), address(uTok), 3000, 60);
        kB = _key(address(bWeth), address(bTok), 3000, 60);
        _seed(pmU, routerU, kU, lp, 1e24, 0);
        _seed(pmB, routerB, kB, lp, 1e24, 0);

        address[] memory tokens = new address[](2);
        tokens[0] = address(uWeth);
        tokens[1] = address(uTok);
        watcher = new MoochWatcher(ORIGIN, DEST, leader, address(pmU), tokens, 650_000, address(this));
        vault = new MoochVaultAnyPool(
            IPayable(payable(proxy)),
            address(watcher),
            pmB,
            owner,
            leader,
            address(bWeth),
            address(uWeth),
            18,
            MoochVault.Limits(100, 0, 0, 0, 500, 0, 1e18, 0, 0, 0, 0, 0)
        );
        watcher.setVault(address(vault));
        vm.startPrank(owner);
        vault.configureToken(address(uTok), address(bTok), 18, address(uWeth), 3000, 60);
        vault.setEnabled(true);
        vm.stopPrank();
        bWeth.mint(address(vault), 10e18);
    }

    // ------------------------------------------------------------------ helpers

    function _leaderSwap(address tokenIn, uint256 amountIn) internal returns (Vm.Log[] memory) {
        TestRouter.Hop[] memory h = new TestRouter.Hop[](1);
        h[0] = TestRouter.Hop(kU, Currency.unwrap(kU.currency0) == tokenIn, amountIn);
        vm.recordLogs();
        vm.prank(leader);
        routerU.swapPath(h);
        return vm.getRecordedLogs();
    }

    function _deliverToWatcher(Vm.Log[] memory logs, uint256 txHash) internal {
        for (uint256 i = 0; i < logs.length; i++) {
            if (_subscribed(sys, ORIGIN, logs[i])) {
                vm.prank(SYSTEM);
                watcher.react(_record(logs[i], ORIGIN, txHash, i));
            }
        }
    }

    /// @dev What the Reactive system does: overwrite the first argument (the placeholder) with the reactive contract's address.
    function _inject(bytes memory payload, address reactive) internal pure returns (bytes memory out) {
        out = payload;
        bytes32 r = bytes32(uint256(uint160(reactive)));
        assembly {
            mstore(add(out, 36), r)
        }
    }

    function _runCallback(uint256 index) internal returns (Vm.Log[] memory mine) {
        MockSystem.Cb memory cb = sys.cbAt(index);
        assertEq(cb.chainId, DEST);
        assertEq(cb.recipient, address(vault));
        bytes memory data = _inject(cb.payload, address(watcher));
        vm.recordLogs();
        vm.prank(proxy);
        (bool ok,) = address(vault).call(data);
        assertTrue(ok, "callback executed");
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

    function _tx() internal returns (uint256) {
        return uint256(keccak256(abi.encode("origin tx", ++nonce)));
    }

    // ------------------------------------------------------------------ the loop

    function test_leaderBuyIsMirroredOnTheDestination_andALaterSellUnwindsIt() public {
        // 1. The leader buys uTOK with 2 uWETH on the origin chain. The follower's cap is 1.
        uint256 t1 = _tx();
        Vm.Log[] memory a = _leaderSwap(address(uWeth), 2e18);
        _deliverToWatcher(a, t1);
        assertEq(sys.cbCount(), 1, "the watcher requested one callback");
        MockSystem.Cb memory cb = sys.cbAt(0);
        assertEq(cb.gasLimit, 650_000);

        uint256 wethBefore = bWeth.balanceOf(address(vault));
        Vm.Log[] memory ev = _runCallback(0);
        assertEq(ev.length, 1);
        assertEq(ev[0].topics[0], MIRRORED_SIG, "a trade, not a skip");
        assertEq(uint256(ev[0].topics[1]), t1, "keyed by the leader's origin transaction");
        (bool isBuy, address usedBase, uint256 spent, uint256 got, bool clipped, uint8 prov) =
            abi.decode(ev[0].data, (bool, address, uint256, uint256, bool, uint8));
        assertEq(usedBase, address(bWeth), "the event names the base asset used");
        assertEq(prov, PROVENANCE_LEGS, "provenance round-trips from the watcher's payload to the vault's event");
        assertTrue(isBuy);
        assertEq(spent, 1e18, "capped at the follower's limit, not the leader's 2");
        assertTrue(clipped);
        assertEq(bWeth.balanceOf(address(vault)), wethBefore - 1e18);
        assertEq(bTok.balanceOf(address(vault)), got);
        assertEq(vault.inventory(address(bWeth), address(bTok)), got);
        console2.log("leader bought 2 base worth; follower spent", spent, "and holds", got);

        // 2. The leader sells uTOK back for uWETH. The vault sells out of its mirrored inventory.
        uint256 t2 = _tx();
        Vm.Log[] memory b = _leaderSwap(address(uTok), 1.5e18);
        _deliverToWatcher(b, t2);
        assertEq(sys.cbCount(), 2);
        Vm.Log[] memory ev2 = _runCallback(1);
        assertEq(ev2[0].topics[0], MIRRORED_SIG);
        (bool isBuy2,, uint256 sold, uint256 proceeds,,) =
            abi.decode(ev2[0].data, (bool, address, uint256, uint256, bool, uint8));
        assertFalse(isBuy2);
        assertLe(sold, got, "never sells more than was mirrored in");
        assertEq(vault.inventory(address(bWeth), address(bTok)), got - sold);
        assertEq(bTok.balanceOf(address(vault)), got - sold);
        console2.log("leader sold; follower sold", sold, "for", proceeds);
    }

    function test_noiseOnTheOriginChain_neverReachesTheVault() public {
        // The leader sends a token away and adds liquidity: no callbacks, so the vault is never driven.
        vm.recordLogs();
        vm.prank(leader);
        uTok.transfer(other, 1e18);
        _deliverToWatcher(vm.getRecordedLogs(), _tx());
        vm.recordLogs();
        vm.prank(leader);
        routerU.modify(kU, -1200, 1200, 1e20);
        _deliverToWatcher(vm.getRecordedLogs(), _tx());
        assertEq(sys.cbCount(), 0);
    }

    function test_redeliveringTheCallback_doesNotTradeTwice() public {
        Vm.Log[] memory a = _leaderSwap(address(uWeth), 5e17);
        _deliverToWatcher(a, _tx());
        Vm.Log[] memory first = _runCallback(0);
        assertEq(first[0].topics[0], MIRRORED_SIG);
        uint256 wethAfterFirst = bWeth.balanceOf(address(vault));
        Vm.Log[] memory second = _runCallback(0); // the same callback delivered again
        assertEq(second[0].topics[0], SKIPPED_SIG);
        assertEq(uint8(uint256(second[0].topics[2])), uint8(MoochVault.SkipReason.Duplicate));
        assertEq(bWeth.balanceOf(address(vault)), wethAfterFirst, "no second trade");
    }

    function test_aSwapTheVaultCannotMirror_isVisibleAsASkip() public {
        // The owner removes the token: the callback arrives, and the vault reports why it did not trade.
        vm.prank(owner);
        vault.removeToken(address(uTok));
        Vm.Log[] memory a = _leaderSwap(address(uWeth), 5e17);
        _deliverToWatcher(a, _tx());
        Vm.Log[] memory ev = _runCallback(0);
        assertEq(ev[0].topics[0], SKIPPED_SIG);
        assertEq(uint8(uint256(ev[0].topics[2])), uint8(MoochVault.SkipReason.UnsupportedToken));
        (,, uint8 prov) = abi.decode(ev[0].data, (address, address, uint8));
        assertEq(prov, PROVENANCE_LEGS, "the skip event records the provenance from the payload");
        assertEq(bTok.balanceOf(address(vault)), 0);
    }

    function _pushDestinationPool() internal {
        // Someone pushes the destination pool's price well away from the leader's fill before the callback lands.
        _fund(bWeth, other, address(routerB), 1e30);
        TestRouter.Hop[] memory h = new TestRouter.Hop[](1);
        h[0] = TestRouter.Hop(kB, Currency.unwrap(kB.currency0) == address(bWeth), 2e23); // a very large buy of bTok
        vm.prank(other);
        routerB.swapPath(h);
    }

    /// @dev The destination pool is pushed far from the leader's price before the callback lands (a front-run or a stale
    ///      pool). The vault stands aside, and the first line of defence now is the reference band: the leader's implied
    ///      ratio is nowhere near this pool's pumped spot, so the buy is skipped as out of band before any swap is tried.
    function test_theDestinationPoolMovesAwayFromTheLeadersPrice_vaultStandsAside() public {
        _pushDestinationPool();
        Vm.Log[] memory a = _leaderSwap(address(uWeth), 5e17);
        _deliverToWatcher(a, _tx());
        Vm.Log[] memory ev = _runCallback(0);
        assertEq(ev[0].topics[0], SKIPPED_SIG);
        assertEq(uint8(uint256(ev[0].topics[2])), uint8(MoochVault.SkipReason.RatioOutOfBand));
        assertEq(bTok.balanceOf(address(vault)), 0, "the follower did not buy at a worse price");
    }

    /// @dev The same pushed pool with the band switched off: the leader-ratio floor still refuses the buy (two layers).
    function test_theDestinationPoolMovesAway_withTheBandOff_theLeaderFloorStillStandsAside() public {
        vm.prank(owner);
        vault.setRefBand(address(uWeth), 0);
        _pushDestinationPool();
        Vm.Log[] memory a = _leaderSwap(address(uWeth), 5e17);
        _deliverToWatcher(a, _tx());
        Vm.Log[] memory ev = _runCallback(0);
        assertEq(ev[0].topics[0], SKIPPED_SIG);
        assertEq(uint8(uint256(ev[0].topics[2])), uint8(MoochVault.SkipReason.GuardTripped));
        assertEq(bTok.balanceOf(address(vault)), 0, "the follower did not buy at a worse price");
    }

    // ------------------------------------------------------------------ gas

    /// @dev The callback gas limit the watcher requests must cover the vault's mirror call with room to spare, and each
    ///      react() must stay far below the 900k reactive cap stated for the Reactive network.
    function test_gasFootprint_fitsTheRequestedLimits() public {
        Vm.Log[] memory a = _leaderSwap(address(uWeth), 2e18);
        uint256 t1 = _tx();
        uint256 maxReact;
        for (uint256 i = 0; i < a.length; i++) {
            if (!_subscribed(sys, ORIGIN, a[i])) continue;
            vm.prank(SYSTEM);
            uint256 g = gasleft();
            watcher.react(_record(a[i], ORIGIN, t1, i));
            g -= gasleft();
            if (g > maxReact) maxReact = g;
            console2.log("react() gas", g);
        }
        MockSystem.Cb memory cb = sys.cbAt(0);
        bytes memory data = _inject(cb.payload, address(watcher));
        vm.prank(proxy);
        uint256 g1 = gasleft();
        (bool ok,) = address(vault).call(data);
        uint256 firstBuyGas = g1 - gasleft();
        assertTrue(ok);
        console2.log("vault.mirror() first BUY gas (every ledger slot is written for the first time)", firstBuyGas);

        // a second buy: the ledgers already exist, so this is the steady-state cost
        Vm.Log[] memory a2 = _leaderSwap(address(uWeth), 2e18);
        _deliverToWatcher(a2, _tx());
        bytes memory data1b = _inject(sys.cbAt(1).payload, address(watcher));
        vm.prank(proxy);
        uint256 g1b = gasleft();
        (ok,) = address(vault).call(data1b);
        uint256 buyGas = g1b - gasleft();
        assertTrue(ok);
        console2.log("vault.mirror() steady-state BUY gas", buyGas);

        Vm.Log[] memory b = _leaderSwap(address(uTok), 1e18);
        _deliverToWatcher(b, _tx());
        bytes memory data2 = _inject(sys.cbAt(2).payload, address(watcher));
        vm.prank(proxy);
        uint256 g2 = gasleft();
        (ok,) = address(vault).call(data2);
        uint256 sellGas = g2 - gasleft();
        assertTrue(ok);
        console2.log("vault.mirror() SELL gas", sellGas);

        // The callback gas the watcher requests must clear the worst case with real margin: the first-ever buy writes every
        // ledger slot for the first time, and the risk-control writes still to come add to it.
        uint256 requested = watcher.CALLBACK_GAS_LIMIT();
        assertEq(requested, 650_000);
        // The callback proxy withholds gas before calling the vault: on Base Sepolia `_extraGas` 80,000 plus `_maxChargeGas`
        // 50,000 (read from the proxy, 2026-11-18). Only the remainder reaches the vault.
        uint256 effective = requested - PROXY_SKIM;
        assertLt(firstBuyGas, effective, "the first buy fits within the gas the vault actually receives");
        assertLt(buyGas, effective, "a buy fits within the gas the vault actually receives");
        assertLt(sellGas, effective, "a sell fits within the gas the vault actually receives");
        assertGe(effective - firstBuyGas, 150_000, "at least 150k of headroom over the worst measured callback");
        assertLt(maxReact, 900_000);
    }

    // ------------------------------------------------------------------ batch features through the real callback path
    //
    // The harness adds what the loop above leaves out. A callback arrives with exactly the gas the vault really receives.
    // Fees are collected through each contract's own `pay`. A fee that cannot be paid becomes debt, and a debt stops
    // deliveries: that last part MODELS the network's documented behaviour, it is not code under test.

    uint256 internal constant FEE = 10; // wei per reaction and per callback

    function _mockProxy() internal returns (MockCallbackProxy) {
        vm.etch(proxy, address(new MockCallbackProxy()).code);
        return MockCallbackProxy(payable(proxy));
    }

    /// @dev React to the leader's logs and charge for each reaction, as the system does: after `react` returns. Records
    ///      which reaction emitted `ReserveLow` (1-based, 0 = none). Nothing reaches a watcher that is in debt.
    function _reactCharged(Vm.Log[] memory logs, uint256 txHash)
        internal
        returns (uint256 delivered, uint256 signalAt, uint256 signalTier)
    {
        for (uint256 i = 0; i < logs.length; i++) {
            if (!_subscribed(sys, ORIGIN, logs[i]) || sys.debt(address(watcher)) != 0) continue;
            delivered++;
            vm.recordLogs();
            vm.prank(SYSTEM);
            watcher.react(_record(logs[i], ORIGIN, txHash, i));
            Vm.Log[] memory ev = vm.getRecordedLogs();
            for (uint256 k = 0; k < ev.length; k++) {
                if (ev[k].emitter == address(watcher) && ev[k].topics[0] == MoochWatcher.ReserveLow.selector) {
                    signalAt = delivered;
                    signalTier = uint256(ev[k].topics[1]);
                }
            }
            if (address(watcher).balance >= FEE) {
                vm.prank(SYSTEM);
                watcher.pay(FEE);
            } else {
                sys.setDebt(address(watcher), FEE);
            }
        }
    }

    /// @dev Deliver callback `index` with 520,000 gas, then charge the vault. Not delivered while the vault is in debt.
    function _callbackCharged(uint256 index)
        internal
        returns (bool delivered, bool traded, uint256 reason, uint256 ethLow)
    {
        MockCallbackProxy p = MockCallbackProxy(payable(proxy));
        if (p.debt(address(vault)) != 0) return (false, false, 0, 0);
        bytes memory data = _inject(sys.cbAt(index).payload, address(watcher));
        vm.recordLogs();
        vm.prank(proxy);
        (bool ok,) = address(vault).call{gas: 650_000 - PROXY_SKIM}(data);
        assertTrue(ok, "callback executed within the gas the vault receives");
        Vm.Log[] memory all = vm.getRecordedLogs();
        uint256 outcomes;
        for (uint256 i = 0; i < all.length; i++) {
            if (all[i].emitter == address(vault) && all[i].topics[0] == MoochVault.EthLow.selector) ethLow++;
            if (!_isOutcome(all[i])) continue;
            outcomes++;
            traded = all[i].topics[0] == MIRRORED_SIG;
            if (!traded) reason = uint256(all[i].topics[2]);
        }
        assertEq(outcomes, 1, "one outcome per callback");
        if (address(vault).balance >= FEE) {
            vm.prank(proxy);
            vault.pay(FEE);
        } else {
            p.setDebt(address(vault), FEE);
        }
        delivered = true;
    }

    /// @dev One leader swap through the whole loop, expecting exactly one new callback. Returns the vault's outcome.
    function _loop(address tokenIn, uint256 amountIn) internal returns (bool traded, uint256 reason) {
        uint256 n = sys.cbCount();
        _reactCharged(_leaderSwap(tokenIn, amountIn), _tx());
        assertEq(sys.cbCount(), n + 1, "the watcher requested one callback");
        bool delivered;
        (delivered, traded, reason,) = _callbackCharged(n);
        assertTrue(delivered);
    }

    function _fundBoth(uint256 watcherWei, uint256 vaultWei) internal {
        vm.deal(address(watcher), watcherWei);
        vm.deal(address(vault), vaultWei);
    }

    function _held() internal view returns (uint256) {
        return vault.inventory(address(bWeth), address(bTok));
    }

    function _position() internal view returns (uint256) {
        return vault.leaderPosition(address(uTok));
    }

    function test_e2e_exitOnly_aLeaderBuyIsTrackedNotBought_andTheLeaderExitIsMirroredProportionally() public {
        _mockProxy();
        _fundBoth(1 ether, 1 ether);
        uint256 before_ = uTok.balanceOf(leader);
        (bool traded,) = _loop(address(uWeth), 5e17);
        assertTrue(traded);
        uint256 held = _held();
        vm.prank(owner);
        vault.setExitOnly(true);
        uint256 wethBefore = bWeth.balanceOf(address(vault));
        uint256 reason;
        (traded, reason) = _loop(address(uWeth), 5e17);
        assertFalse(traded);
        assertEq(reason, uint256(MoochVault.SkipReason.ExitOnly));
        assertEq(bWeth.balanceOf(address(vault)), wethBefore, "nothing was spent");
        uint256 leaderBought = uTok.balanceOf(leader) - before_;
        assertEq(_position(), leaderBought, "both of the leader's buys are tracked");
        // the leader sells half of everything it bought, exit-only still on
        (traded,) = _loop(address(uTok), leaderBought / 2);
        assertTrue(traded, "the exit goes through");
        assertApproxEqAbs(held - _held(), held / 2, held / 1e6, "half of the vault's own holding");
        assertTrue(vault.health(address(uWeth)).exitOnly);
    }

    function test_e2e_reserveSignal_crossesOnTheReactionAfterTheCharge_andMirroringContinues() public {
        _mockProxy();
        _fundBoth(70, 1 ether);
        watcher.setReserveThresholds(50, 25);
        uint256 n = 0;
        uint256[3] memory wantAt = [uint256(0), 2, 2]; // swap 2 crosses low, swap 3 critical, both on the second leg
        uint256[3] memory wantTier = [uint256(0), 1, 2];
        for (uint256 i = 0; i < 3; i++) {
            (uint256 delivered, uint256 at, uint256 tier) = _reactCharged(_leaderSwap(address(uWeth), 1e17), _tx());
            assertEq(delivered, 2, "two billed reactions per swap");
            assertEq(at, wantAt[i], "the reaction that signalled");
            assertEq(tier, wantTier[i]);
            assertEq(sys.cbCount(), ++n, "the callback is requested whatever the signal does");
            (, bool traded,,) = _callbackCharged(n - 1);
            assertTrue(traded);
        }
        assertEq(address(watcher).balance, 10, "six reactions were charged");
        // topped up by a plain transfer: the next reaction re-arms, and the next dip signals again
        vm.deal(address(this), 100);
        payable(address(watcher)).transfer(60);
        (, uint256 again,) = _reactCharged(_leaderSwap(address(uWeth), 1e17), _tx());
        assertEq(again, 0);
        assertEq(uint256(watcher.reserveSignalled()), 0, "70 at the first reaction: re-armed");
        (, uint256 at2, uint256 tier2) = _reactCharged(_leaderSwap(address(uWeth), 1e17), _tx());
        assertEq(at2, 2);
        assertEq(tier2, 1);
    }

    function test_e2e_vaultLowEth_isSignalledByTheCallbackAfterTheProxyCollects() public {
        _mockProxy();
        _fundBoth(1 ether, 100);
        vm.prank(owner);
        vault.setEthLowThreshold(85);
        uint256[4] memory want = [uint256(0), 0, 1, 0]; // balances seen: 100, 90, 80 (low), 70
        for (uint256 i = 0; i < 4; i++) {
            _reactCharged(_leaderSwap(address(uWeth), 1e17), _tx());
            (, bool traded,, uint256 ethLow) = _callbackCharged(i);
            assertTrue(traded, "the signal never costs a trade");
            assertEq(ethLow, want[i]);
        }
        assertEq(address(vault).balance, 60);
        assertTrue(vault.health(address(uWeth)).ethLow);
        vm.deal(address(this), 100);
        payable(address(vault)).transfer(40); // back to 100: re-armed by the next callback
        _reactCharged(_leaderSwap(address(uWeth), 1e17), _tx());
        (,,, uint256 e5) = _callbackCharged(4);
        assertEq(e5, 0);
        assertFalse(vault.ethLowSignalled());
        _reactCharged(_leaderSwap(address(uWeth), 1e17), _tx());
        (,,, uint256 e6) = _callbackCharged(5); // sees 90
        assertEq(e6, 0);
        _reactCharged(_leaderSwap(address(uWeth), 1e17), _tx());
        (,,, uint256 e7) = _callbackCharged(6); // sees 80
        assertEq(e7, 1);
    }

    function test_e2e_watcherDebt_isSignalledBeforehand_blocksReactions_andAnyoneCanClearIt() public {
        _mockProxy();
        _fundBoth(15, 1 ether);
        watcher.setReserveThresholds(50, 25);
        // swap 1: the first charge is paid, the second cannot be. The swap is still detected and mirrored.
        _reactCharged(_leaderSwap(address(uWeth), 1e17), _tx());
        assertEq(sys.cbCount(), 1);
        assertEq(sys.debt(address(watcher)), FEE);
        assertEq(uint256(watcher.reserveSignalled()), 2, "the last signal came before the debt");
        _callbackCharged(0);
        // swap 2 happens while in debt: no reaction, no callback, no further signal possible
        (uint256 delivered,,) = _reactCharged(_leaderSwap(address(uWeth), 1e17), _tx());
        assertEq(delivered, 0);
        assertEq(sys.cbCount(), 1);
        vm.deal(other, FEE);
        vm.prank(other);
        watcher.coverDebt{value: FEE}();
        assertEq(sys.debt(address(watcher)), 0);
        vm.deal(address(watcher), 1 ether);
        // swap 3 is followed again. Swap 2 is lost (the model drops it, as the network is expected to)
        (bool traded,) = _loop(address(uWeth), 1e17);
        assertTrue(traded);
    }

    function test_e2e_vaultDebt_blocksCallbacks_isVisibleInHealth_andAnyoneCanClearIt() public {
        MockCallbackProxy p = _mockProxy();
        _fundBoth(1 ether, 5);
        _reactCharged(_leaderSwap(address(uWeth), 1e17), _tx());
        (bool delivered, bool traded,,) = _callbackCharged(0);
        assertTrue(delivered && traded, "the first callback executes, then its fee cannot be paid");
        MoochVault.Health memory h = vault.health(address(uWeth));
        assertTrue(h.proxyDebtKnown);
        assertEq(h.proxyDebt, FEE);
        _reactCharged(_leaderSwap(address(uWeth), 1e17), _tx());
        (delivered,,,) = _callbackCharged(1);
        assertFalse(delivered, "an indebted vault receives nothing");
        vm.deal(other, 1 ether);
        vm.prank(other);
        vault.coverDebt{value: FEE}();
        assertEq(p.debt(address(vault)), 0);
        assertEq(address(vault).balance, 5);
        vm.deal(address(vault), 1 ether);
        (traded,) = _loop(address(uWeth), 1e17);
        assertTrue(traded);
    }

    function _restoreDestinationPool(uint256 bTokBack) internal {
        TestRouter.Hop[] memory h = new TestRouter.Hop[](1);
        h[0] = TestRouter.Hop(kB, Currency.unwrap(kB.currency0) == address(bTok), bTokBack);
        vm.prank(other);
        bTok.approve(address(routerB), type(uint256).max);
        vm.prank(other);
        routerB.swapPath(h);
    }

    function test_e2e_classifyFirst_aBuyOutOfBandWhileFrozenIsNotTracked_soTheLaterExitIsComplete() public {
        _mockProxy();
        _fundBoth(1 ether, 1 ether);
        uint256 before_ = uTok.balanceOf(leader);
        _loop(address(uWeth), 5e17);
        uint256 first = uTok.balanceOf(leader) - before_;
        vm.prank(owner);
        vault.setEnabled(false);
        _pushDestinationPool();
        (, uint256 reason) = _loop(address(uWeth), 5e17);
        assertEq(reason, uint256(MoochVault.SkipReason.RatioOutOfBand), "judged before the freeze");
        assertEq(_position(), first, "and not tracked");
        _restoreDestinationPool(bTok.balanceOf(other));
        vm.prank(owner);
        vault.setEnabled(true);
        (bool traded,) = _loop(address(uTok), first);
        assertTrue(traded);
        assertEq(_held(), 0, "the leader sold what was tracked, so the vault sold everything");
    }

    function test_e2e_reset_recoversFromLeaderSalesTheWatcherCannotSee() public {
        _mockProxy();
        _fundBoth(1 ether, 1 ether);
        uint256 before_ = uTok.balanceOf(leader);
        _loop(address(uWeth), 5e17);
        uint256 first = uTok.balanceOf(leader) - before_;
        // the leader moves most of it out of sight (no leg against the PoolManager): no reaction, no callback
        uint256 n = sys.cbCount();
        vm.recordLogs();
        vm.prank(leader);
        uTok.transfer(other, (first * 99) / 100);
        (uint256 delivered,,) = _reactCharged(vm.getRecordedLogs(), _tx());
        assertEq(delivered, 0);
        assertEq(sys.cbCount(), n);
        uint256 held = _held();
        _loop(address(uTok), first / 100); // all the leader still has
        assertApproxEqRel(held - _held(), held / 100, 0.01e18, "undersized: about one percent");
        vm.prank(owner);
        vault.resetLeaderPosition(address(uTok));
        _loop(address(uTok), 1e12);
        assertEq(_held(), 0, "after the reset the next leader sale empties the vault");
    }
}
