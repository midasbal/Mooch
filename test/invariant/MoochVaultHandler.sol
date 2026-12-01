// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.29;

import {Vm} from "forge-std/Vm.sol";
import {CommonBase} from "forge-std/Base.sol";
import {StdUtils} from "forge-std/StdUtils.sol";
import {FullMath} from "v4-core/libraries/FullMath.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {Currency} from "v4-core/types/Currency.sol";

import {MoochVault} from "../../src/MoochVault.sol";
import {PROVENANCE_DIRECT, PROVENANCE_LEGS} from "../../src/interfaces/IMoochVault.sol";
import {MockERC20} from "../utils/MockERC20.sol";
import {MockCallbackProxy} from "../utils/MockCallbackProxy.sol";
import {PriceTool} from "../utils/PriceTool.sol";
import {SwapProbe} from "../utils/SwapProbe.sol";
import {TestRouter} from "../utils/TestRouter.sol";

/// @dev A token that records, in storage, every transfer made BY the watched account. Storage (unlike recorded EVM logs)
///      rolls back with a reverted frame, so the ledger holds only transfers that really happened.
contract TrackedERC20 is MockERC20 {
    struct Out {
        address to;
        uint256 amount;
    }

    address public watched;
    bool public frozen; // while set, the watched account cannot send: a paused token
    Out[] public outs;

    constructor(string memory s) MockERC20(s, s, 18) {}

    function watch(address who) external {
        watched = who;
    }

    function setFrozen(bool on) external {
        frozen = on;
    }

    function outCount() external view returns (uint256) {
        return outs.length;
    }

    function transfer(address to, uint256 amount) external override returns (bool) {
        if (msg.sender == watched) {
            require(!frozen, "frozen");
            outs.push(Out(to, amount));
        }
        _move(msg.sender, to, amount);
        return true;
    }
}

