// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.29;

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
        vault = new MoochVault(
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
}
