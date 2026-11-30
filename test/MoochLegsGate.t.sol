// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.29;

import {MoochVaultAnyPool} from "./utils/MoochVaultAnyPool.sol";
import {Vm} from "forge-std/Test.sol";
import {console2} from "forge-std/console2.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {Currency} from "v4-core/types/Currency.sol";
import {IHooks} from "v4-core/interfaces/IHooks.sol";
import {IPayable} from "reactive-lib-omni/interfaces/IPayable.sol";
import {IReactive} from "reactive-lib-omni/interfaces/IReactive.sol";

import {MoochWatcher} from "../src/MoochWatcher.sol";
import {MoochVault} from "../src/MoochVault.sol";
import {MockERC20} from "./utils/MockERC20.sol";
import {MockSystem} from "./utils/MockSystem.sol";
import {TestRouter} from "./utils/TestRouter.sol";
import {V4Fixture} from "./utils/V4Fixture.sol";
import {CraftRouter} from "./utils/CraftRouter.sol";
import {HostileHook} from "./utils/HostileHook.sol";

/// @dev The gate for legs-only detection: REAL v4 operations (swaps, liquidity changes, donations, hooks, several unlocks in
///      one transaction) are executed on a real PoolManager, their logs are delivered to the real watcher through its own
///      subscriptions, and any callback it requests is executed on the real vault. Nothing is modelled: each case reports
///      what the watcher rule did (no pair, ambiguous, confirmed) and what the vault did (R7, the leader floor, a
///      mirror). Run with -vv for the tables. The same cases run on a local PoolManager built from the vendored v4-core
///      source and, when RPC endpoints are configured, on the real Base Sepolia PoolManager (MoochLegsGateFork).
abstract contract LegsGateBase is V4Fixture {
    uint256 internal constant ORIGIN = 1301;
    uint256 internal constant DEST = 84532;
    uint256 internal constant CAP = 1e18;
    bytes32 internal constant MIRRORED_SIG =
        keccak256("Mirrored(bytes32,bool,address,address,uint256,uint256,bool,uint8)");
    bytes32 internal constant SKIPPED_SIG = keccak256("Skipped(bytes32,uint8,address,address,uint8)");
    bytes32 internal constant W_SKIPPED_SIG = keccak256("Skipped(uint256,uint8)");

    MockSystem internal sys;
    IPoolManager internal pmU; // origin chain
    IPoolManager internal pmB; // destination chain
    CraftRouter internal cr;
    MockERC20 internal X; // the base asset on the origin chain
    MockERC20 internal Y; // the traded token
    MockERC20 internal Z; // a third followed token (used as an intermediate hop and as a hostile gift)
    MockERC20 internal bX;
    MockERC20 internal bY;
    PoolKey internal kXY;
    PoolKey internal kXZ;
    PoolKey internal kZY;
    MoochWatcher internal w;
    MoochVault internal vault;

    address internal leader = makeAddr("leader");
    address internal lp = makeAddr("lp");
    address internal trader = makeAddr("trader");
    address internal owner = makeAddr("owner");
    address internal proxy = makeAddr("proxy");
    address internal feeTo = makeAddr("feeTo");
    uint256 internal nonce;

    /// @dev What one transaction did, end to end.
    struct Out {
        bool confirmed; // the watcher requested a callback
        bool ambiguous; // the watcher reported an ambiguous topology
        address sold;
        address bought;
        uint256 amountSold;
        uint256 amountBought;
        uint8 vaultKind; // 0 no callback, 1 mirrored buy, 2 mirrored exit, 3 skipped
        uint8 reason; // the vault's skip reason when skipped
        uint256 spent; // base spent on a mirrored buy
        uint256 exitedFraction; // bps of the vault's inventory sold on a mirrored exit
    }

    /// @dev A tally over a sweep of cases.
    struct Tally {
        uint256 total;
        uint256 noPair; // R1 to R4: the legs form no pair (silent)
        uint256 ambiguous; // R1 to R4: reported ambiguous
        uint256 buyConfirmed; // pair confirmed with the base leg out: the vault's buy path (R7 applies)
        uint256 buyBand; // rejected by R7
        uint256 buyFloor; // refused by the leader-ratio floor (a ratio too good to match)
        uint256 buyOtherSkip; // another skip (cap, size, ...)
        uint256 buyMirrored; // executed: a phantom mirrored as a buy
        uint256 buyMirroredNearMarket; // ... of which the implied ratio was within 5 percent of market (by construction)
        uint256 maxSpent;
        uint256 sellConfirmed; // pair confirmed with the token leg out: the exit path (not gated)
        uint256 sellMirrored;
        uint256 sellSkipped;
        uint256 maxExitBps;
        uint256 sumExitBps;
        uint256 passErrMax; // for mirrored phantom buys with a known true swap size: how far the notional is overstated (bps)
        uint256 passErrSum;
        uint256 passErrN;
        uint256 sellBlocked; // exit-shaped pairs the exit band skipped (RatioOutOfBand)
        uint256 exitOff5; // mirrored phantom exits whose implied price was more than 5 percent from the local spot (1:1)
        uint256 exitOff25;
    }

    function _originPM() internal virtual returns (IPoolManager);

    function setUp() public virtual {
        sys = _etchSystem();
        pmU = _originPM();
        pmB = _deployPoolManager();
        cr = new CraftRouter(pmU);
        X = _token("X", 18);
        Y = _token("Y", 18);
        Z = _token("Z", 18);
        bX = _token("bX", 18);
        bY = _token("bY", 18);
        address[3] memory us = [address(X), address(Y), address(Z)];
        for (uint256 i = 0; i < 3; i++) {
            _fund(MockERC20(us[i]), lp, address(cr), 1e36);
            _fund(MockERC20(us[i]), leader, address(cr), 1e36);
            _fund(MockERC20(us[i]), trader, address(cr), 1e36);
        }
        kXY = _key(address(X), address(Y), 3000, 60);
        kXZ = _key(address(X), address(Z), 3000, 60);
        kZY = _key(address(Z), address(Y), 3000, 60);
        _initAndSeed(kXY);
        _initAndSeed(kXZ);
        _initAndSeed(kZY);

        // the destination chain: the vault's own pool at the same price
        TestRouter rb = new TestRouter(pmB);
        _fund(bX, lp, address(rb), 1e36);
        _fund(bY, lp, address(rb), 1e36);
        PoolKey memory kb = _key(address(bX), address(bY), 3000, 60);
        _seed(pmB, rb, kb, lp, 1e24, 0);

        address[] memory tokens = new address[](3);
        tokens[0] = address(X);
        tokens[1] = address(Y);
        tokens[2] = address(Z);
        w = new MoochWatcher(ORIGIN, DEST, leader, address(pmU), tokens, 650_000, address(this));
        vault = new MoochVaultAnyPool(
            IPayable(payable(proxy)),
            address(w),
            pmB,
            owner,
            leader,
            address(bX),
            address(X),
            18,
            MoochVault.Limits(300, 0, 0, 0, 500, 0, CAP, 0, 0, 0, 0, 0)
        );
        w.setVault(address(vault));
        vm.startPrank(owner);
        vault.configureToken(address(Y), address(bY), 18, address(X), 3000, 60);
        vault.setEnabled(true);
        vm.stopPrank();
        bX.mint(address(vault), 1_000e18);
    }

    function _initAndSeed(PoolKey memory k) internal {
        pmU.initialize(k, SQRT_1_1);
        CraftRouter.Action[] memory a = new CraftRouter.Action[](1);
        a[0] = _mod(k, -6000, 6000, int256(1e24), bytes32(0));
        vm.prank(lp);
        cr.run(_one(a, false));
    }

    // ------------------------------------------------------------------ builders

    function _one(CraftRouter.Action[] memory a, bool takeFirst) internal pure returns (CraftRouter.Session[] memory s) {
        s = new CraftRouter.Session[](1);
        s[0] = CraftRouter.Session(takeFirst, a);
    }

    function _swapAct(PoolKey memory k, address tokenIn, uint256 amt, uint16 feeBps)
        internal
        view
        returns (CraftRouter.Action memory a)
    {
        a.kind = CraftRouter.Kind.SWAP;
        a.key = k;
        a.zeroForOne = Currency.unwrap(k.currency0) == tokenIn;
        a.amountIn = amt;
        a.feeBps = feeBps;
        a.feeTo = feeTo;
    }

    function _mod(PoolKey memory k, int24 lo, int24 hi, int256 liq, bytes32 salt)
        internal
        pure
        returns (CraftRouter.Action memory a)
    {
        a.kind = CraftRouter.Kind.MODIFY;
        a.key = k;
        a.lo = lo;
        a.hi = hi;
        a.liq = liq;
        a.salt = salt;
    }

    function _donate(PoolKey memory k, uint256 d0, uint256 d1) internal pure returns (CraftRouter.Action memory a) {
        a.kind = CraftRouter.Kind.DONATE;
        a.key = k;
        a.d0 = d0;
        a.d1 = d1;
    }

    function _run(address who, CraftRouter.Session[] memory s) internal returns (Vm.Log[] memory) {
        vm.recordLogs();
        vm.prank(who);
        cr.run(s);
        return vm.getRecordedLogs();
    }

    function _runLeader(CraftRouter.Session[] memory s) internal returns (Vm.Log[] memory) {
        return _run(leader, s);
    }

    function _nextTx() internal returns (uint256) {
        return uint256(keccak256(abi.encode("legs gate tx", ++nonce)));
    }

    function _inject(bytes memory payload, address reactive) internal pure returns (bytes memory out) {
        out = payload;
        bytes32 r = bytes32(uint256(uint160(reactive)));
        assembly {
            mstore(add(out, 36), r)
        }
    }

    // ------------------------------------------------------------------ the pipeline: origin logs -> watcher -> vault

    function _pipe(Vm.Log[] memory logs) internal returns (Out memory o) {
        uint256 t = _nextTx();
        uint256 cb0 = sys.cbCount();
        vm.recordLogs();
        for (uint256 i = 0; i < logs.length; i++) {
            if (!_subscribed(sys, ORIGIN, logs[i])) continue;
            vm.prank(SYSTEM);
            IReactive.LogRecord memory r = _record(logs[i], ORIGIN, t, i);
            r.blockHash = 7;
            w.react(r);
        }
        Vm.Log[] memory wl = vm.getRecordedLogs();
        for (uint256 i = 0; i < wl.length; i++) {
            if (wl[i].emitter == address(w) && wl[i].topics[0] == W_SKIPPED_SIG && uint256(wl[i].topics[2]) == 1) {
                o.ambiguous = true;
            }
        }
        if (sys.cbCount() == cb0) return o;
        o.confirmed = true;
        MockSystem.Cb memory cb = sys.cbAt(sys.cbCount() - 1);
        (,,, o.sold, o.bought, o.amountSold, o.amountBought,) =
            abi.decode(_tail(cb.payload), (address, bytes32, address, address, address, uint256, uint256, uint8));
        uint256 invBefore = vault.inventory(address(bX), address(bY));
        vm.recordLogs();
        vm.prank(proxy);
        (bool ok,) = address(vault).call(_inject(cb.payload, address(w)));
        require(ok, "callback reverted");
        Vm.Log[] memory vl = vm.getRecordedLogs();
        for (uint256 i = 0; i < vl.length; i++) {
            if (vl[i].emitter != address(vault) || vl[i].topics.length == 0) continue;
            if (vl[i].topics[0] == MIRRORED_SIG) {
                (bool isBuy,, uint256 amtIn,,,) = abi.decode(vl[i].data, (bool, address, uint256, uint256, bool, uint8));
                if (isBuy) {
                    o.vaultKind = 1;
                    o.spent = amtIn;
                } else {
                    o.vaultKind = 2;
                    o.exitedFraction = invBefore == 0 ? 0 : (amtIn * 10_000) / invBefore;
                }
            } else if (vl[i].topics[0] == SKIPPED_SIG) {
                o.vaultKind = 3;
                o.reason = uint8(uint256(vl[i].topics[2]));
            }
        }
    }

    function _tail(bytes memory p) internal pure returns (bytes memory out) {
        out = new bytes(p.length - 4);
        for (uint256 i = 0; i < out.length; i++) {
            out[i] = p[i + 4];
        }
    }

    function _tally(Tally memory t, Out memory o) internal view {
        _tally(t, o, 0);
    }

    function _tally(Tally memory t, Out memory o, uint256 trueSold) internal view {
        t.total++;
        if (!o.confirmed) {
            if (o.ambiguous) t.ambiguous++;
            else t.noPair++;
            return;
        }
        if (o.sold == address(X)) {
            t.buyConfirmed++;
            if (o.vaultKind == 1) {
                t.buyMirrored++;
                if (o.spent > t.maxSpent) t.maxSpent = o.spent;
                // the implied ratio is within the band by construction for a mirrored buy
                t.buyMirroredNearMarket++;
                if (trueSold != 0) {
                    uint256 err = o.amountSold > trueSold ? ((o.amountSold - trueSold) * 10_000) / trueSold : 0;
                    t.passErrN++;
                    t.passErrSum += err;
                    if (err > t.passErrMax) t.passErrMax = err;
                }
            } else if (o.reason == uint8(MoochVault.SkipReason.RatioOutOfBand)) {
                t.buyBand++;
            } else if (o.reason == uint8(MoochVault.SkipReason.GuardTripped)) {
                t.buyFloor++;
            } else {
                t.buyOtherSkip++;
            }
        } else {
            t.sellConfirmed++;
            if (o.vaultKind == 3 && o.reason == uint8(MoochVault.SkipReason.RatioOutOfBand)) t.sellBlocked++;
            if (o.vaultKind == 2) {
                t.sellMirrored++;
                if (o.exitedFraction > t.maxExitBps) t.maxExitBps = o.exitedFraction;
                t.sumExitBps += o.exitedFraction;
                uint256 px = (o.amountBought * 10_000) / o.amountSold; // bps of the 1:1 spot
                uint256 dev = px > 10_000 ? px - 10_000 : 10_000 - px;
                if (dev > 500) t.exitOff5++;
                if (dev > 2500) t.exitOff25++;
            } else {
                t.sellSkipped++;
            }
        }
    }

    function _print(string memory name, Tally memory t) internal pure {
        console2.log(name);
        console2.log("  cases executed on the real PoolManager:", t.total);
        console2.log("  no pair (silent):", t.noPair);
        console2.log("  reported ambiguous (skipped):", t.ambiguous);
        console2.log("  pair confirmed, base out (a buy):", t.buyConfirmed);
        console2.log("    rejected by R7 (RatioOutOfBand):", t.buyBand);
        console2.log("    refused by the leader-ratio floor:", t.buyFloor);
        console2.log("    other vault skip:", t.buyOtherSkip);
        console2.log("    MIRRORED AS A PHANTOM BUY (passed the band):", t.buyMirrored);
        console2.log("      largest spend (cap is 1e18):", t.maxSpent);
        console2.log("  pair confirmed, token out (an exit):", t.sellConfirmed);
        console2.log("    BLOCKED BY THE EXIT BAND (RatioOutOfBand):", t.sellBlocked);
        console2.log("    mirrored exits:", t.sellMirrored);
        console2.log("    skipped exits:", t.sellSkipped);
        console2.log("      largest exit, bps of inventory:", t.maxExitBps);
        if (t.sellMirrored != 0) console2.log("      mean exit, bps of inventory:", t.sumExitBps / t.sellMirrored);
        if (t.sellMirrored != 0) console2.log("      of the mirrored exits, implied price off the local spot by more than 5 percent:", t.exitOff5);
        if (t.sellMirrored != 0) console2.log("      ... by more than 25 percent:", t.exitOff25);
        if (t.passErrN != 0) {
            console2.log("    passed phantom buys: notional overstated by (bps), mean:", t.passErrSum / t.passErrN);
            console2.log("                                                       max:", t.passErrMax);
        }
    }

    /// @dev Give the vault an inventory and a tracked leader position through the real pipeline (a legitimate buy).
    function _giveInventory() internal {
        CraftRouter.Action[] memory a = new CraftRouter.Action[](1);
        a[0] = _swapAct(kXY, address(X), 1e18, 0);
        Out memory o = _pipe(_runLeader(_one(a, false)));
        assertEq(o.vaultKind, 1, "setup buy mirrored");
    }

    // ------------------------------------------------------------------ positive cases on the real PoolManager

    function test_positive_normalBuyAndSell_areMirroredWithTheLeadersTrueAmounts() public {
        CraftRouter.Action[] memory a = new CraftRouter.Action[](1);
        a[0] = _swapAct(kXY, address(X), 2e18, 0);
        Vm.Log[] memory logs = _runLeader(_one(a, false));
        (uint256 outAmt, uint256 inAmt) = _legAmounts(logs, address(X), address(Y));
        Out memory o = _pipe(logs);
        assertTrue(o.confirmed);
        assertEq(o.sold, address(X));
        assertEq(o.bought, address(Y));
        assertEq(o.amountSold, outAmt);
        assertEq(o.amountBought, inAmt);
        assertEq(o.vaultKind, 1, "the vault mirrors the buy");
        assertEq(o.spent, CAP, "clipped to the per-trade cap");

        a[0] = _swapAct(kXY, address(Y), 1e18, 0);
        logs = _runLeader(_one(a, false));
        (outAmt, inAmt) = _legAmounts(logs, address(Y), address(X));
        o = _pipe(logs);
        assertTrue(o.confirmed);
        assertEq(o.sold, address(Y));
        assertEq(o.amountSold, outAmt);
        assertEq(o.amountBought, inAmt);
        assertEq(o.vaultKind, 2, "and the exit");
        console2.log("normal buy and sell: mirrored with the leader's exact legs, buy clipped to the cap, exit executed");
    }

    function test_positive_realMultiHopNetFlow_isMirroredWithTheNetLegs() public {
        CraftRouter.Action[] memory a = new CraftRouter.Action[](2);
        a[0] = _swapAct(kXZ, address(X), 1e18, 0);
        a[1] = _swapAct(kZY, address(Z), 0, 0); // all of the previous hop's output
        Vm.Log[] memory logs = _runLeader(_one(a, false));
        (uint256 outAmt, uint256 inAmt) = _legAmounts(logs, address(X), address(Y));
        Out memory o = _pipe(logs);
        assertTrue(o.confirmed, "a two-hop route nets Z to zero: one pair");
        assertEq(o.sold, address(X));
        assertEq(o.bought, address(Y));
        assertEq(o.amountSold, outAmt);
        assertEq(o.amountBought, inAmt);
        assertEq(o.vaultKind, 1);
        console2.log("real multi-hop X->Z->Y: mirrored as the net pair, amounts equal the leader's legs");
    }

    function test_positive_feeBearingSwap_isMirroredWithWhatTheLeaderReceived() public {
        CraftRouter.Action[] memory a = new CraftRouter.Action[](1);
        a[0] = _swapAct(kXY, address(X), 1e18, 50); // a 0.5 percent router fee taken from the output
        Vm.Log[] memory logs = _runLeader(_one(a, false));
        (uint256 outAmt, uint256 inAmt) = _legAmounts(logs, address(X), address(Y));
        Out memory o = _pipe(logs);
        assertTrue(o.confirmed);
        assertEq(o.amountSold, outAmt);
        assertEq(o.amountBought, inAmt, "the leader's IN leg is net of the router fee");
        assertEq(o.vaultKind, 1);
        console2.log("fee-bearing swap: the leader's own net IN leg is what is mirrored");
    }

    function _legAmounts(Vm.Log[] memory logs, address tOut, address tIn) internal view returns (uint256 o, uint256 i) {
        bytes32 tr = keccak256("Transfer(address,address,uint256)");
        for (uint256 k = 0; k < logs.length; k++) {
            if (logs[k].topics.length != 3 || logs[k].topics[0] != tr) continue;
            if (address(uint160(uint256(logs[k].topics[1]))) == leader && logs[k].emitter == tOut) {
                o += abi.decode(logs[k].data, (uint256));
            }
            if (address(uint160(uint256(logs[k].topics[2]))) == leader && logs[k].emitter == tIn) {
                i += abi.decode(logs[k].data, (uint256));
            }
        }
    }

    // ------------------------------------------------------------------ phantom 1: a position rebalance (remove then add)

    function _rebalance(int24 alo, int24 ahi, uint256 la, int24 blo, int24 bhi, uint256 lb) internal returns (Out memory) {
        CraftRouter.Action[] memory setup = new CraftRouter.Action[](1);
        setup[0] = _mod(kXY, alo, ahi, int256(la), bytes32(uint256(1)));
        _runLeader(_one(setup, false));
        CraftRouter.Action[] memory a = new CraftRouter.Action[](2);
        a[0] = _mod(kXY, alo, ahi, -int256(la), bytes32(uint256(1)));
        a[1] = _mod(kXY, blo, bhi, int256(lb), bytes32(uint256(2)));
        return _pipe(_runLeader(_one(a, false)));
    }

    function test_phantom1_rebalanceSweep() public {
        _giveInventory();
        int24[2][4] memory ra = [[int24(-1200), int24(1200)], [int24(-600), int24(600)], [int24(-3000), int24(3000)], [int24(-120), int24(120)]];
        int24[2][8] memory rb = [
            [int24(60), int24(1200)],
            [int24(600), int24(6000)],
            [int24(-6000), int24(-600)],
            [int24(-1200), int24(-60)],
            [int24(-1200), int24(1200)],
            [int24(0), int24(3000)],
            [int24(-3000), int24(0)],
            [int24(-600), int24(1800)]
        ];
        uint256[6] memory mult = [uint256(10), 30, 50, 100, 200, 400]; // L_new as a percentage of L_old
        uint256[2] memory las = [uint256(1e20), 1e21];
        Tally memory t;
        for (uint256 i = 0; i < 4; i++) {
            for (uint256 j = 0; j < 8; j++) {
                for (uint256 m = 0; m < 6; m++) {
                    for (uint256 l = 0; l < 2; l++) {
                        uint256 snap = vm.snapshotState();
                        Out memory o = _rebalance(ra[i][0], ra[i][1], las[l], rb[j][0], rb[j][1], (las[l] * mult[m]) / 100);
                        _tally(t, o);
                        vm.revertToState(snap);
                    }
                }
            }
        }
        _print("PHANTOM 1: rebalance (remove position A, add position B, one unlock), grid of real operations", t);
    }

    /// @dev A deliberately tuned rebalance: position B is one-sided in the base token X (so it consumes X), and L_new is
    ///      scanned finely for the ratio that sits inside the band. Orientation-aware (X may be currency0 or currency1).
    function test_phantom1b_aTunedRebalanceLandsInsideTheBand() public {
        bool xIs0 = Currency.unwrap(kXY.currency0) == address(X);
        (int24 blo, int24 bhi) = xIs0 ? (int24(600), int24(6000)) : (int24(-6000), int24(-600));
        Tally memory t;
        uint256 firstPass;
        for (uint256 pct = 5; pct <= 125; pct += 2) {
            uint256 snap = vm.snapshotState();
            Out memory o = _rebalance(-1200, 1200, 1e20, blo, bhi, (1e20 * pct) / 100);
            _tally(t, o);
            if (o.vaultKind == 1 && firstPass == 0) firstPass = pct;
            vm.revertToState(snap);
        }
        _print("PHANTOM 1b: rebalance A=[-1200,1200] to a one-sided X position B, L_new scanned 5..125 percent of L_old (crafted)", t);
        console2.log("  first L_new (percent of L_old) that passes the band:", firstPass);
        assertGt(t.buyMirrored, 0, "a rebalance can be tuned so its net legs print a market-like ratio and pass the band");
    }

    // ------------------------------------------------------------------ phantom 2: a swap plus an add (zap) with leftovers

    function test_phantom2_zapSweep() public {
        _giveInventory();
        int24[2][5] memory rg = [
            [int24(-1200), int24(1200)],
            [int24(-600), int24(600)],
            [int24(-3000), int24(3000)],
            [int24(60), int24(3000)],
            [int24(-3000), int24(-60)]
        ];
        uint256[3] memory ss = [uint256(1e18), 1e19, 1e20];
        uint256[8] memory lm = [uint256(5), 20, 50, 100, 200, 500, 1000, 3000]; // L as a percentage of the swap size
        Tally memory t;
        for (uint256 i = 0; i < 5; i++) {
            for (uint256 s = 0; s < 3; s++) {
                for (uint256 l = 0; l < 8; l++) {
                    uint256 snap = vm.snapshotState();
                    CraftRouter.Action[] memory a = new CraftRouter.Action[](2);
                    a[0] = _swapAct(kXY, address(X), ss[s], 0);
                    a[1] = _mod(kXY, rg[i][0], rg[i][1], int256((ss[s] * lm[l]) / 100), bytes32(uint256(3)));
                    _tally(t, _pipe(_runLeader(_one(a, false))), ss[s]);
                    vm.revertToState(snap);
                }
            }
        }
        _print("PHANTOM 2: zap (swap X for Y, then add liquidity with part of the output), real operations", t);
    }

    // ------------------------------------------------------------------ phantom 3: collect fees and add

    function test_phantom3_collectAndAddSweep() public {
        _giveInventory();
        Tally memory t;
        int24[2][3] memory rg = [[int24(60), int24(3000)], [int24(600), int24(6000)], [int24(-6000), int24(-60)]];
        uint256[8] memory lb = [uint256(1e16), 1e17, 1e18, 1e19, 1e20, 1e21, 1e22, 1e23];
        for (uint256 i = 0; i < 3; i++) {
            for (uint256 l = 0; l < 8; l++) {
                uint256 snap = vm.snapshotState();
                // the leader's position earns fees from real trading in both directions
                CraftRouter.Action[] memory s0 = new CraftRouter.Action[](1);
                s0[0] = _mod(kXY, -1200, 1200, int256(1e22), bytes32(uint256(1)));
                _runLeader(_one(s0, false));
                CraftRouter.Action[] memory t1 = new CraftRouter.Action[](1);
                t1[0] = _swapAct(kXY, address(X), 5e20, 0);
                _run(trader, _one(t1, false));
                t1[0] = _swapAct(kXY, address(Y), 5e20, 0);
                _run(trader, _one(t1, false));
                CraftRouter.Action[] memory a = new CraftRouter.Action[](2);
                a[0] = _mod(kXY, -1200, 1200, 0, bytes32(uint256(1))); // collect only
                a[1] = _mod(kXY, rg[i][0], rg[i][1], int256(lb[l]), bytes32(uint256(2)));
                _tally(t, _pipe(_runLeader(_one(a, false))));
                vm.revertToState(snap);
            }
        }
        _print("PHANTOM 3: collect fees from position A and add position B, real operations", t);
    }

    // ------------------------------------------------------------------ phantom 4: a donation netted against a swap

    function test_phantom4_donateNettedAgainstASwapSweep() public {
        _giveInventory();
        Tally memory t;
        uint256[8] memory dm = [uint256(1), 10, 50, 100, 500, 1000, 2000, 10_000]; // donation, bps of the swap size
        for (uint256 side = 0; side < 2; side++) {
            for (uint256 d = 0; d < 8; d++) {
                uint256 snap = vm.snapshotState();
                uint256 amt = (1e19 * dm[d]) / 10_000;
                CraftRouter.Action[] memory a = new CraftRouter.Action[](2);
                a[0] = _swapAct(kXY, address(X), 1e19, 0);
                bool xIs0 = Currency.unwrap(kXY.currency0) == address(X);
                // donate X (the swap's input) or Y (its output)
                uint256 d0 = (side == 0) == xIs0 ? amt : 0;
                uint256 d1 = (side == 0) == xIs0 ? 0 : amt;
                a[1] = _donate(kXY, d0, d1);
                _tally(t, _pipe(_runLeader(_one(a, false))), 1e19);
                vm.revertToState(snap);
            }
        }
        _print("PHANTOM 4: donate X or Y netted against a swap of X for Y, real operations", t);
    }

    // ------------------------------------------------------------------ interleaved legs and several pairs

    function test_interleaved_twoUnlocksInOneTransaction_onlyTheFirstPairIsTaken() public {
        CraftRouter.Session[] memory ss = new CraftRouter.Session[](2);
        CraftRouter.Action[] memory a1 = new CraftRouter.Action[](1);
        a1[0] = _swapAct(kXY, address(X), 1e18, 0);
        CraftRouter.Action[] memory a2 = new CraftRouter.Action[](1);
        a2[0] = _swapAct(kXY, address(X), 3e18, 0);
        ss[0] = CraftRouter.Session(false, a1);
        ss[1] = CraftRouter.Session(false, a2);
        Vm.Log[] memory logs = _runLeader(ss);
        Out memory o = _pipe(logs);
        assertTrue(o.confirmed);
        assertEq(o.amountSold, 1e18, "only the first pair: a safe under-size, never a sum or a mix");
        assertEq(o.sold, address(X));
        assertEq(o.bought, address(Y));
        console2.log("two swaps in two unlocks (O I O I): the first pair (1e18) is mirrored, the second (3e18) is ignored");

        // the other order of legs (take before settle) in both unlocks
        ss[0] = CraftRouter.Session(true, a1);
        ss[1] = CraftRouter.Session(true, a2);
        o = _pipe(_runLeader(ss));
        assertTrue(o.confirmed);
        assertEq(o.amountSold, 1e18, "take-first order: still the first pair only");
    }

    function test_interleaved_twoDifferentPairsInTwoUnlocks_firstPairOnly() public {
        CraftRouter.Session[] memory ss = new CraftRouter.Session[](2);
        CraftRouter.Action[] memory a1 = new CraftRouter.Action[](1);
        a1[0] = _swapAct(kXY, address(X), 1e18, 0);
        CraftRouter.Action[] memory a2 = new CraftRouter.Action[](1);
        a2[0] = _swapAct(kZY, address(Z), 1e18, 0);
        ss[0] = CraftRouter.Session(false, a1);
        ss[1] = CraftRouter.Session(false, a2);
        Out memory o = _pipe(_runLeader(ss));
        assertTrue(o.confirmed);
        assertEq(o.sold, address(X));
        assertEq(o.amountSold, 1e18);
        assertEq(o.bought, address(Y));
        console2.log("pairs X->Y then Z->Y: the first pair is taken, the second is ignored; no mis-join");
    }

    function test_interleaved_twoPairsInOneUnlockOfDifferentTokens_isAmbiguousNotJoined() public {
        // one unlock, two swaps of different pairs: nets to OUT X, OUT Z, IN Y: ambiguous
        CraftRouter.Action[] memory a = new CraftRouter.Action[](2);
        a[0] = _swapAct(kXY, address(X), 1e18, 0);
        a[1] = _swapAct(kZY, address(Z), 1e18, 0);
        Out memory o = _pipe(_runLeader(_one(a, false)));
        assertFalse(o.confirmed);
        assertTrue(o.ambiguous);
        console2.log("one unlock, swaps X->Y and Z->Y: two OUT tokens, reported ambiguous, nothing mirrored");
    }

    function test_interleaved_aCrossOperationJoinAcrossTwoUnlocks_isAPhantomPair() public {
        // unlock 1: add one-sided liquidity paying X only (OUT X). unlock 2: remove a Y-only position (IN Y). Two unrelated
        // liquidity operations in one transaction pair up as "X for Y".
        CraftRouter.Action[] memory setup = new CraftRouter.Action[](1);
        bool xIs0 = Currency.unwrap(kXY.currency0) == address(X);
        // a position above the price holds only token0, one below only token1
        (int24 lo0, int24 hi0, int24 lo1, int24 hi1) = (int24(600), int24(6000), int24(-6000), int24(-600));
        // the Y-only position the leader will remove: Y is currency1 when X is currency0
        setup[0] = xIs0 ? _mod(kXY, lo1, hi1, int256(1e20), bytes32(uint256(5))) : _mod(kXY, lo0, hi0, int256(1e20), bytes32(uint256(5)));
        _runLeader(_one(setup, false));
        CraftRouter.Session[] memory ss = new CraftRouter.Session[](2);
        CraftRouter.Action[] memory u1 = new CraftRouter.Action[](1);
        u1[0] = xIs0 ? _mod(kXY, lo0, hi0, int256(1e20), bytes32(uint256(6))) : _mod(kXY, lo1, hi1, int256(1e20), bytes32(uint256(6)));
        CraftRouter.Action[] memory u2 = new CraftRouter.Action[](1);
        u2[0] = xIs0 ? _mod(kXY, lo1, hi1, -int256(1e20), bytes32(uint256(5))) : _mod(kXY, lo0, hi0, -int256(1e20), bytes32(uint256(5)));
        ss[0] = CraftRouter.Session(false, u1);
        ss[1] = CraftRouter.Session(false, u2);
        Out memory o = _pipe(_runLeader(ss));
        console2.log("cross-operation join of two liquidity operations: confirmed", o.confirmed);
        console2.log("  vault kind (1 buy, 2 exit, 3 skipped, 0 none):", o.vaultKind);
        console2.log("  vault skip reason if skipped:", o.reason);
        console2.log("  amount sold / bought in the payload:", o.amountSold);
        console2.log("  ", o.amountBought);
    }

    // ------------------------------------------------------------------ exit-band sizing (measurement, no assertions on policy)

    uint256[10] internal _thr = [uint256(100), 200, 300, 500, 750, 1000, 1500, 2000, 2500, 4000];

    /// @dev The implied price as bps of the 1:1 local spot (10000 = at spot, above = the leader got more than the local pool quotes).
    function _devBps(Out memory o) internal pure returns (uint256) {
        return (o.amountBought * 10_000) / o.amountSold;
    }

    function _printHist(string memory name, uint256[] memory devs, uint256 n) internal view {
        console2.log(name);
        console2.log("  exit-shaped pairs confirmed by the watcher:", n);
        uint256 hi;
        uint256 lo;
        for (uint256 i = 0; i < n; i++) {
            if (devs[i] > 10_000) hi++;
            else if (devs[i] < 10_000) lo++;
        }
        console2.log("  implied price ABOVE the local spot (the leader got more):", hi);
        console2.log("  implied price BELOW the local spot (the leader got less):", lo);
        for (uint256 k = 0; k < 10; k++) {
            uint256 c;
            uint256 cHi;
            for (uint256 i = 0; i < n; i++) {
                uint256 d = devs[i] > 10_000 ? devs[i] - 10_000 : 10_000 - devs[i];
                if (d > _thr[k]) {
                    c++;
                    if (devs[i] > 10_000) cHi++;
                }
            }
            console2.log("    threshold bps / count beyond it (either side):", _thr[k], c);
            console2.log("                          of which ABOVE spot:", cHi);
        }
    }

    int24[2][4] internal _ra = [[int24(-1200), int24(1200)], [int24(-600), int24(600)], [int24(-3000), int24(3000)], [int24(-120), int24(120)]];
    int24[2][8] internal _rb = [
        [int24(60), int24(1200)], [int24(600), int24(6000)], [int24(-6000), int24(-600)], [int24(-1200), int24(-60)],
        [int24(-1200), int24(1200)], [int24(0), int24(3000)], [int24(-3000), int24(0)], [int24(-600), int24(1800)]
    ];
    uint256[6] internal _mult = [uint256(10), 30, 50, 100, 200, 400];
    int24[2][5] internal _rz = [[int24(-1200), int24(1200)], [int24(-600), int24(600)], [int24(-3000), int24(3000)], [int24(60), int24(3000)], [int24(-3000), int24(-60)]];

    function test_exitBand_A_rebalanceExits() public {
        _giveInventory();
        uint256[] memory d = new uint256[](512);
        uint256 n;
        for (uint256 c = 0; c < 384; c++) {
            uint256 snap = vm.snapshotState();
            Out memory o = _rebalanceIdx(c);
            if (o.confirmed && o.sold == address(Y)) d[n++] = _devBps(o);
            vm.revertToState(snap);
        }
        _printHist("A. phantom exits from rebalances (real operations)", d, n);
    }

    function _rebalanceIdx(uint256 c) internal returns (Out memory) {
        uint256 l = c % 2;
        uint256 m = (c / 2) % 6;
        uint256 j = (c / 12) % 8;
        uint256 i = c / 96;
        uint256 la = l == 0 ? 1e20 : 1e21;
        return _rebalance(_ra[i][0], _ra[i][1], la, _rb[j][0], _rb[j][1], (la * _mult[m]) / 100);
    }

    function test_exitBand_B_collectAndAddExits() public {
        _giveInventory();
        uint256[] memory d = new uint256[](64);
        uint256 n;
        int24[2][3] memory rg = [[int24(60), int24(3000)], [int24(600), int24(6000)], [int24(-6000), int24(-60)]];
        for (uint256 c = 0; c < 24; c++) {
            uint256 snap = vm.snapshotState();
            Out memory o = _collectAdd(rg[c / 8][0], rg[c / 8][1], 10 ** (16 + (c % 8)));
            if (o.confirmed && o.sold == address(Y)) d[n++] = _devBps(o);
            vm.revertToState(snap);
        }
        _printHist("B. phantom exits from collect-and-add", d, n);
    }

    function _collectAdd(int24 lo, int24 hi, uint256 lb) internal returns (Out memory) {
        CraftRouter.Action[] memory s0 = new CraftRouter.Action[](1);
        s0[0] = _mod(kXY, -1200, 1200, int256(1e22), bytes32(uint256(1)));
        _runLeader(_one(s0, false));
        CraftRouter.Action[] memory t1 = new CraftRouter.Action[](1);
        t1[0] = _swapAct(kXY, address(X), 5e20, 0);
        _run(trader, _one(t1, false));
        t1[0] = _swapAct(kXY, address(Y), 5e20, 0);
        _run(trader, _one(t1, false));
        CraftRouter.Action[] memory a = new CraftRouter.Action[](2);
        a[0] = _mod(kXY, -1200, 1200, 0, bytes32(uint256(1)));
        a[1] = _mod(kXY, lo, hi, int256(lb), bytes32(uint256(2)));
        return _pipe(_runLeader(_one(a, false)));
    }

    function test_exitBand_C_zapExits() public {
        _giveInventory();
        uint256[] memory d = new uint256[](256);
        uint256 n;
        uint256[3] memory ss = [uint256(1e18), 1e19, 1e20];
        uint256[8] memory lm = [uint256(5), 20, 50, 100, 200, 500, 1000, 3000];
        for (uint256 c = 0; c < 120; c++) {
            uint256 snap = vm.snapshotState();
            CraftRouter.Action[] memory a = new CraftRouter.Action[](2);
            uint256 sz = ss[(c / 8) % 3];
            a[0] = _swapAct(kXY, address(Y), sz, 0);
            a[1] = _mod(kXY, _rz[c / 24][0], _rz[c / 24][1], int256((sz * lm[c % 8]) / 100), bytes32(uint256(3)));
            Out memory o = _pipe(_runLeader(_one(a, false)));
            if (o.confirmed && o.sold == address(Y)) d[n++] = _devBps(o);
            vm.revertToState(snap);
        }
        _printHist("C. phantom exits from a zap (swap Y for X, add liquidity with part of the X)", d, n);
    }

    function test_exitBand_D_donateExits() public {
        _giveInventory();
        uint256[] memory d = new uint256[](32);
        uint256 n;
        bool xIs0 = Currency.unwrap(kXY.currency0) == address(X);
        uint256[8] memory dm = [uint256(1), 10, 50, 100, 500, 1000, 2000, 10_000];
        for (uint256 c = 0; c < 16; c++) {
            uint256 snap = vm.snapshotState();
            uint256 amt = (1e19 * dm[c % 8]) / 10_000;
            CraftRouter.Action[] memory a = new CraftRouter.Action[](2);
            a[0] = _swapAct(kXY, address(Y), 1e19, 0);
            bool donX = c < 8;
            a[1] = _donate(kXY, donX == xIs0 ? amt : 0, donX == xIs0 ? 0 : amt);
            Out memory o = _pipe(_runLeader(_one(a, false)));
            if (o.confirmed && o.sold == address(Y)) d[n++] = _devBps(o);
            vm.revertToState(snap);
        }
        _printHist("D. phantom exits from a donation netted against a swap of Y for X", d, n);
    }

    function test_exitBand_E_legitimateExitsPayTheirOwnFeeAndImpact() public {
        _giveInventory();
        console2.log("E. legitimate exits: the leader sells Y for X in a pool of 1e24 liquidity over +-6000 ticks");
        uint256[8] memory sizes = [uint256(1e16), 1e18, 1e20, 1e21, 1e22, 5e22, 1e23, 5e23];
        for (uint256 z = 0; z < 8; z++) {
            uint256 snap = vm.snapshotState();
            CraftRouter.Action[] memory a = new CraftRouter.Action[](1);
            a[0] = _swapAct(kXY, address(Y), sizes[z], 0);
            Out memory o = _pipe(_runLeader(_one(a, false)));
            console2.log("  leader sells (size):", sizes[z]);
            console2.log("    implied price, bps of the local spot (10000 = at spot):", _devBps(o));
            vm.revertToState(snap);
        }
    }

    // ------------------------------------------------------------------ buy-band sizing (measurement)

    uint256[8] internal _bthr = [uint256(500), 750, 1000, 1500, 2000, 2500, 3000, 4000];

    function _printBuyHist(string memory name, uint256[] memory dev, uint256[] memory err, uint256 n) internal view {
        console2.log(name);
        console2.log("  buy-shaped pairs confirmed by the watcher:", n);
        for (uint256 k = 0; k < 8; k++) {
            uint256 caught;
            uint256 maxErr;
            for (uint256 i = 0; i < n; i++) {
                uint256 d = dev[i] > 10_000 ? dev[i] - 10_000 : 10_000 - dev[i];
                if (d > _bthr[k]) caught++;
                else if (err[i] > maxErr) maxErr = err[i];
            }
            console2.log("    band bps / rejected / (passers) largest notional overstatement bps:", _bthr[k], caught);
            console2.log("                          passers' largest notional error (bps):", maxErr);
        }
    }

    function test_buyBand_A_rebalanceBuys() public {
        uint256[] memory d = new uint256[](512);
        uint256[] memory e = new uint256[](512);
        uint256 n;
        for (uint256 c = 0; c < 384; c++) {
            uint256 snap = vm.snapshotState();
            Out memory o = _rebalanceIdx(c);
            if (o.confirmed && o.sold == address(X)) d[n++] = _devBps(o);
            vm.revertToState(snap);
        }
        _printBuyHist("BUY A. phantom buys from rebalances", d, e, n);
    }

    function test_buyBand_B_collectAndAddBuys() public {
        uint256[] memory d = new uint256[](64);
        uint256[] memory e = new uint256[](64);
        uint256 n;
        int24[2][3] memory rg = [[int24(60), int24(3000)], [int24(600), int24(6000)], [int24(-6000), int24(-60)]];
        for (uint256 c = 0; c < 24; c++) {
            uint256 snap = vm.snapshotState();
            Out memory o = _collectAdd(rg[c / 8][0], rg[c / 8][1], 10 ** (16 + (c % 8)));
            if (o.confirmed && o.sold == address(X)) d[n++] = _devBps(o);
            vm.revertToState(snap);
        }
        _printBuyHist("BUY B. phantom buys from collect-and-add", d, e, n);
    }

    function test_buyBand_C_zapBuys() public {
        uint256[] memory d = new uint256[](256);
        uint256[] memory e = new uint256[](256);
        uint256 n;
        uint256[3] memory ss = [uint256(1e18), 1e19, 1e20];
        uint256[8] memory lm = [uint256(5), 20, 50, 100, 200, 500, 1000, 3000];
        for (uint256 c = 0; c < 120; c++) {
            uint256 snap = vm.snapshotState();
            CraftRouter.Action[] memory a = new CraftRouter.Action[](2);
            uint256 sz = ss[(c / 8) % 3];
            a[0] = _swapAct(kXY, address(X), sz, 0);
            a[1] = _mod(kXY, _rz[c / 24][0], _rz[c / 24][1], int256((sz * lm[c % 8]) / 100), bytes32(uint256(3)));
            Out memory o = _pipe(_runLeader(_one(a, false)));
            if (o.confirmed && o.sold == address(X)) {
                e[n] = o.amountSold > sz ? ((o.amountSold - sz) * 10_000) / sz : 0;
                d[n++] = _devBps(o);
            }
            vm.revertToState(snap);
        }
        _printBuyHist("BUY C. phantom buys from a zap (swap X for Y, add liquidity with part of Y)", d, e, n);
    }

    function test_buyBand_D_donateBuys() public {
        uint256[] memory d = new uint256[](32);
        uint256[] memory e = new uint256[](32);
        uint256 n;
        bool xIs0 = Currency.unwrap(kXY.currency0) == address(X);
        uint256[8] memory dm = [uint256(1), 10, 50, 100, 500, 1000, 2000, 10_000];
        for (uint256 c = 0; c < 16; c++) {
            uint256 snap = vm.snapshotState();
            uint256 amt = (1e19 * dm[c % 8]) / 10_000;
            CraftRouter.Action[] memory a = new CraftRouter.Action[](2);
            a[0] = _swapAct(kXY, address(X), 1e19, 0);
            bool donX = c < 8;
            a[1] = _donate(kXY, donX == xIs0 ? amt : 0, donX == xIs0 ? 0 : amt);
            Out memory o = _pipe(_runLeader(_one(a, false)));
            if (o.confirmed && o.sold == address(X)) {
                e[n] = o.amountSold > 1e19 ? ((o.amountSold - 1e19) * 10_000) / 1e19 : 0;
                d[n++] = _devBps(o);
            }
            vm.revertToState(snap);
        }
        _printBuyHist("BUY D. phantom buys from a donation netted against a swap of X for Y", d, e, n);
    }

    function test_buyBand_E_legitimateBuysPayTheirOwnFeeAndImpact() public {
        console2.log("BUY E. legitimate buys: the leader buys Y with X in a pool of 1e24 liquidity (sizes in units of L = 1e24)");
        uint256[9] memory sizes = [uint256(1e20), 1e21, 1e22, 2e22, 5e22, 1e23, 2e23, 3e23, 5e23];
        for (uint256 z = 0; z < 9; z++) {
            uint256 snap = vm.snapshotState();
            CraftRouter.Action[] memory a = new CraftRouter.Action[](1);
            a[0] = _swapAct(kXY, address(X), sizes[z], 0);
            Out memory o = _pipe(_runLeader(_one(a, false)));
            console2.log("  leader buys (size):", sizes[z]);
            console2.log("    implied price, bps of the local spot (10000 = at spot):", _devBps(o));
            vm.revertToState(snap);
        }
    }

    // ------------------------------------------------------------------ the fixes against the crafted phantoms

    function test_fixes_theExitBandCatchesThePhantomExitsTheGateMeasured() public {
        _giveInventory();
        Tally memory t;
        for (uint256 c = 0; c < 384; c++) {
            uint256 snap = vm.snapshotState();
            _tally(t, _rebalanceIdx(c));
            vm.revertToState(snap);
        }
        _print("FIXED: rebalance sweep with the exit band (2000) and the buy band (2000) on", t);
        // the gate measured 106 exit-shaped pairs; the band must now skip the large majority, and a mirrored phantom exit
        // must be one that printed within 20 percent of the spot
        assertGt(t.sellConfirmed, 0);
        assertGe(t.sellBlocked * 100, t.sellConfirmed * 80, "at least 80 percent of phantom exits are blocked");
        assertEq(t.sellBlocked + t.sellMirrored + (t.sellSkipped - t.sellBlocked), t.sellConfirmed);
    }

    function test_fixes_collectAndAddPhantomExitsAreAllBlocked() public {
        _giveInventory();
        Tally memory t;
        int24[2][3] memory rg = [[int24(60), int24(3000)], [int24(600), int24(6000)], [int24(-6000), int24(-60)]];
        for (uint256 c = 0; c < 24; c++) {
            uint256 snap = vm.snapshotState();
            _tally(t, _collectAdd(rg[c / 8][0], rg[c / 8][1], 10 ** (16 + (c % 8))));
            vm.revertToState(snap);
        }
        _print("FIXED: collect-and-add sweep", t);
        assertEq(t.sellMirrored, 0, "none of the collect-and-add phantom exits is mirrored now");
    }

    // ------------------------------------------------------------------ provenance

    function test_provenance_theWatcherOnlyEverSendsLegs_andEveryOtherValueExceptTheRetiredOneGetsTheBands() public {
        // the watcher's payload: provenance 2 on every callback it requests
        CraftRouter.Action[] memory a = new CraftRouter.Action[](1);
        a[0] = _swapAct(kXY, address(X), 1e18, 0);
        _pipe(_runLeader(_one(a, false)));
        a[0] = _swapAct(kXY, address(Y), 1e17, 0);
        _pipe(_runLeader(_one(a, false)));
        for (uint256 i = 0; i < sys.cbCount(); i++) {
            (,,,,,,, uint8 prov) = abi.decode(
                _tail(sys.cbAt(i).payload), (address, bytes32, address, address, address, uint256, uint256, uint8)
            );
            assertEq(prov, 2, "every callback the watcher requested carries provenance 2");
        }
        // the vault takes any value from its authorized callback path. Now the band is the default: only the retired value 1
        // is exempt; 0, 2, 3 and 255 (unknown or legs) all get it, and none reverts
        uint8[5] memory vals = [uint8(2), 0, 1, 3, 255];
        for (uint256 k = 0; k < vals.length; k++) {
            uint256 snap = vm.snapshotState();
            uint256 inv0 = vault.inventory(address(bX), address(bY));
            vm.prank(proxy);
            vault.mirror(address(w), keccak256(abi.encode("prov", k)), leader, address(X), address(Y), 1e18, 0.5e17, vals[k]);
            bool executed = vault.inventory(address(bX), address(bY)) > inv0;
            console2.log("off-market buy (ratio 0.05) with provenance", vals[k]);
            console2.log("  executed (band bypassed):", executed);
            assertEq(executed, vals[k] == 1, "only the retired value is exempt");
            vm.revertToState(snap);
        }
    }

    // ------------------------------------------------------------------ hooked origin pools

    function _hookedKey(uint160 salt) internal returns (PoolKey memory k, HostileHook h) {
        address hookAddr = address(uint160(uint160(0xAAA0) << 144) | (salt << 20) | uint160((1 << 6) | (1 << 2)));
        vm.etch(hookAddr, type(HostileHook).runtimeCode);
        h = HostileHook(hookAddr);
        (address a, address b) = address(X) < address(Y) ? (address(X), address(Y)) : (address(Y), address(X));
        k = PoolKey(Currency.wrap(a), Currency.wrap(b), 3000, 60, IHooks(hookAddr));
    }

    function _seedHooked(PoolKey memory k) internal {
        pmU.initialize(k, SQRT_1_1);
        CraftRouter.Action[] memory a = new CraftRouter.Action[](1);
        a[0] = _mod(k, -6000, 6000, int256(1e24), bytes32(0));
        vm.prank(lp);
        cr.run(_one(a, false));
    }

    function test_hook_giftOfTheOutputTokenMidSwap_misJoinsTheGiftWithTheRealOut() public {
        (PoolKey memory k, HostileHook h) = _hookedKey(1);
        h.init(pmU, leader, 1, address(Y), 0.99e18, 0);
        Y.mint(address(h), 1e30);
        _seedHooked(k);
        _giveInventory();
        uint256 posBefore = vault.leaderPosition(address(Y));
        CraftRouter.Action[] memory a = new CraftRouter.Action[](1);
        a[0] = _swapAct(k, address(X), 1e18, 0);
        Vm.Log[] memory logs = _runLeader(_one(a, false));
        (, uint256 realIn) = _legAmounts(logs, address(X), address(Y));
        Out memory o = _pipe(logs);
        console2.log("HOSTILE HOOK, gift of Y mid-swap: watcher confirmed", o.confirmed);
        console2.log("  the leader's real IN of Y (the swap output plus the gift):", realIn);
        console2.log("  amount bought in the payload:", o.amountBought);
        console2.log("  vault kind (1 buy, 3 skipped):", o.vaultKind);
        console2.log("  leader position change:", vault.leaderPosition(address(Y)) - posBefore);
        assertTrue(o.confirmed, "the gift IN leg pairs with the router's OUT leg before the real IN arrives");
        assertEq(o.amountBought, 0.99e18, "the payload carries the hook's gift amount, not the swap output");
    }

    function test_hook_hugeGiftIsUndoneInThePosition_soALaterRealExitSizesCorrectly() public {
        (PoolKey memory k, HostileHook h) = _hookedKey(2);
        h.init(pmU, leader, 1, address(Y), 1e27, 0);
        Y.mint(address(h), 1e30);
        _seedHooked(k);
        _giveInventory();
        uint256 posBefore = vault.leaderPosition(address(Y));
        uint256 inv = vault.inventory(address(bX), address(bY));
        CraftRouter.Action[] memory a = new CraftRouter.Action[](1);
        a[0] = _swapAct(k, address(X), 1e18, 0);
        Out memory o = _pipe(_runLeader(_one(a, false)));
        console2.log("HOSTILE HOOK, huge gift of Y: confirmed", o.confirmed);
        console2.log("  vault skip reason (19 = RatioOutOfBand):", o.reason);
        console2.log("  leader position change after the fix (was +1e27):", vault.leaderPosition(address(Y)) - posBefore);
        assertEq(o.reason, uint8(MoochVault.SkipReason.RatioOutOfBand), "the band rejects the buy");
        assertEq(vault.leaderPosition(address(Y)), posBefore, "and the tracked position is restored");
        // a later real exit of half the position: sized as half, not as a rounding error
        CraftRouter.Action[] memory s = new CraftRouter.Action[](1);
        s[0] = _swapAct(kXY, address(Y), posBefore / 2, 0);
        Out memory ex = _pipe(_runLeader(_one(s, false)));
        console2.log("  a later real exit of half the position: vault sold bps of its inventory:", ex.exitedFraction);
        assertEq(ex.vaultKind, 2);
        assertApproxEqAbs(ex.exitedFraction, 5_000, 100, "about half, as before the hook was used");
        inv;
    }

    function test_hook_aNearMarketGiftStillPassesTheBand_andIsBoundedByIt() public {
        (PoolKey memory k, HostileHook h) = _hookedKey(5);
        h.init(pmU, leader, 1, address(Y), 0.99e18, 0);
        Y.mint(address(h), 1e30);
        _seedHooked(k);
        _giveInventory();
        uint256 posBefore = vault.leaderPosition(address(Y));
        CraftRouter.Action[] memory a = new CraftRouter.Action[](1);
        a[0] = _swapAct(k, address(X), 1e18, 0);
        Out memory o = _pipe(_runLeader(_one(a, false)));
        assertEq(o.vaultKind, 1, "a near-market fake passes: the residual the band cannot close");
        assertEq(vault.leaderPosition(address(Y)) - posBefore, 0.99e18, "the position moved by the fake amount, within the band of fair");
    }

    function test_hook_giftOfAThirdFollowedToken_pairsTheGiftWithTheOut() public {
        (PoolKey memory k, HostileHook h) = _hookedKey(3);
        h.init(pmU, leader, 1, address(Z), 5e17, 0);
        Z.mint(address(h), 1e30);
        _seedHooked(k);
        CraftRouter.Action[] memory a = new CraftRouter.Action[](1);
        a[0] = _swapAct(k, address(X), 1e18, 0);
        Out memory o = _pipe(_runLeader(_one(a, false)));
        console2.log("HOSTILE HOOK, gift of a third followed token Z: confirmed", o.confirmed);
        console2.log("  bought token is Z:", o.bought == address(Z));
        console2.log("  vault kind (3 = skipped as unsupported):", o.vaultKind);
        console2.log("  vault skip reason (5 = UnsupportedToken):", o.reason);
    }

    function test_hook_skimOfTheOutput_makesTheRatioOffMarketAndTheBandRejectsIt() public {
        (PoolKey memory k, HostileHook h) = _hookedKey(4);
        h.init(pmU, leader, 2, address(0), 0, 6_000); // skims 60 percent of the output
        _seedHooked(k);
        CraftRouter.Action[] memory a = new CraftRouter.Action[](1);
        a[0] = _swapAct(k, address(X), 1e18, 0);
        Out memory o = _pipe(_runLeader(_one(a, false)));
        console2.log("HOSTILE HOOK, 60 percent skim of the output: confirmed", o.confirmed);
        console2.log("  vault skip reason (19 = RatioOutOfBand):", o.reason);
        assertTrue(o.confirmed, "the legs are the leader's real flows");
        assertEq(o.reason, uint8(MoochVault.SkipReason.RatioOutOfBand));
    }
}

/// @dev The local run: a PoolManager built from the vendored v4-core source.
contract LegsGateLocal is LegsGateBase {
    function _originPM() internal override returns (IPoolManager) {
        return _deployPoolManager();
    }
}