/// @dev Drives the vault through random sequences against a real v4 PoolManager and checks every step. Violations are
///      recorded in `violation` rather than asserted, so the invariant reports them whatever `fail_on_revert` is set to.
contract MoochVaultHandler is CommonBase, StdUtils {
    bytes32 internal constant MIRRORED_SIG =
        keccak256("Mirrored(bytes32,bool,address,address,uint256,uint256,bool,uint8)");
    bytes32 internal constant SKIPPED_SIG = keccak256("Skipped(bytes32,uint8,address,address,uint8)");
    bytes32 internal constant RESIDUAL_SIG = keccak256("ExitResidual(bytes32,address,address,uint256)");
    /// @dev The size of the probe swap, and the smallest exit request for which a fill is demanded.
    uint256 internal constant PROBE = 1e12;
    bytes32 internal constant ETH_LOW_SIG = keccak256("EthLow(uint256,uint256)");
    uint256 internal constant NONE = type(uint256).max;

    /// @dev The handler's own verdict on a first-delivery, attributable fill, reached from pre-trade state before the
    ///      vault is called. `Edge` is too close to a band boundary (or too small) to judge without copying the vault's
    ///      rounding; there the vault's report is followed.
    enum Verdict {
        NotAttributable,
        Sell,
        NoPool,
        OutOfBand,
        InBand,
        Edge,
        Unjudgeable,
        TokenSale // one token for another (or into a removed base)
    }

    /// @dev What the handler works out about a sale into a base before the vault sees it.
    struct ExitPre {
        uint256 b; // base index
        uint256 t; // token index
        uint256 invBefore;
        uint256 owed; // carried from earlier exits
        uint256 requested;
        uint256 sqrtBefore;
        uint256 floorBps; // 10_000 less the exit tolerance
        uint256 leaderFloorBps;
        bool mustSell; // some part of the request could be sold above the floor
        bool frozenIn; // the vault cannot send the token
    }

    /// @dev What was true just before a delivery.
    struct Pre {
        Verdict verdict;
        bool enabled;
        bool exitOnly;
        bool latched;
        bool noRoom; // no base balance, no exposure room or no window room
        bool ethFlag;
        ExitPre x;
    }

    struct Env {
        MoochVault vault;
        IPoolManager pm;
        TestRouter router;
        address proxy;
        address watcher;
        address owner;
        address leader;
        address marketMaker; // holds and has approved all tokens to the router
        PriceTool tool;
        SwapProbe probe;
        TrackedERC20[4] toks; // 0 = WETH (base), 1 = USD (base), 2 = A, 3 = B
        address[4] remotes; // origin-chain address of each, same order
        PoolKey[3] pools; // (WETH, A), (USD, A), (WETH, B)
    }

    struct Payload {
        bytes32 txh;
        address leader;
        address sold;
        address bought;
        uint256 amountSold;
        uint256 amountBought;
        uint8 provenance;
    }

    struct Snap {
        uint256[4] bal;
        uint256[4] outs;
        uint256[3][2] inv; // [base][token]; token index 0 = A, 1 = B, 2 = unused
        uint256 pos2; // leader position of remote A
        uint256 pos3; // leader position of remote B
        uint256 eth;
        uint256 ownerEth;
        uint256 proxyEth;
    }

    Env internal e;

    // ------------------------------------------------------------------ ghosts

    string public violation;
    mapping(address remote => uint256) public ghostPosition;
    mapping(bytes32 => uint256) public mirroredTimes;
    mapping(address remote => bool) public ghostBaseActive;
    mapping(address remoteToken => mapping(address remoteBase => bool)) public ghostPool;
    /// @dev Out-of-band buys after which the tracked position had moved. Must stay zero.
    uint256 public outOfBandAdvances;
    /// @dev What each (base, token) pair still owes to exits, by the handler's own model of partial fills.
    mapping(address localBase => mapping(address localToken => uint256)) public ghostBacklog;
    /// @dev Each pool's liquidity now: 0 = as seeded, 1 = thinned (exits fill in part), 2 = pulled.
    uint8[3] public depth;
    bool internal starvedNow;
    bytes32[] public sentTxs;
    uint256 internal nonce;

    // reach counters
    uint256 public nCalls;
    uint256 public nBuys;
    uint256 public nExits;
    uint256 public nBandBuys;
    uint256 public nBandExits;
    uint256 public nReplays;
    uint256 public nReplaysOfMirrored;
    uint256 public nStarvedReverts;
    uint256 public nUnauthorized;
    uint256 public nOwnerWithdrawTokens;
    uint256 public nOwnerWithdrawEth;
    uint256 public nWithdrawClampedInventory;
    uint256 public nInventoryZeroed;
    uint256 public nCallbackPayments;
    uint256 public nLimitChanges;
    uint256 public nPauses;
    uint256 public nRouteToggles;
    uint256 public nMarketMoves;
    uint256 public nOutOfBand;
    uint256 public nOutOfBandFrozen;
    uint256 public nOutOfBandExitOnly;
    uint256 public nOutOfBandLatched;
    uint256 public nOutOfBandNoRoom;
    uint256 public nInBandTracked;
    uint256 public nInBandTrackedNotBought;
    uint256 public nNoPoolBuys;
    uint256 public nEdge;
    uint256 public nUnjudgeable;
    uint256 public nCapacityExits;
    uint256 public nCarryDropped;
    uint256 public nCoverDebtPaid;
    uint256 public nCoverDebtShort;
    uint256 public nEthLowEvents;
    uint256 public nResets;
    uint256 public nExitsAttempted;
    uint256 public nPartialExits;
    uint256 public nAttemptsSoldNothing;
    uint256 public nMustSell;
    uint256 public nCatchUps;
    uint256 public nBoundaryChecks;
    uint256 public nResidualReports;
    uint256 public nTokenSales;
    uint256 public nLiquidityPulls;
    uint256[21] public skips;

    constructor(Env memory env) {
        e.vault = env.vault;
        e.pm = env.pm;
        e.router = env.router;
        e.proxy = env.proxy;
        e.watcher = env.watcher;
        e.owner = env.owner;
        e.leader = env.leader;
        e.marketMaker = env.marketMaker;
        e.tool = env.tool;
        e.probe = env.probe;
        for (uint256 i = 0; i < 4; i++) {
            e.toks[i] = env.toks[i];
            e.remotes[i] = env.remotes[i];
        }
        for (uint256 i = 0; i < 3; i++) {
            e.pools[i] = env.pools[i];
        }
        ghostBaseActive[env.remotes[0]] = true;
        ghostBaseActive[env.remotes[1]] = true;
        ghostPool[env.remotes[2]][env.remotes[0]] = true;
        ghostPool[env.remotes[2]][env.remotes[1]] = true;
        ghostPool[env.remotes[3]][env.remotes[0]] = true;
    }

    function _violate(string memory what) internal {
        if (bytes(violation).length == 0) violation = what;
    }

    function _check(bool ok, string memory what) internal {
        if (!ok) _violate(what);
    }

    // ------------------------------------------------------------------ leader swaps through the callback path

    function leaderBuy(uint256 s) external {
        nCalls++;
        _deliver(_buyPayload(s), s);
    }

    /// @dev A second entry so buys are drawn often enough to keep inventory around.
    function leaderBuyAgain(uint256 s) external {
        nCalls++;
        _deliver(_buyPayload(uint256(keccak256(abi.encode(s, "again")))), s);
    }

    function leaderExit(uint256 s) external {
        nCalls++;
        _deliver(_exitPayload(s), s);
    }

    function leaderExitAgain(uint256 s) external {
        nCalls++;
        _deliver(_exitPayload(uint256(keccak256(abi.encode(s, "again")))), s);
    }

    /// @dev Re-send an earlier leader transaction hash with a fresh payload (a different, possibly executable, trade).
    function replay(uint256 pick, uint256 s) external {
        nCalls++;
        if (sentTxs.length == 0) return;
        Payload memory p = s & 1 == 0 ? _buyPayload(s) : _exitPayload(s);
        p.txh = sentTxs[pick % sentTxs.length];
        nReplays++;
        if (mirroredTimes[p.txh] != 0) nReplaysOfMirrored++;
        _deliver(p, s);
    }

    function _r(uint256 s, uint256 salt) internal pure returns (uint256) {
        return uint256(keccak256(abi.encode(s, salt)));
    }

    /// @dev Base side and token side of a payload. Mostly configured pairs; sometimes a pair with no pool or two bases.
    function _pair(uint256 s) internal view returns (uint256 b, uint256 t) {
        uint256 x = _r(s, 1) % 100;
        if (x < 45) (b, t) = (0, 2);
        else if (x < 65) (b, t) = (1, 2);
        else if (x < 94) (b, t) = (0, 3);
        else if (x < 97) (b, t) = (1, 3); // no pool
        else (b, t) = (0, 1); // base to base

        // prefer a pair that holds inventory, so exits find something to sell
        if (_r(s, 2) % 100 < 60) {
            if (x >= 45 && x < 65 && _inv(1, 2) == 0 && _inv(0, 2) != 0) (b, t) = (0, 2);
            else if (x < 45 && _inv(0, 2) == 0 && _inv(0, 3) != 0) (b, t) = (0, 3);
        }
    }

    function _inv(uint256 b, uint256 t) internal view returns (uint256) {
        return e.vault.inventory(address(e.toks[b]), address(e.toks[t]));
    }

    /// @dev This pool's pre-trade spot value of `amount` of `tokenIn`, computed independently of the vault.
    function _spot(address tokenIn, address tokenOut, uint256 amount) internal view returns (uint256) {
        for (uint256 i = 0; i < 3; i++) {
            address c0 = Currency.unwrap(e.pools[i].currency0);
            address c1 = Currency.unwrap(e.pools[i].currency1);
            if ((c0 == tokenIn && c1 == tokenOut) || (c1 == tokenIn && c0 == tokenOut)) {
                bytes32 slot = keccak256(abi.encodePacked(keccak256(abi.encode(e.pools[i])), bytes32(uint256(6))));
                uint256 sq = uint256(e.pm.extsload(slot)) & ((1 << 160) - 1);
                if (tokenIn == c0) return FullMath.mulDiv(FullMath.mulDiv(amount, sq, 1 << 96), sq, 1 << 96);
                return FullMath.mulDiv(FullMath.mulDiv(amount, 1 << 96, sq), 1 << 96, sq);
            }
        }
        return amount; // no pool for the pair: any price will do
    }

    /// @dev The leader's received amount: `factorBps` of local spot. Saturates, because after an extreme price move or a
    ///      very large fill the value may not fit 256 bits (a handler limitation, not a vault one).
    function _fill(address tokenIn, address tokenOut, uint256 amount, uint256 factorBps)
        internal
        view
        returns (uint256)
    {
        try this.fairFill(tokenIn, tokenOut, amount, factorBps) returns (uint256 v) {
            return v;
        } catch {
            return type(uint128).max;
        }
    }

    function fairFill(address tokenIn, address tokenOut, uint256 amount, uint256 factorBps)
        external
        view
        returns (uint256)
    {
        return FullMath.mulDiv(_spot(tokenIn, tokenOut, amount), factorBps, 10_000);
    }

    /// @dev The leader's fill relative to local spot, in bps: mostly executable, then inside the band but past the slippage
    ///      floor, then well outside the band.
    function _factor(uint256 s, bool isBuy) internal pure returns (uint256) {
        uint256 x = _r(s, 3) % 100;
        uint256 y = _r(s, 4);
        if (x < 58) return isBuy ? 9_700 + y % 340 : 9_500 + y % 900;
        if (x < 72) return 8_100 + y % 3_800;
        if (x < 86) return 100 + y % 7_700; // far below
        return 12_300 + y % 40_000; // far above
    }

    function _size(uint256 s) internal pure returns (uint256) {
        uint256 x = _r(s, 5) % 100;
        uint256 y = _r(s, 6);
        if (x < 3) return 1 + y % 1_000; // dust
        if (x < 4) return uint256(type(uint128).max) - y % 1e18; // the largest amount a v4 leg can carry
        if (x < 55) return 1e14 + y % 2e17;
        return 2e17 + y % 3e18; // often above the per-trade cap
    }

    function _meta(uint256 s) internal view returns (bytes32 txh, address who, uint8 prov) {
        txh = keccak256(abi.encode("leader tx", nonce, s));
        who = _r(s, 7) % 100 < 2 ? address(0xBAD) : e.leader;
        uint256 x = _r(s, 8) % 100;
        prov = x < 90 ? PROVENANCE_LEGS : x < 94 ? PROVENANCE_DIRECT : uint8(_r(s, 9));
    }

    function _buyPayload(uint256 s) internal returns (Payload memory p) {
        nonce++;
        (uint256 b, uint256 t) = _pair(s);
        (p.txh, p.leader, p.provenance) = _meta(s);
        p.sold = e.remotes[b];
        p.bought = e.remotes[t];
        p.amountSold = _size(s);
        p.amountBought = _fill(address(e.toks[b]), address(e.toks[t]), p.amountSold, _factor(s, true));
        if (_r(s, 10) % 100 < 1) p.amountBought = 0;
    }

    function _exitPayload(uint256 s) internal returns (Payload memory p) {
        nonce++;
        (uint256 b, uint256 t) = _pair(s);
        (p.txh, p.leader, p.provenance) = _meta(s);
        p.sold = e.remotes[t];
        p.bought = e.remotes[b];
        // sometimes the leader swaps the token for the other token
        if (t >= 2 && _r(s, 15) % 100 < 8) {
            b = t == 2 ? 3 : 2;
            p.bought = e.remotes[b];
        }
        uint256 pos = e.vault.leaderPosition(e.remotes[t]);
        uint256 x = _r(s, 11) % 100;
        if (pos == 0) p.amountSold = _size(s);
        else if (x < 25) p.amountSold = pos;
        else if (x < 33) p.amountSold = pos > type(uint256).max - 1e18 ? pos : pos + _r(s, 12) % 1e18;
        else if (x < 36) p.amountSold = 1 + _r(s, 12) % 1_000;
        else p.amountSold = 1 + FullMath.mulDiv(pos, 1 + _r(s, 12) % 9_999, 10_000);
        p.amountBought = _fill(address(e.toks[t]), address(e.toks[b]), p.amountSold, _factor(s, false));
    }

    function _local(address remote) internal view returns (address) {
        for (uint256 i = 0; i < 4; i++) {
            if (e.remotes[i] == remote) return address(e.toks[i]);
        }
        return address(0);
    }

    function _attributable(Payload memory p) internal view returns (bool) {
        return p.leader == e.leader && p.amountSold != 0 && p.amountBought != 0
            && ghostBaseActive[p.sold] != ghostBaseActive[p.bought];
    }

    function _verdict(Payload memory p) internal view returns (Verdict) {
        if (p.leader == e.leader && p.amountSold != 0 && p.amountBought != 0) {
            if (!ghostBaseActive[p.sold] && !ghostBaseActive[p.bought]) return Verdict.TokenSale;
        }
        if (!_attributable(p)) return Verdict.NotAttributable;
        if (!ghostBaseActive[p.sold]) return Verdict.Sell;
        if (!ghostPool[p.bought][p.sold]) return Verdict.NoPool;
        uint256 band = p.provenance == PROVENANCE_DIRECT ? 0 : e.vault.refBandBps(p.sold);
        if (band == 0) return Verdict.InBand;
        uint256 pool = _poolIndex(_local(p.sold), _local(p.bought));
        if (_thinnerThanOneTrade(p.sold, _local(p.sold), _local(p.bought), pool)) return Verdict.Unjudgeable;
        try this.fairFill(_local(p.sold), _local(p.bought), p.amountSold, 10_000) returns (uint256 q) {
            if (q > type(uint240).max) return Verdict.Edge;
            // one basis point plus two units either side of each edge is left unjudged
            uint256 tol = q / 10_000 + 2;
            uint256 lo = q * (10_000 - band) / 10_000;
            uint256 hi = q * (10_000 + band) / 10_000;
            if (p.amountBought + tol < lo || p.amountBought > hi + tol) return Verdict.OutOfBand;
            if (p.amountSold < 1e6 || q < 1e6) return Verdict.Edge;
            if (p.amountBought >= lo + tol && p.amountBought + tol <= hi) return Verdict.InBand;
            return Verdict.Edge;
        } catch {
            return Verdict.Unjudgeable;
        }
    }

    /// @dev The thin-pool rule: the base token's side of the pool's active virtual reserve is below the per-trade cap. In
    ///      v4 terms that reserve is L / sqrtP for currency0 and L * sqrtP for currency1.
    function _thinnerThanOneTrade(address remoteBase, address base, address token, uint256 pool)
        internal
        view
        returns (bool)
    {
        uint256 active = StateLibrary.getLiquidity(e.pm, e.pools[pool].toId());
        uint256 sq = _sqrtOf(pool);
        uint256 reserve = base < token ? FullMath.mulDiv(active, 1 << 96, sq) : FullMath.mulDiv(active, sq, 1 << 96);
        (,,,,,, uint256 perTradeCap,,,,,) = e.vault.limits(remoteBase);
        return reserve < perTradeCap;
    }

    function _pre(Payload memory p) internal view returns (Pre memory pre) {
        pre.verdict = _verdict(p);
        pre.enabled = e.vault.enabled();
        pre.exitOnly = e.vault.exitOnly();
        pre.ethFlag = e.vault.ethLowSignalled();
        if (pre.verdict != Verdict.NotAttributable && pre.verdict != Verdict.Sell && pre.verdict != Verdict.TokenSale) {
            MoochVault.BuyControls memory c = e.vault.buyControls(p.sold);
            pre.latched = c.breakerTripped || c.drawdownTripped;
            pre.noRoom = c.exposureRoom == 0 || c.windowRemaining == 0
                || MockERC20(_local(p.sold)).balanceOf(address(e.vault)) == 0;
        }
    }

    function _poolIndex(address a, address b) internal view returns (uint256) {
        for (uint256 i = 0; i < 3; i++) {
            address c0 = Currency.unwrap(e.pools[i].currency0);
            address c1 = Currency.unwrap(e.pools[i].currency1);
            if ((c0 == a && c1 == b) || (c0 == b && c1 == a)) return i;
        }
        return 3;
    }

    function _sqrtOf(uint256 pool) internal view returns (uint256) {
        (uint160 sq,,,) = StateLibrary.getSlot0(e.pm, e.pools[pool].toId());
        return sq;
    }

    /// @dev The value of `amount` of `tokenIn` at sqrt price `sq`.
    function _valueAt(uint256 sq, address tokenIn, address tokenOut, uint256 amount) internal pure returns (uint256) {
        if (tokenIn < tokenOut) return FullMath.mulDiv(FullMath.mulDiv(amount, sq, 1 << 96), sq, 1 << 96);
        return FullMath.mulDiv(FullMath.mulDiv(amount, 1 << 96, sq), 1 << 96, sq);
    }

    /// @dev For a sale into a base: what the specification says the exit should ask for, and whether any of it could be
    ///      sold above the floor, found by really swapping a tiny amount and reverting.
    function _preExit(Payload memory p, ExitPre memory x) internal {
        x.b = p.bought == e.remotes[0] ? 0 : 1;
        x.t = p.sold == e.remotes[2] ? 2 : p.sold == e.remotes[3] ? 3 : 4;
        if (x.t == 4 || !ghostPool[p.sold][p.bought]) return;
        address token = address(e.toks[x.t]);
        address base = address(e.toks[x.b]);
        x.invBefore = _inv(x.b, x.t);
        x.owed = ghostBacklog[base][token];
        if (x.owed > x.invBefore) x.owed = x.invBefore;
        uint256 position = ghostPosition[p.sold];
        if (position == 0) {
            x.requested = x.invBefore;
        } else {
            uint256 fraction = p.amountSold >= position ? 1e18 : FullMath.mulDiv(p.amountSold, 1e18, position);
            x.requested = x.owed + FullMath.mulDiv(x.invBefore - x.owed, fraction, 1e18);
        }
        uint256 pool = _poolIndex(token, base);
        x.sqrtBefore = _sqrtOf(pool);
        (,,,, uint16 exitSlip, uint16 leaderFloor,,,,,,) = e.vault.limits(p.bought);
        x.floorBps = 10_000 - exitSlip;
        x.leaderFloorBps = leaderFloor;
        x.frozenIn = e.toks[x.t].frozen();
        if (x.requested < PROBE || x.frozenIn) return;
        (uint256 spent, uint256 got) = e.probe.quote(e.pools[pool], token < base, PROBE);
        if (spent == 0 || got == 0) return;
        try this.floorValue(x, token, base, spent, p.amountSold, p.amountBought, 3) returns (uint256 needed) {
            x.mustSell = needed >= 1e6 && got >= needed;
        } catch {}
    }

    /// @dev The least a sale of `spent` must receive: the tighter of the spot floor and the leader floor, plus `marginBps`.
    function floorValue(
        ExitPre memory x,
        address token,
        address base,
        uint256 spent,
        uint256 leaderSold,
        uint256 leaderBought,
        uint256 marginBps
    ) external pure returns (uint256 needed) {
        needed = _valueAt(x.sqrtBefore, token, base, spent) * (x.floorBps + marginBps) / 10_000;
        if (x.leaderFloorBps != 0) {
            uint256 theirs = FullMath.mulDiv(spent, leaderBought, leaderSold);
            theirs = FullMath.mulDiv(theirs, 10_000 - x.leaderFloorBps + marginBps, 10_000);
            if (theirs > needed) needed = theirs;
        }
    }

    function _snap() internal view returns (Snap memory q) {
        for (uint256 i = 0; i < 4; i++) {
            q.bal[i] = e.toks[i].balanceOf(address(e.vault));
            q.outs[i] = e.toks[i].outCount();
        }
        for (uint256 b = 0; b < 2; b++) {
            q.inv[b][0] = _inv(b, 2);
            q.inv[b][1] = _inv(b, 3);
        }
        q.pos2 = e.vault.leaderPosition(e.remotes[2]);
        q.pos3 = e.vault.leaderPosition(e.remotes[3]);
        q.eth = address(e.vault).balance;
        q.ownerEth = e.owner.balance;
        q.proxyEth = e.proxy.balance;
    }

    /// @dev No token left the vault, no token balance moved, and the inventory ledger is as before.
    function _checkNothingMoved(Snap memory a, string memory what) internal {
        Snap memory z = _snap();
        for (uint256 i = 0; i < 4; i++) {
            _check(z.bal[i] == a.bal[i] && z.outs[i] == a.outs[i], what);
        }
        for (uint256 b = 0; b < 2; b++) {
            _check(z.inv[b][0] == a.inv[b][0] && z.inv[b][1] == a.inv[b][1], what);
        }
    }

    function _checkEth(Snap memory a, string memory what) internal {
        _check(
            address(e.vault).balance == a.eth && e.owner.balance == a.ownerEth && e.proxy.balance == a.proxyEth, what
        );
    }

    function _deliver(Payload memory p, uint256 s) internal {
        Snap memory a = _snap();
        bool wasProcessed = e.vault.processed(p.txh);
        // usually ample gas; sometimes a starved callback
        bool starved = _r(s, 13) % 100 < 6;
        starvedNow = starved;
        uint256 gasGiven = starved ? 120_000 + _r(s, 14) % 480_000 : 3_000_000;

        Pre memory pre = _pre(p);
        if (pre.verdict == Verdict.Sell) _preExit(p, pre.x);
        vm.recordLogs();
        vm.prank(e.proxy);
        try e.vault.mirror{gas: gasGiven}(
            e.watcher, p.txh, p.leader, p.sold, p.bought, p.amountSold, p.amountBought, p.provenance
        ) {
            if (!wasProcessed) sentTxs.push(p.txh);
            _afterMirror(p, a, pre, wasProcessed, vm.getRecordedLogs());
        } catch {
            vm.getRecordedLogs();
            _check(starved, "liveness: mirror reverted with ample gas");
            nStarvedReverts++;
            _checkNothingMoved(a, "reverted mirror moved tokens");
            _check(e.vault.processed(p.txh) == wasProcessed, "reverted mirror changed processed");
            _check(
                e.vault.leaderPosition(e.remotes[2]) == a.pos2 && e.vault.leaderPosition(e.remotes[3]) == a.pos3,
                "reverted mirror changed a position"
            );
        }
        _checkEth(a, "mirror moved ETH");
    }

    function _afterMirror(Payload memory p, Snap memory a, Pre memory pre, bool wasProcessed, Vm.Log[] memory logs)
        internal
    {
        uint256 found;
        uint256 at;
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].emitter != address(e.vault)) continue;
            if (logs[i].topics[0] == MIRRORED_SIG || logs[i].topics[0] == SKIPPED_SIG) {
                found++;
                at = i;
            }
        }
        _check(found == 1, "mirror did not report exactly one outcome");
        if (found != 1) return;
        _check(e.vault.processed(p.txh), "delivered transaction not marked processed");

        bool mirrored = logs[at].topics[0] == MIRRORED_SIG;
        uint256 reason = mirrored ? NONE : uint256(logs[at].topics[2]);
        if (!mirrored) skips[reason]++;

        if (wasProcessed) {
            _check(reason == uint256(MoochVault.SkipReason.Duplicate), "replay not reported as Duplicate");
        } else {
            _check(reason != uint256(MoochVault.SkipReason.Duplicate), "first delivery reported as Duplicate");
        }

        if (mirrored) {
            mirroredTimes[p.txh]++;
            _check(mirroredTimes[p.txh] == 1, "leader transaction mirrored twice");
            _check(!wasProcessed, "processed transaction mirrored again");
            _checkSwapFlows(a, logs[at]);
        } else {
            _checkNothingMoved(a, "a skipped payload moved tokens or inventory");
        }

        _checkModes(pre, mirrored, logs[at]);
        _checkEthSignal(pre, logs);
        _checkPosition(p, a, pre, wasProcessed, reason);
        if (!wasProcessed && pre.verdict == Verdict.Sell) _checkExit(p, pre.x, mirrored, logs[at], reason, starvedNow);
        _checkResiduals(p, pre, wasProcessed, logs);
        _checkBacklogs();
    }

    /// @dev Reasons for which the vault refused the exit without trying it: nothing is carried.
    function _refused(uint256 reason) internal pure returns (bool) {
        return reason == uint256(MoochVault.SkipReason.Disabled)
            || reason == uint256(MoochVault.SkipReason.InvalidPayload)
            || reason == uint256(MoochVault.SkipReason.NotBasePair)
            || reason == uint256(MoochVault.SkipReason.UnsupportedToken)
            || reason == uint256(MoochVault.SkipReason.InsufficientInventory)
            || reason == uint256(MoochVault.SkipReason.ZeroSize)
            || reason == uint256(MoochVault.SkipReason.RatioOutOfBand);
    }

    function _checkExit(
        Payload memory p,
        ExitPre memory x,
        bool mirrored,
        Vm.Log memory l,
        uint256 reason,
        bool starved
    ) internal {
        if (x.t == 4 || x.requested == 0 || (!mirrored && _refused(reason))) return;
        nExitsAttempted++;
        address token = address(e.toks[x.t]);
        address base = address(e.toks[x.b]);
        uint256 sold;
        if (mirrored) {
            uint256 received;
            (,, sold, received,,) = abi.decode(l.data, (bool, address, uint256, uint256, bool, uint8));
            _check(sold != 0 && sold <= x.requested, "an exit sold nothing as a fill, or more than it should ask for");
            // never below the floor, on what was actually sold
            _check(
                received + 2 >= this.floorValue(x, token, base, sold, p.amountSold, p.amountBought, 0),
                "an exit filled below its floor"
            );
            if (x.owed != 0) nCatchUps++;
            if (sold + 1 < x.requested) {
                nPartialExits++;
                _checkBoundary(p, x, sold, received);
            }
        } else {
            nAttemptsSoldNothing++;
            // nothing sold is acceptable only when nothing could be: or the callback was starved of gas
            if (x.mustSell) {
                _check(
                    starved && reason == uint256(MoochVault.SkipReason.CapacityExceeded),
                    "an exit sold nothing although a partial fill within the limit was possible"
                );
            }
        }
        if (x.mustSell) nMustSell++;
        // inventory falls by exactly the amount sold
        _check(_inv(x.b, x.t) == x.invBefore - sold, "inventory did not fall by exactly the amount sold");
        // what was asked and not sold is owed, except after a capacity failure, when nothing is carried at all
        bool capacity = !mirrored && reason == uint256(MoochVault.SkipReason.CapacityExceeded);
        if (capacity) {
            nCapacityExits++;
            if (x.owed != 0) nCarryDropped++;
        }
        ghostBacklog[base][token] = capacity ? 0 : x.requested - sold;
    }

    /// @dev A partial fill stops at the boundary: its average is at the floor, or the pool's liquidity ran out. Every pool
    ///      here is a single range of even liquidity.
    function _checkBoundary(Payload memory p, ExitPre memory x, uint256 sold, uint256 received) internal {
        uint256 pool = _poolIndex(address(e.toks[x.t]), address(e.toks[x.b]));
        if (sold < PROBE || StateLibrary.getLiquidity(e.pm, e.pools[pool].toId()) == 0) return;
        nBoundaryChecks++;
        uint256 atMost =
            this.floorValue(x, address(e.toks[x.t]), address(e.toks[x.b]), sold, p.amountSold, p.amountBought, 10);
        _check(received <= atMost + 2, "a partial exit stopped well short of its floor with liquidity left");
    }

    /// @dev After a leader sale that leaves the tracked position at zero, each base still holding the token is reported
    ///      once, with the amount held. No other delivery reports anything.
    function _checkResiduals(Payload memory p, Pre memory pre, bool wasProcessed, Vm.Log[] memory logs) internal {
        uint256 seen;
        uint256 expected;
        bool sale = !wasProcessed && (pre.verdict == Verdict.Sell || pre.verdict == Verdict.TokenSale);
        uint256 t = p.sold == e.remotes[2] ? 2 : p.sold == e.remotes[3] ? 3 : 4;
        if (sale && t != 4) {
            (, bool active) = e.vault.tokens(p.sold);
            if (active && ghostPosition[p.sold] == 0) {
                for (uint256 b = 0; b < 2; b++) {
                    if (_inv(b, t) != 0) expected++;
                }
            }
        }
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].emitter != address(e.vault) || logs[i].topics[0] != RESIDUAL_SIG) continue;
            seen++;
            (address base, uint256 amount) = abi.decode(logs[i].data, (address, uint256));
            address token = address(uint160(uint256(logs[i].topics[2])));
            _check(amount != 0 && amount == e.vault.inventory(base, token), "residual report differs from the holding");
        }
        nResidualReports += seen;
        _check(seen == expected, "residual reported when it should not be, or missed");
        if (pre.verdict == Verdict.TokenSale && !wasProcessed) nTokenSales++;
    }

    function _checkBacklogs() internal {
        for (uint256 b = 0; b < 2; b++) {
            for (uint256 t = 2; t < 4; t++) {
                _check(
                    e.vault.exitBacklog(address(e.toks[b]), address(e.toks[t]))
                        == ghostBacklog[address(e.toks[b])][address(e.toks[t])],
                    "exit backlog differs from the model"
                );
            }
        }
    }

    function _checkModes(Pre memory pre, bool mirrored, Vm.Log memory l) internal {
        if (!mirrored) return;
        (bool isBuy,,,,,) = abi.decode(l.data, (bool, address, uint256, uint256, bool, uint8));
        _check(pre.enabled, "a frozen vault traded");
        _check(!(pre.exitOnly && isBuy), "a buy was mirrored in exit-only mode");
    }

    /// @dev A delivery observes the balance once and never changes it: afterwards the flag matches the balance, and the
    ///      event fired exactly when the flag went up.
    function _checkEthSignal(Pre memory pre, Vm.Log[] memory logs) internal {
        uint256 events;
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].emitter == address(e.vault) && logs[i].topics[0] == ETH_LOW_SIG) events++;
        }
        nEthLowEvents += events;
        uint256 t = e.vault.ethLowThreshold();
        if (t == 0) {
            _check(events == 0, "EthLow with the signal off");
            return;
        }
        bool low = address(e.vault).balance < t;
        _check(e.vault.ethLowSignalled() == low, "EthLow flag does not match the balance after a delivery");
        _check(events == (low && !pre.ethFlag ? 1 : 0), "EthLow not exactly once per crossing");
    }

    /// @dev The only tokens that may leave on a mirrored trade: exactly the reported input, once, to the PoolManager.
    function _checkSwapFlows(Snap memory a, Vm.Log memory l) internal {
        address token = address(uint160(uint256(l.topics[2])));
        (bool isBuy, address base, uint256 amountIn, uint256 amountOut,,) =
            abi.decode(l.data, (bool, address, uint256, uint256, bool, uint8));
        if (isBuy) nBuys++;
        else nExits++;
        address tokenIn = isBuy ? base : token;
        address tokenOut = isBuy ? token : base;
        for (uint256 i = 0; i < 4; i++) {
            TrackedERC20 k = e.toks[i];
            uint256 made = k.outCount() - a.outs[i];
            uint256 want = a.bal[i];
            if (address(k) == tokenIn) {
                _check(made == 1, "swap: input token did not leave exactly once");
                if (made == 1) {
                    (address to, uint256 amt) = k.outs(a.outs[i]);
                    _check(to == address(e.pm), "token left the vault to someone other than the pool");
                    _check(amt == amountIn, "token outflow differs from the reported swap input");
                }
                want -= amountIn;
            } else {
                _check(made == 0, "a token that is not the swap input left the vault");
                if (address(k) == tokenOut) want += amountOut;
            }
            _check(k.balanceOf(address(e.vault)) == want, "swap: balance change differs from the reported amounts");
        }
    }

    /// @dev The independent model of the leader's position. A sell always lowers it. A buy raises it only when a pool is
    ///      configured and the handler's own verdict is in band, whatever then stops the trade.
    function _checkPosition(Payload memory p, Snap memory a, Pre memory pre, bool wasProcessed, uint256 reason)
        internal
    {
        bool bandReason = reason == uint256(MoochVault.SkipReason.RatioOutOfBand);
        if (bandReason) {
            _check(p.provenance != PROVENANCE_DIRECT, "band applied to the exempt provenance");
            _checkNothingMoved(a, "a band rejection moved tokens or inventory");
        }
        if (!wasProcessed && pre.verdict != Verdict.NotAttributable) {
            if (pre.verdict == Verdict.Sell || pre.verdict == Verdict.TokenSale) {
                if (bandReason) nBandExits++;
                uint256 before = ghostPosition[p.sold];
                ghostPosition[p.sold] = before > p.amountSold ? before - p.amountSold : 0;
            } else {
                _modelBuy(p, pre, reason);
            }
        }
        // all four: a removed base is an ordinary token to the position record until it is configured again
        for (uint256 i = 0; i < 4; i++) {
            _check(
                e.vault.leaderPosition(e.remotes[i]) == ghostPosition[e.remotes[i]],
                "leader position differs from the model"
            );
        }
    }

    function _modelBuy(Payload memory p, Pre memory pre, uint256 reason) internal {
        bool bandReason = reason == uint256(MoochVault.SkipReason.RatioOutOfBand);
        bool unjudgedReason = reason == uint256(MoochVault.SkipReason.MarketUnfillable)
            || reason == uint256(MoochVault.SkipReason.SwapFailed);
        Verdict v = pre.verdict;
        if (v == Verdict.OutOfBand) {
            nOutOfBand++;
            nBandBuys++;
            if (!pre.enabled) nOutOfBandFrozen++;
            if (pre.exitOnly) nOutOfBandExitOnly++;
            if (pre.latched) nOutOfBandLatched++;
            if (pre.noRoom) nOutOfBandNoRoom++;
            // the invariant, judged on the position alone, whatever skip path was taken
            if (e.vault.leaderPosition(p.bought) != ghostPosition[p.bought]) outOfBandAdvances++;
            _check(bandReason, "an out-of-band buy was not reported as RatioOutOfBand");
        } else if (v == Verdict.NoPool) {
            nNoPoolBuys++;
            _check(!bandReason, "band verdict reported for a buy with no configured pool");
        } else if (v == Verdict.Unjudgeable) {
            nUnjudgeable++;
            _check(bandReason || unjudgedReason, "an unjudgeable buy was not stopped at classification");
        } else {
            if (v == Verdict.InBand) _check(!bandReason, "an in-band buy was reported as RatioOutOfBand");
            // at an edge the vault's report decides; a buy it could not judge or rejected is not tracked
            bool tracked = v == Verdict.InBand || !bandReason;
            if (v == Verdict.Edge) nEdge++;
            if (tracked) {
                nInBandTracked++;
                if (reason != NONE) nInBandTrackedNotBought++;
                ghostPosition[p.bought] += p.amountBought;
            }
        }
    }

    // ------------------------------------------------------------------ everyone else

    /// @dev Strangers, the owner and the watcher try every way to make the vault trade or pay; the proxy tries to deliver
    ///      for the wrong reactive contract. All must revert and change nothing.
    function unauthorized(uint256 s) external {
        nCalls++;
        address[5] memory who = [e.owner, e.watcher, e.leader, address(e.pm), address(uint160(_r(s, 1)))];
        address sender = who[_r(s, 2) % 5];
        if (sender == e.proxy) return;
        Payload memory p = s & 1 == 0 ? _buyPayload(s) : _exitPayload(s);
        if (_r(s, 3) % 3 == 0 && sentTxs.length != 0) p.txh = sentTxs[_r(s, 4) % sentTxs.length];
        Snap memory a = _snap();
        bool wasProcessed = e.vault.processed(p.txh);
        uint256 kind = _r(s, 5) % 9;
        bool succeeded;
        if (kind == 0) {
            // not the callback proxy, naming the right reactive contract
            vm.prank(sender);
            try e.vault
            .mirror(e.watcher, p.txh, p.leader, p.sold, p.bought, p.amountSold, p.amountBought, p.provenance) {
                succeeded = true;
            } catch {}
        } else if (kind == 1) {
            // the proxy, but for another reactive contract
            address wrong = address(uint160(_r(s, 6)));
            if (wrong == e.watcher) return;
            vm.prank(e.proxy);
            try e.vault.mirror(wrong, p.txh, p.leader, p.sold, p.bought, p.amountSold, p.amountBought, p.provenance) {
                succeeded = true;
            } catch {}
        } else if (kind == 2) {
            vm.prank(sender);
            try e.vault.executeSwap(address(e.toks[0]), address(e.toks[2]), 3000, 1000, 1e15, 0, 0) {
                succeeded = true;
            } catch {}
        } else if (kind == 3) {
            if (sender == address(e.pm)) return; // the PoolManager only calls this on whoever unlocked it
            vm.prank(sender);
            try e.vault.unlockCallback(abi.encode(e.pools[0], true, uint256(1e15))) {
                succeeded = true;
            } catch {}
        } else if (kind >= 6) {
            if (sender == e.owner) sender = e.watcher;
            vm.prank(sender);
            if (kind == 6) {
                try e.vault.setExitOnly(!e.vault.exitOnly()) {
                    succeeded = true;
                } catch {}
            } else if (kind == 7) {
                try e.vault.setEthLowThreshold(1) {
                    succeeded = true;
                } catch {}
            } else {
                try e.vault.resetLeaderPosition(e.remotes[2]) {
                    succeeded = true;
                } catch {}
            }
        } else if (kind == 4) {
            if (sender == e.owner) sender = e.watcher;
            vm.prank(sender);
            try e.vault.withdraw(address(e.toks[_r(s, 7) % 4]), 1) {
                succeeded = true;
            } catch {}
        } else {
            vm.prank(sender);
            try e.vault.pay(1) {
                succeeded = true;
            } catch {}
        }
        _check(!succeeded, "an unauthorized call succeeded");
        nUnauthorized++;
        _checkNothingMoved(a, "an unauthorized call moved tokens or inventory");
        _checkEth(a, "an unauthorized call moved ETH");
        _check(e.vault.processed(p.txh) == wasProcessed, "an unauthorized call marked a transaction processed");
        _check(
            e.vault.leaderPosition(e.remotes[2]) == a.pos2 && e.vault.leaderPosition(e.remotes[3]) == a.pos3,
            "an unauthorized call changed a position"
        );
    }

    // ------------------------------------------------------------------ the owner

    function ownerWithdraw(uint256 s) external {
        nCalls++;
        Snap memory a = _snap();
        bool all = _r(s, 1) % 100 < 35;
        if (_r(s, 2) % 10 == 0) {
            uint256 amt = all ? a.eth : _bound(_r(s, 3), 0, a.eth);
            vm.prank(e.owner);
            e.vault.withdraw(address(0), amt);
            nOwnerWithdrawEth++;
            _check(
                address(e.vault).balance == a.eth - amt && e.owner.balance == a.ownerEth + amt
                    && e.proxy.balance == a.proxyEth,
                "ETH withdraw did not go to the owner"
            );
            _checkNothingMoved(a, "ETH withdraw moved tokens or inventory");
            return;
        }
        uint256 i = _r(s, 4) % 4;
        // prefer a mirrored token, where the inventory clamp has work to do
        if (_r(s, 5) % 100 < 60) i = 2 + i % 2;
        if (e.toks[i].frozen()) return;
        uint256 amount = all ? a.bal[i] : _bound(_r(s, 3), 0, a.bal[i] / (1 + _r(s, 6) % 4));
        vm.prank(e.owner);
        e.vault.withdraw(address(e.toks[i]), amount);
        nOwnerWithdrawTokens++;
        if (i >= 2) {
            for (uint256 b = 0; b < 2; b++) {
                uint256 taken = a.inv[b][i - 2] - _inv(b, i);
                uint256 owed = ghostBacklog[address(e.toks[b])][address(e.toks[i])];
                ghostBacklog[address(e.toks[b])][address(e.toks[i])] = owed > taken ? owed - taken : 0;
            }
            _checkBacklogs();
        }
        for (uint256 k = 0; k < 4; k++) {
            uint256 made = e.toks[k].outCount() - a.outs[k];
            if (k == i) {
                _check(made == 1, "withdraw: not exactly one transfer");
                if (made == 1) {
                    (address to, uint256 amt) = e.toks[k].outs(a.outs[k]);
                    _check(to == e.owner && amt == amount, "withdraw: tokens did not go to the owner as requested");
                }
                _check(e.toks[k].balanceOf(address(e.vault)) == a.bal[k] - amount, "withdraw: wrong balance change");
            } else {
                _check(made == 0 && e.toks[k].balanceOf(address(e.vault)) == a.bal[k], "withdraw moved another token");
            }
        }
        if (i >= 2 && (_inv(0, i) < a.inv[0][i - 2] || _inv(1, i) < a.inv[1][i - 2])) {
            nWithdrawClampedInventory++;
            if (_inv(0, i) + _inv(1, i) == 0) nInventoryZeroed++;
        }
        _check(
            e.vault.leaderPosition(e.remotes[2]) == a.pos2 && e.vault.leaderPosition(e.remotes[3]) == a.pos3,
            "withdraw changed a leader position"
        );
        _checkEth(a, "token withdraw moved ETH");
    }

    function _randomLimits(uint256 s) internal pure returns (MoochVault.Limits memory l) {
        l.maxSlippageBps = uint16(50 + _r(s, 1) % 451); // the real vault: at most 500, exits and so buys
        if (_r(s, 2) % 4 == 0) l.perTokenMaxSlippageBps = uint16(20 + _r(s, 3) % 481); // 20 to 500
        l.exitSlippageBps = uint16(l.maxSlippageBps + _r(s, 4) % (501 - l.maxSlippageBps));
        if (_r(s, 5) % 6 == 0) l.exitLeaderFloorBps = uint16(100 + _r(s, 6) % 4_900);
        l.perTradeCap = 1e16 + _r(s, 7) % 2e18;
        if (_r(s, 8) % 3 == 0) l.perTokenCap = 1e17 + _r(s, 9) % 8e18;
        if (_r(s, 10) % 3 == 0) l.maxOpenExposure = 1e17 + _r(s, 11) % 15e18;
        if (_r(s, 12) % 4 == 0) {
            l.rollingWindow = uint32(60 + _r(s, 13) % 3_600);
            l.rollingWindowBuyCap = 1e17 + _r(s, 14) % 5e18;
        }
        if (_r(s, 15) % 4 == 0) l.minBuySize = _r(s, 16) % (l.perTradeCap / 4);
        if (_r(s, 17) % 3 == 0) l.failureStreakThreshold = uint16(1 + _r(s, 18) % 3);
        if (_r(s, 19) % 4 == 0) l.maxDrawdown = 1 + _r(s, 20) % 1e17;
    }

    function changeLimits(uint256 s) external {
        nCalls++;
        Snap memory a = _snap();
        uint256 b = s % 2;
        uint256 kind = _r(s, 30) % 4;
        vm.startPrank(e.owner);
        if (ghostBaseActive[e.remotes[b]]) {
            if (kind <= 1) {
                e.vault.setLimits(e.remotes[b], _randomLimits(s));
            } else if (kind == 2) {
                uint256 band = _r(s, 31) % 8 == 0 ? 0 : _r(s, 31) % 5_001;
                e.vault.setRefBand(e.remotes[b], uint16(band));
            } else {
                uint256 band = _r(s, 32) % 8 == 0 ? 0 : 1_000 + _r(s, 32) % 4_001;
                e.vault.setExitBand(e.remotes[b], uint16(band));
            }
            nLimitChanges++;
        }
        vm.stopPrank();
        _checkNothingMoved(a, "a configuration change moved tokens or inventory");
    }

    /// @dev Pause and unpause. Unpausing is more likely so a run does not spend itself disabled.
    function setEnabled(uint256 s) external {
        nCalls++;
        bool on = _r(s, 1) % 100 < 85;
        if (!on) nPauses++;
        vm.prank(e.owner);
        e.vault.setEnabled(on);
    }

    function resumeBuys(uint256 s) external {
        nCalls++;
        vm.prank(e.owner);
        e.vault.resumeBuys(e.remotes[s % 2]);
    }

    /// @dev Take a pool, a token or a base off the allowlist, or put it all back.
    function toggleRoute(uint256 s) external {
        nCalls++;
        Snap memory a = _snap();
        uint256 x = _r(s, 1) % 10;
        vm.startPrank(e.owner);
        if (x == 0) {
            uint256 base = _r(s, 2) % 2;
            e.vault.removePool(e.remotes[2], e.remotes[base]);
            ghostPool[e.remotes[2]][e.remotes[base]] = false;
        } else if (x == 1) {
            uint256 t = 2 + _r(s, 2) % 2;
            e.vault.removeToken(e.remotes[t]);
            ghostPool[e.remotes[t]][e.remotes[0]] = false;
            ghostPool[e.remotes[t]][e.remotes[1]] = false;
        } else if (x == 2) {
            e.vault.removeBase(e.remotes[1]);
            ghostBaseActive[e.remotes[1]] = false;
        } else {
            _restore(s);
        }
        vm.stopPrank();
        nRouteToggles++;
        _checkNothingMoved(a, "a route change moved tokens or inventory");
    }

    function _restore(uint256 s) internal {
        if (!ghostBaseActive[e.remotes[1]]) {
            e.vault.configureBase(e.remotes[1], address(e.toks[1]), 18, _randomLimits(s));
            ghostBaseActive[e.remotes[1]] = true;
        }
        e.vault.configureToken(e.remotes[2], address(e.toks[2]), 18, e.remotes[0], 3000, 1000);
        e.vault.configureToken(e.remotes[2], address(e.toks[2]), 18, e.remotes[1], 3000, 1000);
        e.vault.configureToken(e.remotes[3], address(e.toks[3]), 18, e.remotes[0], 3000, 1000);
        ghostPool[e.remotes[2]][e.remotes[0]] = true;
        ghostPool[e.remotes[2]][e.remotes[1]] = true;
        ghostPool[e.remotes[3]][e.remotes[0]] = true;
    }

    /// @dev Exit-only on and off, mostly off so a run keeps buying.
    function setExitOnly(uint256 s) external {
        nCalls++;
        vm.prank(e.owner);
        e.vault.setExitOnly(_r(s, 1) % 100 < 25);
    }

    function setEthLowThreshold(uint256 s) external {
        nCalls++;
        Snap memory a = _snap();
        uint256 t = _r(s, 1) % 5 == 0 ? 0 : _r(s, 2) % (a.eth * 2 + 1e15);
        vm.prank(e.owner);
        e.vault.setEthLowThreshold(uint128(t));
        _check(e.vault.ethLowSignalled() == (t != 0 && a.eth < t), "EthLow flag wrong after setting the threshold");
        _checkNothingMoved(a, "setting the threshold moved tokens or inventory");
        _checkEth(a, "setting the threshold moved ETH");
    }

    /// @dev The owner's recovery tool. Rarely used, so positions mostly live long enough to matter.
    function resetPosition(uint256 s) external {
        nCalls++;
        if (_r(s, 1) % 100 >= 30) return;
        Snap memory a = _snap();
        address remote = e.remotes[2 + _r(s, 2) % 2];
        vm.prank(e.owner);
        e.vault.resetLeaderPosition(remote);
        ghostPosition[remote] = 0;
        nResets++;
        _check(e.vault.leaderPosition(remote) == 0, "reset did not zero the position");
        _checkNothingMoved(a, "a position reset moved tokens or inventory");
        _checkEth(a, "a position reset moved ETH");
    }

    /// @dev Anyone settles the vault's proxy debt, sometimes sending the ETH for it, sometimes without enough.
    function coverDebt(uint256 s) external {
        nCalls++;
        Snap memory a = _snap();
        MockCallbackProxy proxy = MockCallbackProxy(payable(e.proxy));
        uint256 debt = _r(s, 1) % 4 == 0 ? 0 : _r(s, 2) % (a.eth + a.eth / 2 + 1);
        proxy.setDebt(address(e.vault), debt);
        _check(
            e.vault.health(e.remotes[0]).proxyDebtKnown && e.vault.health(e.remotes[0]).proxyDebt == debt,
            "health misreports the proxy debt"
        );
        address sender = address(uint160(_r(s, 3) | 1 << 159));
        uint256 value = _r(s, 4) % 3 == 0 ? _r(s, 5) % (debt + 1) : 0;
        vm.deal(sender, value);
        vm.prank(sender);
        bool ok;
        try e.vault.coverDebt{value: value}() {
            ok = true;
        } catch {}
        _check(ok == (a.eth + value >= debt), "coverDebt succeeded or failed against the balance");
        if (ok) {
            nCoverDebtPaid++;
            _check(
                address(e.vault).balance == a.eth + value - debt && e.proxy.balance == a.proxyEth + debt
                    && e.owner.balance == a.ownerEth && sender.balance == 0,
                "coverDebt moved ETH anywhere but the debt to the proxy"
            );
            _check(proxy.debt(address(e.vault)) == 0, "debt left after coverDebt");
        } else {
            nCoverDebtShort++;
            _checkEth(a, "a failed coverDebt moved ETH");
        }
        proxy.setDebt(address(e.vault), 0);
        _checkNothingMoved(a, "coverDebt moved tokens or inventory");
    }

    // ------------------------------------------------------------------ the world

    /// @dev A token pauses or unpauses transfers from the vault: real hard swap failures, which feed the breaker.
    function toggleFreeze(uint256 s) external {
        nCalls++;
        e.toks[_r(s, 1) % 4].setFrozen(_r(s, 2) % 100 < 20);
    }

    /// @dev Someone else trades one of the pools: moves spot, so floors trip, fills go partial and PnL goes both ways.
    ///      Mostly modest and leaning back to parity (arbitrage), now and then a push past all the liquidity.
    function moveMarket(uint256 s) external {
        nCalls++;
        uint256 i = _r(s, 1) % 3;
        TestRouter.Hop[] memory h = new TestRouter.Hop[](1);
        bytes32 slot = keccak256(abi.encodePacked(keccak256(abi.encode(e.pools[i])), bytes32(uint256(6))));
        uint256 sq = uint256(e.pm.extsload(slot)) & ((1 << 160) - 1);
        bool towardParity = sq > (1 << 96); // selling currency0 lowers the price
        bool zeroForOne = _r(s, 2) % 100 < 70 ? towardParity : !towardParity;
        uint256 max = i == 2 ? 3e17 : 2e21;
        if (_r(s, 4) % 100 < 2) max *= 100;
        h[0] = TestRouter.Hop(e.pools[i], zeroForOne, 1 + _r(s, 3) % max);
        vm.prank(e.marketMaker);
        try e.router.swapPath(h) {
            nMarketMoves++;
        } catch {}
    }

    /// @dev A pool's liquidity thins, leaves or comes back. A thinned pool takes only a small part of a large exit. After
    ///      an empty spell the price is put back to parity first (moving an empty pool is free).
    function toggleLiquidity(uint256 s) external {
        nCalls++;
        uint256 i = _r(s, 1) % 3;
        uint256 x = _r(s, 2) % 100;
        uint8 next = x < 45 ? 0 : x < 88 ? 1 : 2;
        uint8 now_ = depth[i];
        if (next == now_) return;
        int256 delta = _liquidityAt(i, next) - _liquidityAt(i, now_);
        if (now_ == 2) e.tool.moveTo(e.pools[i], uint160(1 << 96));
        vm.prank(e.marketMaker);
        e.router.modify(e.pools[i], -6000, 6000, delta);
        depth[i] = next;
        if (next == 2) nLiquidityPulls++;
    }

    function _liquidityAt(uint256 i, uint8 level) internal pure returns (int256) {
        if (level == 2) return 0;
        if (level == 0) return i == 2 ? int256(2e19) : int256(1e23);
        return i == 2 ? int256(2e18) : int256(4e19);
    }

    /// @dev Funds arriving: the owner topping up, or an unsolicited donation of any token, or ETH for callback gas.
    function fund(uint256 s) external {
        nCalls++;
        uint256 i = _r(s, 1) % 5;
        if (i == 4) vm.deal(address(e.vault), address(e.vault).balance + _r(s, 2) % 1e17);
        else e.toks[i].mint(address(e.vault), _r(s, 2) % (i < 2 ? 5e18 : 1e17));
    }

    /// @dev The callback proxy collects gas payment in ETH, the third and last way value may leave.
    function callbackPayment(uint256 s) external {
        nCalls++;
        Snap memory a = _snap();
        if (a.eth == 0) return;
        uint256 amt = _bound(s, 1, a.eth / 4 + 1);
        vm.prank(e.proxy);
        e.vault.pay(amt);
        nCallbackPayments++;
        _check(
            address(e.vault).balance == a.eth - amt && e.proxy.balance == a.proxyEth + amt
                && e.owner.balance == a.ownerEth,
            "callback payment did not go to the proxy"
        );
        _checkNothingMoved(a, "callback payment moved tokens or inventory");
    }

    function passTime(uint256 s) external {
        nCalls++;
        vm.warp(block.timestamp + 1 + s % 1_800);
        vm.roll(block.number + 1);
    }
}
