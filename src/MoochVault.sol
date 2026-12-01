// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.29;

import {AbstractCallback} from "reactive-lib-omni/base/AbstractCallback.sol";
import {IPayable} from "reactive-lib-omni/interfaces/IPayable.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {Currency} from "v4-core/types/Currency.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {FullMath} from "v4-core/libraries/FullMath.sol";
import {SafeCast} from "v4-core/libraries/SafeCast.sol";
import {IHooks} from "v4-core/interfaces/IHooks.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {ProtocolFeeLibrary} from "v4-core/libraries/ProtocolFeeLibrary.sol";
import {PoolId} from "v4-core/types/PoolId.sol";

import {IMoochVault, PROVENANCE_DIRECT} from "./interfaces/IMoochVault.sol";
import {IERC20Min} from "./interfaces/IERC20Min.sol";
import {V4Swapper} from "./libs/V4Swapper.sol";
import {SafeTransfer} from "./libs/SafeTransfer.sol";

/// @title MoochVault
/// @notice A follower's non-custodial vault on the destination chain. It mirrors one leader wallet's ERC20 swaps,
///         reported by a MoochWatcher on the Reactive network, inside hard limits the owner sets.
///
/// @dev Custody and trust model
///      - The owner is the only account that can move funds out, and `withdraw` always pays the owner. The only other way
///        value leaves, apart from mirrored swaps, is callback gas: ETH paid to the callback proxy, either collected by the
///        proxy or, for an outstanding debt, pushed by anyone through `coverDebt`.
///      - The only other caller that can make the vault TRADE is the Reactive callback proxy, and only when the callback
///        comes from the one watcher this vault was deployed against (`_CALLBACK_SENDER`, immutable). The worst a
///        compromised or misbehaving watcher can do is cause bad swaps inside the owner's limits: base asset spent per
///        trade is capped, swaps must clear a minimum output derived from the leader's own fill price, and the vault
///        only trades a configured base asset against owner-approved tokens on owner-approved, hookless v4 pools.
///      - The vault holds a small native balance because the callback proxy collects callback gas from it
///        (`AbstractPayer.pay`). Keep it small, but watch it: `ethLowThreshold` signals a dip.
///
/// @dev Base assets
///      The vault holds a configured SET of base assets (`bases`), keyed by the asset's origin-chain address, each with its
///      local address, decimals and its own `Limits`. A leader swap is mirrorable when exactly one side is a configured
///      base asset and the other is an allowlisted token with a pool configured against that base. Mirrored inventory is
///      kept per base (`inventory[localBase][localToken]`): a token acquired against one base is sold against that same
///      base, and a leader exit into a different base finds no inventory and is reported as skipped. Only WETH is
///      populated today.
///
/// @dev Trading model
///      - A leader BUY (sells a base asset for a token) makes the vault spend that base for that token. A leader SELL
///        (sells a token for a base asset) makes the vault sell that token for that base, but only out of `inventory`,
///        the amount this vault itself acquired by mirroring against that base. The vault never sells what it did not
///        buy by mirroring, even if it holds more of that token.
///      - Size is never proportional to the leader (the leader's balance is not observable). A mirrored BUY uses the
///        leader's own notional in base-asset terms, clipped to the base's `perTradeCap` and to what the vault can afford,
///        so a follower never buys more than the leader did nor more than the cap. A mirrored SELL is proportional: it sells
///        the fraction of the follower's own inventory that the leader sold of the leader's tracked position (see
///        "Leader position and proportional exits"). The cap limits exposure; exits are never throttled by the buy limits.
///      - Price safety differs by direction, on purpose.
///        BUYS are priced against the leader's fill. The minimum output is the leader's fill ratio (amountBought over
///        amountSold) times the spend, less `maxSlippageBps`. The leader's price lives on another chain, so nobody on this
///        chain can move it: a front-run that pushes this pool against the buy makes the swap miss that floor and the buy
///        is skipped, so the vault never pays the pushed price. The push is still NOT harmless: beyond the reference band it
///        also keeps the real buy out of the tracked leader position (see "Classify first"), so later partial exits are
///        sized larger than the leader's true proportion, at worst the whole holding. The tolerance has to absorb normal
///        cross-chain basis and settlement drift as well as execution; a buy more than the tolerance worse than the leader's
///        price is not followed. A second, wide floor from this pool's own spot also applies (see "Dual floors"). Token decimals must match across chains (enforced when a
///        token is configured), so the leader's raw ratio carries over unchanged.
///        EXITS are priced against this pool. Immediately before the swap the vault reads the pool's current price (slot0 of
///        the v4 PoolManager) and requires what is SOLD to average at least that mid price less the wider
///        `exitSlippageBps`, with no leader floor by default, so a cross-chain price gap does not block an unwind. An exit
///        can fill in part, and can fail to run at all for lack of gas (see "Partial exits"). The reference is read in the
///        same callback as the swap, so the floor bounds an exit only against the spot it saw: it does not defend against a
///        front-run or a pool left manipulated by an earlier block, and with the exit band on, such a pre-moved spot can
///        cost up to about the band plus the tolerance against the leader's price. There is no TWAP and no oracle.
///      - Idempotency: each leader transaction is handled at most once (`processed`).
///      - Every delivery that is not a trade is an event, so a skipped fill is observable.
///      - Three modes. Frozen (`enabled == false`): nothing trades. Exit-only (`exitOnly`): buys skip as `ExitOnly`, exits
///        and `withdraw` work. Active: both directions. Frozen takes precedence.
///
/// @dev Dual floors (build 14)
///      A BUY must clear two minimum outputs and the effective floor is the higher.
///      (1) The leader-ratio floor, as before: the leader's fill ratio times the spend, less `maxSlippageBps`. It is the
///      sandwich defence, because the leader's price lives on another chain and cannot be moved from this one. It is
///      never weakened.
///      (2) A wide local-spot floor: this pool's own pre-trade spot (slot0, read in the same callback exactly as an exit
///      reads it) implies an output for the amount spent, and the swap must deliver at least that less
///      `BUY_LOCAL_FLOOR_BPS` (25%). In normal operation the leader floor binds and this one is slack: it binds only when the
///      leader's reported ratio is more than about 22% below the local price, that is when the leader floor is absurdly
///      low. Its job is to stop a fill that executes grossly worse than the pool's own spot (a thin pool whose liquidity
///      cannot absorb the buy, a buy that would walk the price far) when the leader's ratio offers no protection. 25% is
///      chosen above anything a pool worth mirroring costs legitimately (fee tiers are at most 1%, and the per-trade cap
///      should be a small fraction of in-range depth, so impact is a few percent) and above `MAX_SLIPPAGE_BPS` (5%), so
///      it never overrides a sane leader floor and normal cross-chain basis or impact never trips it.
///      LIMIT, stated plainly: the reference is the pool's own spot, so a pool whose price was moved BEFORE the callback
///      moves the reference with it. The local floor bounds how far the swap executes from the spot it saw; it does not
///      detect a pre-moved spot. Against an honest leader ratio, the leader floor is what catches a pre-moved pool.
///      EXITS keep the completion-biased local-only floor by default. Per base, `exitLeaderFloorBps` (0 = off, today's
///      behavior exactly) adds a second exit floor: the leader's fill ratio (base per token) times the amount sold, less
///      that tolerance. With it set an exit must clear BOTH floors, so an exit sandwiched into a price far below what the
///      leader got sells nothing (`GuardTripped`) instead of dumping, and only what fits above both is ever sold. The
///      trade-off is explicit: ON, a cautious owner on a thin pool gives up some completion (a real cross-chain price gap
///      wider than the tolerance now holds the unwind back until a later leader sale) for sandwich protection; OFF, the
///      only price floor on an exit is `exitSlippageBps` under this pool's own spot.
///
/// @dev Partial exits
///      On PRICE an exit is not all-or-nothing. The swap carries a price limit derived from the floor (`_exitLimits`), so
///      the fill stops at the boundary; only the input actually consumed leaves the vault, and only that is accounted. With
///      constant liquidity, one sale takes up to the amount whose average price meets the floor: at 5 percent and a 0.3
///      percent pool fee, about 4.9 percent of the pool's active reserve of the token. With liquidity so uneven that this
///      fill would average under the floor, the vault retries once at the stricter limit where every unit clears it. What
///      is sold averages at or above the floor. The amount sold is NOT monotone in the amount asked: when a larger request
///      trips the fallback it can sell about half of what a smaller request would have sold. Liquidity that others ADD
///      cannot do this to a request that fits the pool's other liquidity on its own.
///      What an exit asked for and did not sell for a price reason (a partial fill, or `GuardTripped`) or a failed swap
///      (`SwapFailed`) is kept in `exitBacklog` and asked for again, on top of its own share, by the next leader sale of
///      the token INTO THE SAME BASE; a sale into another base does not retry it. After `CapacityExceeded` nothing is
///      carried, including what earlier exits owed, and a later sale asks for its plain share of the whole holding. Nor is
///      anything added for an exit the vault refused to try (frozen, unsupported, out of the exit band, a token-for-token
///      sale). What is not carried a later leader buy dilutes. The backlog is retried only when the leader sells again.
///      RISK, accepted: someone who ADDS liquidity can make a carried amount be dropped, in two ways.
///      (1) By forcing a second attempt that does not fit the callback's gas. This needs a holding too large for one sale
///      from the pool's own liquidity. A pool at least 40 times the holding cap, at a fee of at most 1 percent, prevents
///      that while it holds; the vault enforces neither (it accepts higher fees, at which 40 times can be too little), and
///      a rise of the token's price, a raised cap or removed liquidity can end it.
///      (2) By putting one initialized tick on the exit's path, which costs about 50,000 more gas. This matters only for a
///      token so costly that the exit has less than that to spare, and it works even when the holding fits one sale.
///      Before allowing a token, measure its exit gas WITH such a position in place: one attempt crosses at most one tick.
///      The third party gets its liquidity back; the follower keeps the amount, which is not asked for again. The rule
///      stays because the alternative is worse: carrying after a capacity failure let a standing position make every later
///      sale ask for as much, and fail, for as long as it stayed.
///      `ExitResidual` is emitted when a leader sale leaves the tracked position at zero while the vault still holds the
///      token (not after `removeToken`, which ends the report). `withdraw` recovers the holding at any time, and takes it
///      from the backlog first.
///      GAS: a swap pays for every initialized tick its walk crosses, and the swap itself does not bound how many that is.
///      This vault bounds it through the pools and settings it accepts (see "Containment").
///
///      LIMIT, price: the floor is relative to the spot at each delivery. If nobody arbitrages the pool back between
///      leader sales, successive partial exits start from successively lower prices and can walk the pool well past one
///      tolerance. The exit band is what stops that walk (near its own width from the leader's price); with the band off,
///      nothing does.
///
/// @dev Containment
///      On a pool with ordinary tick spacing, a few dust positions from anyone, or ordinary liquidity ranges, along an
///      exit's path can make a large exit run out of the callback's gas. The vault therefore trades only where that path
///      is short. `configureToken` refuses a tick spacing below 1,000 or a fee below 0.119 percent, and the limits setter
///      refuses any slippage tolerance above 5 percent: exit, buy and per-token buy. An exit's price limit then lies
///      less than 1,000 ticks from the spot, which is at most one tick spacing, so ONE EXIT ATTEMPT CROSSES AT MOST ONE
///      INITIALIZED TICK, whatever the liquidity, the price, or anything added by others. These rules cannot be changed or
///      switched off after deployment. The cost: no pool of a standard tier (tick spacing 1, 10, 60 or 200) can be traded.
///      Bounding the ticks one sale may cross inside the swap would lift this restriction; it is not implemented.
///      What the rules do NOT give. They bound ticks, not gas: that every exit fits the callback is a matter of
///      measurement, and a costly token may not (`CapacityExceeded`; see also the dropped-carry risk under "Partial
///      exits"). They say nothing about DEPTH: a holding too large for
///      the pool still fills in part, and keeping the pool deep enough for one sale is the owner's job. They do not apply
///      to buys, which carry no price limit.
///
/// @dev Reference bands (legs-only detection: R7 for buys, the exit band for exits)
///      The watcher no longer corroborates a swap against the pool's own Swap log: it reports the leader's net exchange of
///      one token for another from the two legs alone (`PROVENANCE_LEGS`). A leader's own liquidity operations that net to
///      exactly two legs cannot be told apart from a swap at that level, and a hook can inject a leg of its own. The fill
///      ratio of such a phantom is not a market price, so the vault checks it against its own pool.
///      BUYS: the leader's output must lie within `refBandBps` of what this pool's spot quotes for the leader's input, or
///      the buy is skipped (`RatioOutOfBand`) and never tracked (see "Classify first").
///      EXITS: the leader's implied output for the amount to be sold (`amountIn * amountBought / amountSold`) must lie
///      within `exitBandBps` of the pool's spot quote for it, or the exit is skipped (`RatioOutOfBand`).
///      Defaults, both 2,000 bps (20%), set on every new base and tunable per base (0 turns a band off; the exit band has a
///      floor of 1,000 when non-zero). Sizing, from measured data: honest cross-chain divergence was at most 2.25% over 6,797
///      swaps, but the dominant legitimate deviation is the leader's OWN price impact, which is about the trade's share of the
///      pool's liquidity (1% of liquidity prints 1.3% off spot, 5% prints 5.0%, 10% prints 9.3%, 20% prints 16.9%, 50% prints
///      26%). A 20% band therefore false-blocks only a leader trade of about a quarter of the origin pool's liquidity, and
///      still rejects about 92% of the liquidity-only phantom buys and 88% of the phantom exits measured on real v4
///      operations. Phantoms that pass are market-priced and mild (a passing zap overstated the notional by up to 14%, a
///      donation by up to 20%), and a buy is further capped by the per-trade cap, the exposure ceiling and the window cap.
///      Which provenance values get the bands: all except an explicit exemption list, which holds only the retired
///      `PROVENANCE_DIRECT` (1). An unknown value is the weakest evidence and gets the bands; nothing reverts.
///      Classify first. The buy band is not a gate on the vault's trade; it is a verdict on the fill, reached BEFORE every
///      gate (freeze, exit-only, latches, caps, funds, guard), because it decides what enters the tracked leader position.
///      An over-count makes later exits too small, the unsafe direction, and a phantom must not slip in merely because the
///      vault happened to be unable to buy. So: out of band, `RatioOutOfBand` and the position is untouched, whatever else
///      would also have skipped the buy; in band, the position rises and the gates then decide whether to buy. A fill that
///      cannot be judged is not tracked either: a token with no configured pool against that base (reported by the gates,
///      normally `UnsupportedToken`), an unreadable pool price (`SwapFailed`), a pool too thin to judge by
///      (`MarketUnfillable`: the base side of its active virtual reserve is below `perTradeCap`), or an unrepresentable
///      quote (`MarketUnfillable`). The thin-pool rule is a threshold, not a guarantee: virtual reserve counts liquidity
///      concentrated in a narrow range, which meets it with a small fraction of that amount in real capital. It stops an
///      empty or dust-only pool from judging a fill; it does not stop someone who sets out to pass it. Because it reads
///      `perTradeCap`, a very large cap (as a way to switch the cap off) leaves every banded buy untracked and skipped.
///      With the band off, or for the exempt provenance, every fill with a configured pool is tracked. Under-counting is
///      the price: a later sale is sized as a larger fraction of the vault's holding than the leader's true fraction. That
///      asks to sell more, which is not always the safer direction: a larger request can sell less (see "Partial exits"),
///      and the follower can leave much earlier than the leader. The verdict uses the spot at delivery, which whoever
///      can move this pool can move, cheaply if the pool is thin; moving it can drop a real buy from tracking, and
///      admitting a phantom needs the spot pushed to the phantom's price.
///      An EXIT lowers the position whether or not the vault trades: pool or no pool, and even if the exit band then
///      refuses it. For a real sale that is simply true. For a PHANTOM the band rejects, the leader sold nothing, and
///      lowering the position is the chosen cost: at zero, the next leader sale of that token, however small, asks for the
///      whole holding. The other choice, not lowering it, would over-count every real exit the band blocks.
///      The completion guarantee, stated plainly. An exit is not guaranteed to complete, or to sell anything (see "Partial
///      exits": price, gas). What is not sold waits for a later leader sale; if none comes, it stays until the owner
///      `withdraw`s it. With the exit band on, a legs-detected exit whose implied price is far from this pool's spot is
///      refused altogether. An owner with a thin local pool, which an attacker can move cheaply, should widen the exit band
///      or turn it off, weighing that the band is also what limits the walk described under "Partial exits".
///      Both bands are a backstop, not a proof: a phantom whose ratio lands inside the band passes. They read the pool spot
///      the trade already reads, so they add no external call, and a band skip is not a failure and never feeds the breaker.
///
/// @dev Leader position and proportional exits
///      `leaderPosition[remoteToken]` is a running record, in origin-token units, of what the leader holds of a token as
///      far as this vault can credit it: it rises by `amountBought` on a leader buy that passes classification (see
///      "Classify first") and falls by `amountSold` (floored at zero) on every leader sale the vault is told of: into a base,
///      or into another token (including a base since removed), where nothing is mirrored and what was received is not
///      tracked. Apart from the buy verdict it does not depend on whether the follower's trade executes, is clipped or is
///      skipped. A leader sale into a base of fraction f = min(amountSold / positionBefore, 1) asks the vault to sell its
///      backlog (see "Partial exits") plus f of the REST of its own inventory, the part that matches the leader's tracked
///      position, so a follower whose buys were capped or skipped still exits in proportion, and one whose exit filled in
///      part catches up on later sales into that base (unless a capacity failure dropped the backlog). With no tracked
///      position there is no fraction to compute and the vault asks to sell everything.
///      The record can still over-count: a phantom priced inside the band, leader sales the watcher cannot see (other
///      venues, native currency, transfers), and leader sales that are never delivered or are lost: while the watcher is
///      paused, while either contract is in debt, a callback that reverts, a token the watcher stopped following, or a sale
///      it skipped as ambiguous. `resetLeaderPosition` is the owner's recovery; it can only zero the record.
///
/// @dev Cost basis and realized PnL (accounting only; nothing reads these yet)
///      Per local base and local token the vault keeps `costBasis` (base spent on the inventory still held), per base
///      `totalCostBasis`, and per base a signed `realizedPnl`. A buy adds the base actually spent. A sell releases
///      `costBasis * executedInput / inventoryBefore` (average cost) and adds `baseReceived - costReleased` to realized PnL.
///      Owner withdrawals that shrink inventory release cost basis in the same proportion without touching PnL.
///
/// @dev Buy controls (buys only)
///      Every control below gates BUYS and nothing else. Exits are never gated, clipped, paused or halted by any of them,
///      because exiting reduces risk. They sit after classification and the leader-position update, so the leader position
///      keeps advancing on every tracked fill whether or not a buy is gated. For every per-base limit, 0 means disabled.
///      - Continuous clips reduce the size of a buy: the per-trade cap, the vault's balance, the exposure room
///        (`maxOpenExposure - totalCostBasis`) and the rolling-window room (`rollingWindowBuyCap - windowSpent`). The buy
///        spends the minimum of these and the leader's own notional. A result of zero, or below `minBuySize`, is skipped.
///      - Latching circuit breakers halt buys until the owner calls `resumeBuys`: the failure-streak breaker (consecutive
///        buy executions that failed hard, meaning the swap reverted; a minimum-out guard trip, an out-of-gas capacity skip and
///        a pool sitting at its price limit do not count) and the drawdown halt (cumulative realized loss since the last
///        resume, `realizedPnl - drawdownBaseline <= -maxDrawdown`).
///      A latch stays set until `resumeBuys`, even if its limit is later set to 0; changing a limit never resumes buys.
///
/// @dev Fan-out. One vault is bound to one watcher and one leader. Serving many followers from one watcher is deferred;
///      when added it will use direct callbacks from the watcher to a registry of vaults, each deployed in full. It will
///      never use minimal-proxy clones, because the callback sender is a Solidity immutable that every clone would share.
contract MoochVault is IMoochVault, AbstractCallback, V4Swapper {
    using SafeTransfer for address;
    using StateLibrary for IPoolManager;
    using ProtocolFeeLibrary for uint24;
    using ProtocolFeeLibrary for uint16;

    /// @notice Version marker for scripts and readers. 2: legs-only bands with classify-first position tracking, exit-only
    ///         mode, `health`, the low-ETH signal, `coverDebt`, partial exits and the containment rules on pools and
    ///         slippage.
    uint16 public constant VERSION = 2;
    uint16 public constant BPS = 10_000;
    /// @dev Gas kept back from the swap so the mirror can always finish its bookkeeping and emit its event. The work after
    ///      the swap is a handful of storage writes (inventory, cost basis, total cost basis, realized PnL or window spend
    ///      and failure streak, each up to a fresh 22k) and one or two events: measured at no more than about 150k in the
    ///      worst case (the first ever sell, with every slot fresh). 200k leaves a third on top. It is also far above 1/64
    ///      of any realistic callback gas (an 800k request forwards 670k, whose 1/64 is about 10k), so the cap, not the
    ///      63/64 rule, decides how much the swap gets.
    uint256 internal constant SWAP_GAS_RESERVE = 200_000;
    /// @dev The reserve for an exit's SECOND attempt (the strict limit). It has to be smaller, or the retry cannot run
    ///      inside the callback budget after the first attempt has been paid for. The work after a successful second attempt
    ///      is the bookkeeping and then one `ExitResidual` per base still holding the token, about 9,000 each. With
    ///      `MAX_BASES` bases all holding it, about 31,000 of this reserve is to spare (measured locally on a first sale,
    ///      with a v4 protocol fee on).
    uint256 internal constant RETRY_GAS_RESERVE = 130_000;
    /// @dev The most base assets this vault will ever hold a configuration for, removed ones included. After the swap,
    ///      every exit walks them all and emits a residual report for each that still holds the token, out of the gas kept
    ///      back. With 8 bases all holding it, a callback whose second attempt SUCCEEDED ran out of gas in that work and
    ///      reverted as a whole, recording nothing; 7 left about 4,500 to spare, and 4 leaves about 31,000.
    uint256 internal constant MAX_BASES = 4;
    /// @dev Containment (see "Containment"): the least tick spacing and pool fee `configureToken` accepts. With the widest
    ///      slippage the limits setter accepts (`MAX_SLIPPAGE_BPS`) they put every exit's price limit less than one tick
    ///      spacing from the spot. The fee is in hundredths of a basis point (1,190 is 0.119 percent).
    int24 internal constant MIN_TICK_SPACING = 1_000;
    uint24 internal constant MIN_POOL_FEE = 1_190;
    /// @dev The outer slippage bound of the test-only subclass with the containment rules off (`_contained`). This
    ///      contract never applies it.
    uint16 internal constant UNCONTAINED_SLIPPAGE_BPS = 1_000;
    /// @dev Below this much gas for the swap itself a swap cannot be attempted usefully (the cheapest real swaps need over
    ///      100k), so the mirror reports a capacity skip instead of calling.
    uint256 internal constant MIN_SWAP_GAS = 50_000;
    /// @dev Fixed-point scale for the exit fraction and the exit floor ratio.
    uint256 internal constant WAD = 1e18;
    /// @dev How far inside the exit floor the exit price limit is set (1 bp), so that rounding in the swap cannot leave a
    ///      limit-bound fill a few wei under the floor, which the check after the swap would then reject outright.
    uint256 internal constant EXIT_LIMIT_MARGIN = 1e14;
    /// @dev The swap fee is in hundredths of a basis point.
    uint256 internal constant FEE_DENOMINATOR = 1_000_000;
    /// @notice The widest slippage tolerance the owner can set (5%): the exit tolerance, the buy tolerance and the
    ///         per-token buy tolerance alike. A buy tolerance may also be no wider than the exit one. See "Containment".
    uint16 public constant MAX_SLIPPAGE_BPS = 500;
    /// @notice The wide sanity tolerance (25%) of the local-price floor every BUY must also clear: the executed output may be
    ///         at most 25% below what this pool's own pre-trade spot price implies for the amount spent. Fixed, so it cannot
    ///         be configured off. See "Dual floors" in the contract notes for why this value.
    uint16 public constant BUY_LOCAL_FLOOR_BPS = 2_500;
    /// @notice The reference band applied to buys detected from the leader's legs alone (see "Reference band"), set on every
    ///         new base and changeable per base by the owner. `REF_BAND_DEFAULT_BPS` (20%) is sized from measured cross-chain
    ///         divergence plus the leader's own fee and price impact; 0 turns the check off.
    uint16 public constant REF_BAND_DEFAULT_BPS = 2_000;
    /// @notice The exit band applied to exits detected from the leader's legs alone (see "Reference band"), set on every new
    ///         base and changeable per base by the owner: 0 turns it off, otherwise it must be at least
    ///         `MIN_EXIT_BAND_BPS`. A tight exit band would block legitimate exits in a dislocation or after a large leader
    ///         sale, so it has a floor.
    uint16 public constant EXIT_BAND_DEFAULT_BPS = 2_000;
    /// @notice The smallest non-zero exit band the owner can set (10%).
    uint16 public constant MIN_EXIT_BAND_BPS = 1_000;
    /// @notice Upper bound the owner can set for the reference band (50%). A wider band would be indistinguishable from the
    ///         25% local floor.
    uint16 public constant MAX_REF_BAND_BPS = 5_000;
    /// @dev Selector of `Pool.PriceLimitAlreadyExceeded(uint160,uint160)`, which `PoolManager.swap` raises when the pool's
    ///      price already sits at or beyond the swap's price limit (v4-core `Pool.sol`). Checked by a test against the real
    ///      library selector.
    bytes4 internal constant PRICE_LIMIT_ALREADY_EXCEEDED = bytes4(keccak256("PriceLimitAlreadyExceeded(uint160,uint160)"));
    /// @notice Upper bound the owner can set for the optional exit leader-ratio floor tolerance (50%). A looser tolerance
    ///         would be indistinguishable from no floor.
    uint16 public constant MAX_EXIT_LEADER_FLOOR_BPS = 5_000;

    /// @dev Append only: existing values never change. `TokenCapExceeded` is emitted when the per-token cap clips a buy to zero; the others come from the buy controls described
    ///      in the contract notes.
    enum SkipReason {
        Duplicate, // this leader transaction was already handled
        Disabled, // the owner has switched mirroring off
        WrongLeader, // the callback names a different leader than this vault follows
        InvalidPayload, // zero amount in the leader's fill
        NotBasePair, // not exactly one side a configured base asset
        UnsupportedToken, // the token (or its pool against this base) is not on the owner's allowlist
        InsufficientFunds, // the vault holds none of the base asset
        InsufficientInventory, // a SELL with nothing acquired by mirroring against this base
        ZeroSize, // the computed trade rounds to nothing
        GuardTripped, // the price guard: a buy would return less than its minimum, or not even part of an exit fits
        SwapFailed, // the swap reverted for another reason (for example no liquidity)
        ExposureExceeded, // a buy is clipped to zero (or below `minBuySize`) because the base is at its max open exposure
        TokenCapExceeded, // a buy is clipped to zero (or below `minBuySize`) because this token is at its per-token cap
        WindowCapExceeded, // a buy is clipped to zero (or below `minBuySize`) because the rolling window is spent
        BreakerTripped, // the failure-streak breaker is latched: buys are halted until `resumeBuys`
        BelowMinBuy, // the buy is below `minBuySize` with no tighter limit to blame (the leader's own size, or the cap)
        DrawdownTripped, // the drawdown halt is latched (or tripped on this buy): buys are halted until `resumeBuys`
        CapacityExceeded, // too little gas for the swap (a heavy token, a starved delivery, or a buy across many ticks): not a malfunction
        MarketUnfillable, // a market condition, not a malfunction: the pool is at its price limit, too thin to judge a buy by, or quotes the unrepresentable
        RatioOutOfBand, // a legs-detected fill whose implied price is outside the band around this pool's own spot
        ExitOnly // a tracked buy not followed because the owner switched on exit-only mode
    }

    /// @notice A base asset: its local address and decimals. Keyed in `bases` by the origin-chain address.
    struct BaseConfig {
        address local;
        uint8 decimals;
        bool active;
    }

    /// @notice An allowlisted token: its local address. Keyed in `tokens` by the origin-chain address.
    struct TokenConfig {
        address local;
        bool active;
    }

    /// @notice The hookless v4 pool used to trade a token against one base.
    struct PoolConfig {
        uint24 fee;
        int24 tickSpacing;
        bool active;
    }

    /// @notice All limits for one base asset. Amounts are in that base asset's units. Stored per base. Limits apply to buys
    ///         only: exits are never limited. A value of 0 disables any limit except `perTradeCap` and `maxSlippageBps`.
    /// @dev ENFORCED: `perTradeCap`, `maxSlippageBps` (buys), `exitSlippageBps` (exits), `exitLeaderFloorBps` (exits, when
    ///      non-zero), `maxOpenExposure`, `rollingWindow` with `rollingWindowBuyCap` (the
    ///      rolling-window buy cap: both must be set or both zero), `minBuySize`, `failureStreakThreshold`, `maxDrawdown`.
    ///      ALSO ENFORCED (build 16), as defaults for every token of the base: `perTokenCap` clips a buy so the base deployed
    ///      into one token (its cost basis) never exceeds it, composing with the per-base clips (the tightest binds), and
    ///      `perTokenMaxSlippageBps`, when non-zero, replaces `maxSlippageBps` as the buy tolerance if it is tighter. No
    ///      slippage field may exceed `MAX_SLIPPAGE_BPS`. A per-token value wider than `maxSlippageBps`, within that bound,
    ///      is accepted and does nothing.
    ///      `perTradeCap` has a second job: it is the least pool depth a banded buy is judged against (see "Classify first").
    struct Limits {
        // The four small fields share one storage slot, so reading any of them costs one load in total.
        uint16 maxSlippageBps; // buy tolerance versus the LEADER's fill price; covers cross-chain basis and drift (enforced)
        uint16 perTokenMaxSlippageBps; // tighter buy tolerance for tokens, 0 = use maxSlippageBps; at most 500 (enforced)
        uint32 rollingWindow; // window length in seconds; 0 disables the rolling-window cap (enforced)
        uint16 failureStreakThreshold; // consecutive hard swap failures that latch the breaker; 0 disables (enforced)
        uint16 exitSlippageBps; // exit tolerance versus this pool's pre-trade price; from `maxSlippageBps` to 500 (enforced)
        uint16 exitLeaderFloorBps; // optional exit tolerance versus the LEADER's fill ratio; 0 = off (enforced when set)
        uint256 perTradeCap; // max base spent by one mirrored buy; must be non-zero (enforced)
        uint256 perTokenCap; // max base deployed into any one token, 0 disables (enforced)
        uint256 maxOpenExposure; // ceiling on deployed capital (total cost basis) for this base; 0 disables (enforced)
        uint256 rollingWindowBuyCap; // max base bought per window; 0 disables (enforced)
        uint256 minBuySize; // a buy clipped below this is skipped instead of dust-bought; 0 disables (enforced)
        uint256 maxDrawdown; // tolerable cumulative realized loss since the last resume; 0 disables (enforced)
    }

    /// @dev Per-base state of the buy controls, keyed by the LOCAL base like the accounting it reads. Current exposure and
    ///      realized PnL are not copied here: they are `totalCostBasis` and `realizedPnl`.
    struct BuyControl {
        uint64 windowStart; // start of the current tumbling window (timestamp)
        uint16 failureStreak; // consecutive hard swap failures, saturating
        bool breakerTripped; // latch: set when `failureStreak` reaches the threshold
        bool drawdownTripped; // latch: set when the drawdown halt fires
        uint256 windowSpent; // base spent by successful buys in the current window
        int256 drawdownBaseline; // realized PnL at the last resume (0 initially)
    }

    /// @notice A read-only snapshot of one base's buy controls. `type(uint256).max` means "unlimited" (the limit is off).
    struct BuyControls {
        uint256 currentExposure; // total cost basis
        uint256 exposureRoom; // what a buy may still add before the max open exposure
        int256 realizedPnl; // cumulative realized PnL
        int256 realizedSinceResume; // realized PnL minus the drawdown baseline
        uint16 failureStreak;
        bool breakerTripped;
        bool drawdownTripped;
        uint64 windowStart;
        uint256 windowSpent; // 0 once the current window has elapsed
        uint256 windowRemaining; // what may still be bought before the window cap
    }

    /// @notice One read of the vault's operating state for one base asset.
    struct Health {
        uint256 ethBalance; // pays for callbacks
        uint256 proxyDebt; // owed to the callback proxy; meaningful only if `proxyDebtKnown`
        bool proxyDebtKnown; // false if the proxy could not be read: do not read `proxyDebt` as zero debt
        uint128 ethLowThreshold;
        bool ethLow; // computed now, not the stored signal: the threshold is on and the balance is below it
        bool enabled; // false = emergency freeze
        bool exitOnly;
        BuyControls controls; // exposure, failure streak, latches, window and PnL, as `buyControls`
    }

    error NotOwner();
    error NotPendingOwner();
    error NotSelf();
    error ZeroAddress();
    error InvalidLimits();
    error InvalidToken();
    error InvalidBase();
    error TooManyBases();
    /// @notice The pool's tick spacing or fee is below what this vault accepts (see "Containment").
    error OutsideContainment();
    error UnknownBase();
    /// @notice The local token's decimals differ from the leader-side token's. The buy floor applies the leader's raw fill
    ///         ratio to local amounts, which is only correct when both chains use the same decimals, so such a pair is
    ///         unsupported in v1.
    error DecimalsMismatch(uint8 local, uint8 remote);
    /// @notice The local token has no readable `decimals()` (not a contract, does not implement it, or returns a value that
    ///         is not a uint8).
    error DecimalsUnavailable(address token);
    error PoolNotInitialized();
    error BelowMinimumOut(uint256 out, uint256 minOut);

    event Mirrored(
        bytes32 indexed leaderTx,
        bool isBuy,
        address indexed token,
        address base,
        uint256 amountIn,
        uint256 amountOut,
        bool clipped,
        uint8 provenance
    );
    event Skipped(
        bytes32 indexed leaderTx, SkipReason indexed reason, address tokenSold, address tokenBought, uint8 provenance
    );
    /// @notice The leader's tracked position in `token` (origin units) changed because of leader transaction `leaderTx`.
    event LeaderPositionUpdated(
        bytes32 indexed leaderTx, address indexed token, uint256 positionBefore, uint256 positionAfter
    );
    /// @notice A mirrored sell released `costReleased` of cost basis and realized `realizedPnl` (signed, in base units).
    event Realized(
        bytes32 indexed leaderTx, address indexed token, address base, uint256 costReleased, int256 realizedPnl
    );
    /// @notice The failure-streak breaker latched: `failureStreak` consecutive buy swaps failed hard.
    event BuyBreakerTripped(address indexed base, uint16 failureStreak, uint16 threshold);
    /// @notice The drawdown halt latched: realized loss since the last resume reached `maxDrawdown`.
    event DrawdownHaltTripped(address indexed base, int256 realizedPnl, int256 baseline, uint256 maxDrawdown);
    /// @notice The owner resumed buys for `base`: latches cleared, streak reset, drawdown baseline rebased.
    event BuysResumed(address indexed base, int256 newBaseline);
    event BaseConfigured(address indexed remote, address indexed local, uint8 decimals);
    event RefBandSet(address indexed remoteBase, uint16 bps);
    event ExitBandSet(address indexed remoteBase, uint16 bps);
    event BaseRemoved(address indexed remote);
    event TokenConfigured(
        address indexed remote, address indexed local, address indexed remoteBase, uint24 fee, int24 tickSpacing
    );
    event PoolRemoved(address indexed remoteToken, address indexed remoteBase);
    event TokenRemoved(address indexed remote);
    event LimitsUpdated(address indexed remoteBase, Limits limits);
    event EnabledChanged(bool enabled);
    event ExitOnlyChanged(bool exitOnly);
    event EthLowThresholdSet(uint128 threshold);
    /// @notice The vault's ETH, which pays for callbacks, was seen below the threshold. Once per dip.
    event EthLow(uint256 balance, uint256 threshold);
    /// @notice After a leader sale the leader's tracked position in this token is zero and the vault still holds `amount`
    ///         of it against `base` (both local addresses): the leader is out and the vault is not. A later leader sale into
    ///         that base tries again, which may never come and may fail again; `withdraw` recovers it at any time. Not
    ///         emitted for a token removed with `removeToken`.
    event ExitResidual(bytes32 indexed leaderTx, address indexed token, address base, uint256 amount);
    /// @notice The owner discarded the tracked leader position of `token` (origin-chain address).
    event LeaderPositionReset(address indexed token, uint256 positionBefore);
    event Withdrawn(address indexed token, address indexed to, uint256 amount);
    event OwnershipTransferStarted(address indexed previousOwner, address indexed newOwner);
    event OwnershipTransferred(address indexed previousOwner, address indexed newOwner);
    event OwnershipTransferCancelled(address indexed owner, address indexed cancelledPending);

    /// @notice The leader wallet this vault follows (fixed at deployment, matching the watcher's subscriptions).
    address public immutable LEADER;

    address public owner;
    address public pendingOwner;
    /// @notice The EMERGENCY FREEZE switch, inverted: while false the vault trades nothing, exits included. It starts false.
    ///         To stop taking new exposure while still following the leader out, use `exitOnly` instead.
    bool public enabled;
    /// @notice While true (and the vault is not frozen) buys are skipped (`ExitOnly`) and exits execute as usual.
    bool public exitOnly; // shares a storage slot with `pendingOwner` and `enabled`

    /// @notice The ETH balance, in wei, below which the vault signals `EthLow`; 0 turns the signal off. Set it to several
    ///         callbacks' worth of gas: an indebted vault stops receiving callbacks.
    uint128 public ethLowThreshold;
    /// @notice Whether `EthLow` has fired for the current dip and has not yet re-armed.
    bool public ethLowSignalled;

    mapping(address remoteBase => BaseConfig) public bases;
    mapping(address remoteBase => Limits) public limits;
    /// @notice Per base, the reference band in basis points for legs-detected buys (0 = off). Kept outside `Limits` so the
    ///         limits struct is unchanged.
    mapping(address remoteBase => uint16) public refBandBps;
    /// @notice Per base, the exit band in basis points for legs-detected exits (0 = off).
    mapping(address remoteBase => uint16) public exitBandBps;
    mapping(address remoteToken => TokenConfig) public tokens;
    mapping(address remoteToken => mapping(address remoteBase => PoolConfig)) public pools;
    /// @notice Per local base, per local token: the amount acquired by mirroring against that base and not yet sold.
    mapping(address localBase => mapping(address localToken => uint256)) public inventory;
    mapping(bytes32 leaderTx => bool) public processed;
    /// @notice Per local base and local token, the part of `inventory` that earlier exits tried to sell and could not: it is
    ///         owed to the leader's exits, and the next one into this base asks for it on top of its own share. Zeroed after
    ///         a capacity failure. See "Partial exits".
    mapping(address localBase => mapping(address localToken => uint256)) public exitBacklog;

    /// @notice The leader's tracked position per origin-chain token, in origin-token units. See the contract notes.
    mapping(address remoteToken => uint256) public leaderPosition;
    /// @notice Base spent on the inventory still held, per local base and local token, in base units.
    mapping(address localBase => mapping(address localToken => uint256)) public costBasis;
    /// @notice Sum of `costBasis` over tokens, per local base, in base units.
    mapping(address localBase => uint256) public totalCostBasis;
    /// @notice Cumulative realized profit and loss from mirrored sells, per local base, in base units. Signed.
    mapping(address localBase => int256) public realizedPnl;

    /// @dev Per local base state of the buy controls. `internal` so a test harness can force latch states.
    mapping(address localBase => BuyControl) internal _control;

    address[] private _baseRemotes; // every base ever configured, for iteration
    mapping(address local => bool) private _isLocalBase;
    mapping(address local => bool) private _isLocalToken;

    modifier onlyOwner() {
        if (msg.sender != owner) revert NotOwner();
        _;
    }

    /// @dev Everything one leader swap needs while it is being handled.
    struct Fill {
        bytes32 leaderTx;
        address tokenSold;
        address tokenBought;
        uint256 amountSold;
        uint256 amountBought;
        uint8 provenance;
        uint256 leaderPosBefore; // the leader's tracked position in the token, before this fill was applied
    }

    /// @dev The resolved route for a fill: which base, which token, which pool, and the slippage tolerance. Buy-only limits
    ///      are read from `limits[remoteBase]` by the buy path alone, so a sell never pays for them.
    struct Route {
        address remoteBase;
        address localBase;
        address localToken;
        uint24 fee;
        int24 tickSpacing;
        uint16 maxSlippageBps; // buys
        uint16 exitSlippageBps; // sells
        uint16 exitLeaderFloorBps; // sells, 0 = off
        uint160 priceLimit; // exits only (0 on a buy, which is all-or-nothing): where the fill stops
        uint160 strictLimit; // exits only: the fallback limit at which every unit clears the floor
    }

    /// @param callbackProxy_ The Reactive callback proxy on this chain.
    /// @param watcher_ The MoochWatcher allowed to drive this vault.
    /// @param poolManager_ The Uniswap v4 PoolManager on this chain.
    /// @param owner_ The follower.
    /// @param leader_ The leader wallet being followed.
    /// @param base_ The first base asset on this chain (WETH).
    /// @param remoteBase_ The same asset on the origin chain.
    /// @param baseDecimals_ Decimals of the base asset on both chains (they must match).
    /// @param limits_ Limits for that base asset.
    /// @dev Mirroring starts disabled. The owner configures tokens, then calls `setEnabled(true)`.
    constructor(
        IPayable callbackProxy_,
        address watcher_,
        IPoolManager poolManager_,
        address owner_,
        address leader_,
        address base_,
        address remoteBase_,
        uint8 baseDecimals_,
        Limits memory limits_
    ) AbstractCallback(callbackProxy_, watcher_) V4Swapper(poolManager_) {
        if (
            address(callbackProxy_) == address(0) || watcher_ == address(0) || address(poolManager_) == address(0)
                || owner_ == address(0) || leader_ == address(0)
        ) revert ZeroAddress();
        owner = owner_;
        LEADER = leader_;
        _configureBase(remoteBase_, base_, baseDecimals_, limits_);
        emit OwnershipTransferred(address(0), owner_);
    }

    // ------------------------------------------------------------------ owner configuration

    /// @notice Add or update a base asset. `remote` is its address in the leader's swaps; `local` is what the vault holds.
    function configureBase(address remote, address local, uint8 remoteDecimals, Limits calldata limits_)
        external
        onlyOwner
    {
        _configureBase(remote, local, remoteDecimals, limits_);
    }

    /// @notice Stop mirroring against a base asset. Inventory held against it is kept and can still be withdrawn.
    function removeBase(address remote) external onlyOwner {
        bases[remote].active = false;
        emit BaseRemoved(remote);
    }

    /// @notice Allow mirroring a token against a base. `remote` is its address in the leader's swaps; `local` is what the
    ///         vault trades. Calling again for the same token with another base adds a pool against that base. The pool's
    ///         tick spacing must be at least 1,000 and its fee at least 0.119% (`OutsideContainment`).
    /// @dev The pool against the base must be hookless and already initialized. Decimals must match so the leader's fill
    ///      price carries over in raw units.
    function configureToken(
        address remote,
        address local,
        uint8 remoteDecimals,
        address remoteBase,
        uint24 fee,
        int24 tickSpacing
    ) external onlyOwner {
        if (_contained() && (tickSpacing < MIN_TICK_SPACING || fee < MIN_POOL_FEE)) revert OutsideContainment();
        BaseConfig memory b = bases[remoteBase];
        if (!b.active) revert UnknownBase();
        if (remote == address(0) || local == address(0) || bases[remote].active || _isLocalBase[local]) {
            revert InvalidToken();
        }
        uint8 d = _localDecimals(local);
        if (d != remoteDecimals) revert DecimalsMismatch(d, remoteDecimals);
        TokenConfig memory t = tokens[remote];
        if (t.active) {
            if (t.local != local) revert InvalidToken();
        } else {
            if (_isLocalToken[local]) revert InvalidToken();
            tokens[remote] = TokenConfig(local, true);
            _isLocalToken[local] = true;
        }
        PoolKey memory key = _poolKey(b.local, local, fee, tickSpacing);
        (uint160 sqrtPriceX96,,,) = POOL_MANAGER.getSlot0(key.toId());
        if (sqrtPriceX96 == 0) revert PoolNotInitialized();
        pools[remote][remoteBase] = PoolConfig(fee, tickSpacing, true);
        emit TokenConfigured(remote, local, remoteBase, fee, tickSpacing);
    }

    /// @notice Stop mirroring a token against one base.
    function removePool(address remoteToken, address remoteBase) external onlyOwner {
        delete pools[remoteToken][remoteBase];
        emit PoolRemoved(remoteToken, remoteBase);
    }

    /// @notice Remove a token and its pools against every base.
    function removeToken(address remote) external onlyOwner {
        TokenConfig memory t = tokens[remote];
        if (t.active) _isLocalToken[t.local] = false;
        delete tokens[remote];
        for (uint256 i = 0; i < _baseRemotes.length; i++) {
            delete pools[remote][_baseRemotes[i]];
        }
        emit TokenRemoved(remote);
    }

    /// @notice Replace the limits of a base asset.
    function setLimits(address remoteBase, Limits calldata limits_) external onlyOwner {
        if (!bases[remoteBase].active) revert UnknownBase();
        _setLimits(remoteBase, limits_);
    }

    /// @notice Set the exit band for a base: a legs-detected exit is skipped (`RatioOutOfBand`) when the leader's implied sale
    ///         price differs from this vault's own pool spot by more than `bps`. 0 turns it off; otherwise at least
    ///         `MIN_EXIT_BAND_BPS`. A skipped exit still counts in the tracked leader position (see "Reference band").
    function setExitBand(address remoteBase, uint16 bps) external onlyOwner {
        if (!bases[remoteBase].active) revert UnknownBase();
        if (bps > MAX_REF_BAND_BPS || (bps != 0 && bps < MIN_EXIT_BAND_BPS)) revert InvalidLimits();
        exitBandBps[remoteBase] = bps;
        emit ExitBandSet(remoteBase, bps);
    }

    /// @notice Set the reference band for a base: a legs-detected buy is skipped (`RatioOutOfBand`) and left out of the
    ///         tracked leader position when the leader's implied fill ratio differs from this vault's own pool spot by more
    ///         than `bps`. 0 turns the check off.
    function setRefBand(address remoteBase, uint16 bps) external onlyOwner {
        if (!bases[remoteBase].active) revert UnknownBase();
        if (bps > MAX_REF_BAND_BPS) revert InvalidLimits();
        refBandBps[remoteBase] = bps;
        emit RefBandSet(remoteBase, bps);
    }

    /// @notice Resume buys for a base after the breaker or the drawdown halt latched: clears both latches, resets the failure
    ///         streak and rebases the drawdown baseline to the current realized PnL so the next buy does not re-trip at once.
    ///         `remoteBase` is the base's origin-chain address, as in `setLimits`. Changing a limit never resumes buys.
    function resumeBuys(address remoteBase) external onlyOwner {
        address localBase = bases[remoteBase].local;
        if (localBase == address(0)) revert UnknownBase();
        BuyControl storage c = _control[localBase];
        c.breakerTripped = false;
        c.drawdownTripped = false;
        c.failureStreak = 0;
        c.drawdownBaseline = realizedPnl[localBase];
        emit BuysResumed(localBase, c.drawdownBaseline);
    }

    /// @notice Snapshot of a base's buy controls, for observability. `remoteBase` is the base's origin-chain address.
    function buyControls(address remoteBase) external view returns (BuyControls memory) {
        return _buyControls(remoteBase);
    }

    /// @notice The vault's operating state in one read. The per-base figures in `controls` are for `remoteBase` (its
    ///         origin-chain address); the rest is vault-wide. Never reverts because of the callback proxy.
    ///         What it does not show: `controls.drawdownTripped` is the LATCH, set only when a buy evaluates the condition
    ///         (never in exit-only mode), so it can read false while the next buy would trip it. An unconfigured base reads
    ///         as empty controls with unlimited room, which is not the same as healthy.
    function health(address remoteBase) external view returns (Health memory h) {
        h.ethBalance = address(this).balance;
        // a low-level call: `try` would still revert on a proxy that returns nothing
        (bool ok, bytes memory ret) =
            address(_SERVICE_PROVIDER).staticcall(abi.encodeCall(IPayable.debt, (address(this))));
        if (ok && ret.length >= 32) {
            h.proxyDebt = abi.decode(ret, (uint256));
            h.proxyDebtKnown = true;
        }
        h.ethLowThreshold = ethLowThreshold;
        h.ethLow = h.ethBalance < h.ethLowThreshold;
        h.enabled = enabled;
        h.exitOnly = exitOnly;
        h.controls = _buyControls(remoteBase);
    }

    function _buyControls(address remoteBase) private view returns (BuyControls memory v) {
        address localBase = bases[remoteBase].local;
        BuyControl storage c = _control[localBase];
        Limits storage lim = limits[remoteBase];
        v.currentExposure = totalCostBasis[localBase];
        uint256 maxExposure = lim.maxOpenExposure;
        v.exposureRoom = maxExposure == 0
            ? type(uint256).max
            : (maxExposure > v.currentExposure ? maxExposure - v.currentExposure : 0);
        v.realizedPnl = realizedPnl[localBase];
        v.realizedSinceResume = v.realizedPnl - c.drawdownBaseline;
        v.failureStreak = c.failureStreak;
        v.breakerTripped = c.breakerTripped;
        v.drawdownTripped = c.drawdownTripped;
        v.windowStart = c.windowStart;
        v.windowRemaining = type(uint256).max;
        if (lim.rollingWindow != 0 && lim.rollingWindowBuyCap != 0) {
            // a window that has elapsed is empty, whether or not a buy has restarted it yet
            v.windowSpent = block.timestamp - c.windowStart >= lim.rollingWindow ? 0 : c.windowSpent;
            v.windowRemaining = lim.rollingWindowBuyCap > v.windowSpent ? lim.rollingWindowBuyCap - v.windowSpent : 0;
        }
    }

    /// @notice The emergency freeze: `false` stops every mirrored trade, exits included. Fills are still classified and
    ///         the leader position still tracked while frozen.
    function setEnabled(bool enabled_) external onlyOwner {
        enabled = enabled_;
        emit EnabledChanged(enabled_);
    }

    /// @notice Exit-only mode: stop buying, keep following the leader out. In-band leader buys are still tracked, so exits
    ///         stay proportional. The freeze (`enabled == false`) takes precedence. Switching it sells nothing.
    function setExitOnly(bool exitOnly_) external onlyOwner {
        exitOnly = exitOnly_;
        emit ExitOnlyChanged(exitOnly_);
    }

    /// @notice Set the low-ETH threshold in wei (0 = off). The signal re-arms and the balance is checked at once.
    function setEthLowThreshold(uint128 threshold) external onlyOwner {
        ethLowThreshold = threshold;
        ethLowSignalled = false;
        emit EthLowThresholdSet(threshold);
        _observeEth(address(this).balance);
    }

    /// @notice Recovery for an over-counted leader position (a phantom buy that passed the band, or leader sales the watcher
    ///         cannot see or that were lost), which would otherwise leave every later exit of the token undersized. It can
    ///         only set the position to zero, and trades nothing itself. From then on the next leader sale of the token,
    ///         however small, asks for all the vault holds against that base, and so does each later one until it is gone.
    ///         Asking for more does NOT always sell more: the vault can end up HOLDING MORE than without the reset, either
    ///         because the larger request trips the exit's stricter fallback, or because, with a costly token or a starved
    ///         delivery, it runs out of gas where a smaller sale would have fitted (see "Partial exits"). Do NOT use it while exits of the token report
    ///         `CapacityExceeded`: use `withdraw`. While the whole holding fits one sale from the pool's own liquidity, and
    ///         gas suffices, a smaller and a larger request both fill in full. Selling more also frees room under an
    ///         exposure or per-token cap (and returns base to spend), so a later buy can be followed that would not have been.
    function resetLeaderPosition(address remoteToken) external onlyOwner {
        uint256 before_ = leaderPosition[remoteToken];
        leaderPosition[remoteToken] = 0;
        emit LeaderPositionReset(remoteToken, before_);
    }

    /// @notice Pay the vault's whole outstanding debt to the callback proxy, from its ETH balance. Anyone may call it, and
    ///         may send ETH with the call to fund the payment. ETH goes only to the proxy, which can already collect it;
    ///         anything sent beyond the debt stays in the vault, for the owner. Reverts if the balance is below the debt.
    function coverDebt() external payable {
        // see an earlier top-up before spending it, so the signal re-arms; the value sent with this call only passes
        // through to the proxy, so it is left out of this first look
        _observeEth(address(this).balance - msg.value);
        _coverDebt();
        _observeEth(address(this).balance);
    }

    function transferOwnership(address newOwner) external onlyOwner {
        if (newOwner == address(0)) revert ZeroAddress();
        pendingOwner = newOwner;
        emit OwnershipTransferStarted(owner, newOwner);
    }

    /// @notice Cancel a pending ownership transfer: the nominated account can no longer accept.
    function cancelOwnershipTransfer() external onlyOwner {
        address pending = pendingOwner;
        if (pending == address(0)) revert NotPendingOwner();
        pendingOwner = address(0);
        emit OwnershipTransferCancelled(owner, pending);
    }

    function acceptOwnership() external {
        if (msg.sender != pendingOwner) revert NotPendingOwner();
        emit OwnershipTransferred(owner, msg.sender);
        owner = msg.sender;
        pendingOwner = address(0);
    }

    /// @notice Withdraw `amount` of `token` (address(0) for the native balance) to the owner. This is the only way funds
    ///         leave the vault other than mirrored swaps and callback gas payments.
    function withdraw(address token, uint256 amount) external onlyOwner {
        if (token == address(0)) {
            _observeEth(address(this).balance);
            (bool ok,) = payable(owner).call{value: amount}("");
            if (!ok) revert TransferFailed();
            _observeEth(address(this).balance);
        } else {
            token.safeTransfer(owner, amount);
            // Inventory can never exceed what the vault holds: clamp each base's ledger in turn to what remains.
            // Cost basis shrinks in the same proportion as the inventory it belongs to, and PnL is untouched: tokens the
            // owner takes out are neither a realized gain nor a realized loss.
            uint256 remaining = IERC20Min(token).balanceOf(address(this));
            for (uint256 i = 0; i < _baseRemotes.length; i++) {
                address localBase = bases[_baseRemotes[i]].local;
                uint256 inv = inventory[localBase][token];
                uint256 kept = inv > remaining ? remaining : inv;
                if (kept != inv) {
                    uint256 cb = costBasis[localBase][token];
                    uint256 keptCb = FullMath.mulDiv(cb, kept, inv); // inv > kept >= 0, so inv > 0
                    costBasis[localBase][token] = keptCb;
                    uint256 total = totalCostBasis[localBase];
                    totalCostBasis[localBase] = total > cb - keptCb ? total - (cb - keptCb) : 0;
                    inventory[localBase][token] = kept;
                    // what the owner takes comes out of the unsold backlog first: it is the part the vault meant to be out of
                    uint256 owed = exitBacklog[localBase][token];
                    if (owed != 0) {
                        uint256 taken = inv - kept;
                        exitBacklog[localBase][token] = owed > taken ? owed - taken : 0;
                    }
                }
                remaining -= kept;
            }
        }
        emit Withdrawn(token, owner, amount);
    }

    // ------------------------------------------------------------------ mirroring

    /// @inheritdoc IMoochVault
    /// @dev Callable only by the callback proxy, on behalf of the bound watcher. Never reverts for a business reason:
    ///      anything that is not a trade is reported through `Skipped`.
    function mirror(
        address reactive,
        bytes32 leaderTx,
        address leader,
        address tokenSold,
        address tokenBought,
        uint256 amountSold,
        uint256 amountBought,
        uint8 provenance
    ) external onlyServiceProvider onlyCallbackSender(reactive) {
        _observeEth(address(this).balance); // every delivery, duplicates included: sees what the previous callback cost
        Fill memory f = Fill(leaderTx, tokenSold, tokenBought, amountSold, amountBought, provenance, 0);
        if (processed[leaderTx]) {
            _skip(f, SkipReason.Duplicate);
            return;
        }
        // Set before anything runs. Conscious v1 decision: a transient swap failure marks the leader transaction processed
        // and is NOT retried. The watcher fires once per leader swap, so there is no redelivery to retry from, and a retry
        // path would reopen replay and stale-price risk. The failure is reported through `Skipped` (SwapFailed or
        // GuardTripped) so the follower can see the divergence.
        processed[leaderTx] = true;
        // Classify first, before ANY gate on the follower's trade (freeze, exit-only, latches, caps, funds, guard): the
        // verdict decides what enters the tracked leader position, so it cannot depend on whether this vault would trade.
        // A buy that fails classification ends here, reported and untracked.
        if (!_classifyAndRecord(f, leader)) return;
        _follow(f, leader);
        _reportResidual(f, leader);
    }

    /// @dev The gates on the follower's trade, in order, then the trade.
    function _follow(Fill memory f, address leader) private {
        if (!enabled) {
            _skip(f, SkipReason.Disabled);
            return;
        }
        if (leader != LEADER) {
            _skip(f, SkipReason.WrongLeader);
            return;
        }
        if (f.amountSold == 0 || f.amountBought == 0) {
            _skip(f, SkipReason.InvalidPayload);
            return;
        }

        bool soldIsBase = bases[f.tokenSold].active;
        if (soldIsBase == bases[f.tokenBought].active) {
            _skip(f, SkipReason.NotBasePair); // neither side, or both sides, is a base asset
            return;
        }
        address remoteBase = soldIsBase ? f.tokenSold : f.tokenBought;
        address remoteToken = soldIsBase ? f.tokenBought : f.tokenSold;
        TokenConfig memory t = tokens[remoteToken];
        PoolConfig memory p = pools[remoteToken][remoteBase];
        if (!t.active || !p.active) {
            _skip(f, SkipReason.UnsupportedToken);
            return;
        }
        Limits storage lim = limits[remoteBase];
        // The buy tolerance for a token is the tighter of the per-base tolerance and the optional per-token one (0 = none).
        uint16 buySlippage = lim.maxSlippageBps;
        uint16 tokenSlippage = lim.perTokenMaxSlippageBps;
        if (tokenSlippage != 0 && tokenSlippage < buySlippage) buySlippage = tokenSlippage;
        Route memory r = Route(
            remoteBase,
            bases[remoteBase].local,
            t.local,
            p.fee,
            p.tickSpacing,
            buySlippage,
            lim.exitSlippageBps,
            lim.exitLeaderFloorBps,
            0,
            0
        );

        if (soldIsBase) _mirrorBuy(f, r);
        else _mirrorSell(f, r);
    }

    /// @dev After a leader sale (into a base or into another token), whatever became of the follower's own trade: if the
    ///      leader's tracked position in the token is now zero, report what the vault still holds of it against each base.
    function _reportResidual(Fill memory f, address leader) private {
        if (leader != LEADER || f.amountSold == 0 || f.amountBought == 0) return;
        if (bases[f.tokenSold].active) return; // a buy, or one base for another
        address local = tokens[f.tokenSold].local;
        if (local == address(0) || leaderPosition[f.tokenSold] != 0) return;
        for (uint256 i = 0; i < _baseRemotes.length; i++) {
            address localBase = bases[_baseRemotes[i]].local;
            uint256 held = inventory[localBase][local];
            if (held != 0) emit ExitResidual(f.leaderTx, local, localBase, held);
        }
    }

    /// @dev The leader sold a base asset for a token. The fill is already classified and tracked. The buy path, in this
    ///      exact order (the freeze and the payload checks in `mirror` come before it):
    ///      0. Exit-only mode skips the buy (`ExitOnly`) and touches nothing.
    ///      1. Latching gates, checked first and skipping the buy without touching the swap: the failure-streak breaker is
    ///         latched; the drawdown halt is latched; or the drawdown condition holds now (then the latch is set, the trip
    ///         event emitted, and the buy skipped). A gated buy is not an execution failure and leaves the streak alone.
    ///      2. Size: `spend` is the minimum of the leader's own notional, the vault's balance, the exposure room, the
    ///         rolling-window room (after the tumbling reset) and the per-trade cap.
    ///      3. A zero `spend`, or one below `minBuySize`, is skipped with the reason of the tightest binding limit. The
    ///         minimum output is the higher of the leader's fill ratio times `spend` less `maxSlippageBps` and the wide
    ///         local-spot floor (`BUY_LOCAL_FLOOR_BPS`, see "Dual floors"): the buy path now reads the pool's slot0 once.
    ///      4. Otherwise the swap runs. On success the executed input is added to the window spend and the failure streak
    ///         resets; on a hard swap failure the streak grows and may latch the breaker; a guard trip is skipped and leaves
    ///         the streak unchanged. Nothing is spent on a failure, so no accounting or window spend changes then.
    ///
    ///      Reported reason when a buy is skipped for size. A limit binds if it is strictly below every limit before it, so
    ///      the tightest wins and a tie goes to the earlier one. The order is (1) balance, `InsufficientFunds`; (2) exposure
    ///      room, `ExposureExceeded`; (3) per-token room, `TokenCapExceeded`; (4) window room, `WindowCapExceeded`; (5) the
    ///      per-trade cap, which has no reason of its own and reports `BelowMinBuy`. If nothing binds (the leader's own notional is below `minBuySize`) the reason is
    ///      `BelowMinBuy` too. The order puts what is structural and long lived before what is transient or a configuration
    ///      choice.
    ///
    ///      Rolling window: a TUMBLING window. When the window has elapsed it restarts at the next buy attempt that reaches
    ///      sizing. It is O(1) and so cheap enough for the callback gas budget, but a buyer can spend a full cap just before
    ///      a boundary and another just after, so up to two windows of volume can land close together. That is the accepted
    ///      trade-off.
    function _mirrorBuy(Fill memory f, Route memory r) private {
        // 0. exit-only: the owner takes no new exposure. The fill is already classified and tracked, so later exits stay
        //    proportional. Checked before the latches so no latch is set or evaluated while the mode is on.
        if (exitOnly) {
            _skip(f, SkipReason.ExitOnly);
            return;
        }
        Limits storage lim = limits[r.remoteBase];
        BuyControl storage c = _control[r.localBase];

        // 1. latching gates
        if (c.breakerTripped) {
            _skip(f, SkipReason.BreakerTripped);
            return;
        }
        if (c.drawdownTripped) {
            _skip(f, SkipReason.DrawdownTripped);
            return;
        }
        uint256 maxDrawdown = lim.maxDrawdown;
        if (maxDrawdown != 0) {
            int256 pnl = realizedPnl[r.localBase];
            // cumulative realized loss since the last resume, not a peak-to-trough drawdown
            if (pnl - c.drawdownBaseline <= -SafeCast.toInt256(maxDrawdown)) {
                c.drawdownTripped = true;
                emit DrawdownHaltTripped(r.localBase, pnl, c.drawdownBaseline, maxDrawdown);
                _skip(f, SkipReason.DrawdownTripped);
                return;
            }
        }

        // 2. size
        uint256 windowSpent;
        bool windowOn = lim.rollingWindow != 0 && lim.rollingWindowBuyCap != 0;
        if (windowOn) {
            if (block.timestamp - c.windowStart >= lim.rollingWindow) {
                c.windowStart = uint64(block.timestamp); // a timestamp does not reach 2^64
                c.windowSpent = 0;
            }
            windowSpent = c.windowSpent;
        }
        uint256 spend = f.amountSold; // the leader's notional, in base asset units
        SkipReason binding = SkipReason.BelowMinBuy;
        uint256 room = IERC20Min(r.localBase).balanceOf(address(this));
        if (room < spend) {
            spend = room;
            binding = SkipReason.InsufficientFunds;
        }
        uint256 limit = lim.maxOpenExposure;
        if (limit != 0) {
            uint256 deployed = totalCostBasis[r.localBase];
            room = limit > deployed ? limit - deployed : 0;
            if (room < spend) {
                spend = room;
                binding = SkipReason.ExposureExceeded;
            }
        }
        limit = lim.perTokenCap;
        if (limit != 0) {
            uint256 inToken = costBasis[r.localBase][r.localToken]; // base already deployed into this token
            room = limit > inToken ? limit - inToken : 0;
            if (room < spend) {
                spend = room;
                binding = SkipReason.TokenCapExceeded;
            }
        }
        if (windowOn) {
            limit = lim.rollingWindowBuyCap;
            room = limit > windowSpent ? limit - windowSpent : 0;
            if (room < spend) {
                spend = room;
                binding = SkipReason.WindowCapExceeded;
            }
        }
        room = lim.perTradeCap;
        if (room < spend) {
            spend = room;
            binding = SkipReason.BelowMinBuy;
        }
        bool clipped = spend < f.amountSold;

        // 3. dust and zero
        uint256 minBuy = lim.minBuySize;
        if (spend == 0 || (minBuy != 0 && spend < minBuy)) {
            _skip(f, binding);
            return;
        }

        // The leader's fill ratio is the sandwich defence: it cannot be moved from this chain. The tolerance covers basis
        // and drift.
        (bool floorOk, uint256 minOut) = _leaderMinOut(spend, f.amountBought, f.amountSold, r.maxSlippageBps);
        if (!floorOk) {
            _skip(f, SkipReason.InvalidPayload); // the leader's fill ratio does not fit 256 bits at this size
            return;
        }
        if (minOut == 0) {
            _skip(f, SkipReason.ZeroSize);
            return;
        }
        // The wide local sanity floor: the effective floor is the higher of the two. It is slack whenever the leader's ratio
        // is sane and binds only against an absurdly low leader ratio.
        uint160 sqrtPrice = _sqrtPrice(r);
        if (sqrtPrice == 0) {
            _skip(f, SkipReason.SwapFailed);
            return;
        }
        (bool quoteOk, uint256 quoted) = _quote(sqrtPrice, r.localBase < r.localToken, spend);
        if (!quoteOk) {
            _skip(f, SkipReason.MarketUnfillable); // an extreme pool price: the expected output is not representable
            return;
        }
        uint256 localMin = FullMath.mulDiv(quoted, BPS - BUY_LOCAL_FLOOR_BPS, BPS);
        if (localMin > minOut) minOut = localMin;

        // 4. execute
        (bool ok, uint256 spent, bool guardTripped, bool capacitySkip, bool marketSkip) =
            _execute(f, r, true, spend, minOut, clipped, 0);
        if (ok) {
            if (windowOn) c.windowSpent += spent; // only a successful buy counts, and only what actually left the vault
            if (c.failureStreak != 0) c.failureStreak = 0;
        } else if (!guardTripped && !capacitySkip && !marketSkip) {
            // Only a hard swap failure counts. A guard trip is the vault refusing a price worse than the leader's by more
            // than the tolerance, which is routine cross-chain price divergence: it is reported as a skip and leaves the
            // streak alone, neither growing nor resetting it. A capacity skip (the swap ran out of its gas allowance, a
            // heavy token) is a sizing problem with one token, not a malfunction, and also leaves the streak alone. So does a
            // market skip (the pool sits at its price limit): the breaker counts genuine malfunction only.
            uint16 streak = c.failureStreak;
            if (streak < type(uint16).max) streak++;
            c.failureStreak = streak;
            uint16 threshold = lim.failureStreakThreshold;
            if (threshold != 0 && streak >= threshold) {
                c.breakerTripped = true;
                emit BuyBreakerTripped(r.localBase, streak, threshold);
            }
        }
    }

    /// @dev The leader sold a token for a base asset. The exit is proportional: with `leaderPosBefore` the leader's tracked
    ///      position in the token before this sale, the leader sold fraction f = min(amountSold / leaderPosBefore, 1) of it,
    ///      and the vault sells f of its OWN inventory (`invBefore`). The denominator is the leader's position and the
    ///      quantity scaled is the follower's holding, so buys that were capped, clipped or skipped do not distort the exit.
    ///      Rounding is down at both steps; the final exit (f = 1) asks for everything that remains. What is actually sold
    ///      depends on the price floor and on gas (see "Partial exits").
    ///
    ///      If the leader's position is zero there is no fraction to compute (the leader sold something this vault never
    ///      saw acquired, or has already sold all it was told about). The vault then exits its ENTIRE remaining inventory of
    ///      the token. This is a deliberate branch that favors reducing risk; it also lets a later leader sale retry an
    ///      exit that was left unfinished, though a request that large can fail again. `clipped` is true when f was clamped to 1 (the
    ///      leader sold more than its tracked position) or in the zero-position branch.
    ///
    ///      `perTradeCap` is deliberately NOT applied: the cap governs exposure (buys), and exits are never throttled.
    function _mirrorSell(Fill memory f, Route memory r) private {
        uint256 invBefore = inventory[r.localBase][r.localToken];
        if (invBefore == 0) {
            _skip(f, SkipReason.InsufficientInventory);
            return;
        }
        // What this exit asks for: everything still owed from earlier exits, plus the leader's fraction of the rest. The rest
        // is the holding that matches the leader's tracked position, so the vault stays proportional to it and catches up.
        uint256 owed = exitBacklog[r.localBase][r.localToken];
        if (owed > invBefore) owed = invBefore;
        uint256 amountIn;
        bool clipped;
        if (f.leaderPosBefore == 0) {
            amountIn = invBefore;
            clipped = true;
        } else {
            // Saturate before dividing: if the leader sold at least its whole tracked position the fraction is 1, and the
            // mulDiv below then only ever sees a result below 1e18, so no amount of any size can overflow or revert.
            uint256 fraction;
            if (f.amountSold >= f.leaderPosBefore) {
                fraction = WAD;
                clipped = f.amountSold > f.leaderPosBefore;
            } else {
                fraction = FullMath.mulDiv(f.amountSold, WAD, f.leaderPosBefore);
            }
            amountIn = owed + FullMath.mulDiv(invBefore - owed, fraction, WAD);
        }
        if (amountIn == 0) {
            _skip(f, SkipReason.ZeroSize); // a tiny fraction of a tiny inventory rounds to nothing; a later exit finishes it
            return;
        }
        // The exit reference is the local pre-trade price: by default no leader floor and no chase check, so cross-chain basis
        // can never block an unwind. The tolerance is the wider exit tolerance. An owner who prefers sandwich protection on a
        // thin pool can switch on the leader-ratio floor (`exitLeaderFloorBps`, below).
        (uint160 sqrtPrice, uint24 swapFee) = _spotAndFee(r);
        if (sqrtPrice == 0) {
            _skip(f, SkipReason.SwapFailed);
            return;
        }
        bool zeroForOne = r.localToken < r.localBase;
        (bool quoteOk, uint256 expectedOut) = _quote(sqrtPrice, zeroForOne, amountIn);
        if (!quoteOk) {
            _skip(f, SkipReason.MarketUnfillable); // an extreme pool price: the expected output is not representable
            return;
        }
        // The exit band (legs-detected payloads only): the leader's implied sale price against this pool's spot. A refused exit
        // still counts in the tracked position. It adds nothing to the backlog: the vault refused it, it did not try.
        if (_bandsApply(f.provenance) && !_inRefBand(f, amountIn, expectedOut, exitBandBps[r.remoteBase])) {
            _skip(f, SkipReason.RatioOutOfBand);
            return;
        }
        uint256 minOut = FullMath.mulDiv(expectedOut, BPS - r.exitSlippageBps, BPS);
        if (minOut == 0) {
            _skip(f, SkipReason.ZeroSize);
            return;
        }
        // The floor as a share of the spot value, for the price limit.
        uint256 floorRatio = uint256(BPS - r.exitSlippageBps) * (WAD / BPS);
        // Optional second floor (off when 0): the leader's fill ratio (base per token) applied to what is being sold, less
        // the configured tolerance. The effective floor is the higher of the two, so a sandwiched exit does not dump.
        uint16 leaderFloorBps = r.exitLeaderFloorBps;
        if (leaderFloorBps != 0) {
            (bool leaderOk, uint256 leaderMin) = _leaderMinOut(amountIn, f.amountBought, f.amountSold, leaderFloorBps);
            if (!leaderOk) {
                _skip(f, SkipReason.InvalidPayload);
                return;
            }
            if (leaderMin > minOut) {
                minOut = leaderMin;
                (bool ratioOk, uint256 leaderRatio) = _tryMulDiv(leaderMin, WAD, expectedOut);
                floorRatio = ratioOk ? leaderRatio : type(uint128).max; // at or above the spot: nothing can fit
            }
        }
        // From here the vault is trying to sell `amountIn`. What it does not sell is owed to later exits, with one exception:
        // after a capacity failure nothing is carried, earlier amounts included. An amount too large to sell within the
        // callback's gas would otherwise be part of every later request, and each of those would fail the same way.
        (uint256 sold, bool outOfGas) =
            _sellWithinFloor(f, r, sqrtPrice, swapFee, floorRatio, amountIn, minOut, clipped, invBefore);
        // `sold` can exceed `amountIn` only with a token that takes more from the sender than it was asked to send
        exitBacklog[r.localBase][r.localToken] = outOfGas || sold >= amountIn ? 0 : amountIn - sold;
    }

    /// @dev Try to sell `amountIn` above the floor, in part if need be. Returns the amount that actually left the vault, and
    ///      whether the attempt failed for lack of gas.
    function _sellWithinFloor(
        Fill memory f,
        Route memory r,
        uint160 sqrtPrice,
        uint24 swapFee,
        uint256 floorRatio,
        uint256 amountIn,
        uint256 minOut,
        bool clipped,
        uint256 invBefore
    ) private returns (uint256 sold, bool outOfGas) {
        bool fits;
        (fits, r.priceLimit, r.strictLimit) =
            _exitLimits(sqrtPrice, r.localToken < r.localBase, floorRatio, swapFee);
        if (!fits) {
            // the pool's fee alone, or the leader floor, or the end of the price range already puts the very first unit
            // under the floor
            _skip(f, SkipReason.GuardTripped);
            return (0, false);
        }
        (, sold,, outOfGas,) = _execute(f, r, false, amountIn, minOut, clipped, invBefore);
    }

    /// @dev The two price limits of an exit. Let `k` be the marginal price the pool may reach, as a share of spot, so that
    ///      what is received after the swap fee is the floor (plus `EXIT_LIMIT_MARGIN`). In square-root price terms:
    ///      `limit` is spot times `k` (down for a sale of currency0, up for currency1). With constant liquidity the AVERAGE
    ///      price of a fill ending there is exactly spot times `k`, so this sells the most that keeps the whole fill above
    ///      the floor. `strict` is spot times `(1 + k) / 2`, which never passes the square root of `k`: every single unit
    ///      sold before it clears the floor, whatever the shape of the liquidity. It is the fallback when uneven liquidity
    ///      would pull the average of the first under the floor. `fits` is false when not even the first unit clears it.
    function _exitLimits(uint160 sqrtPrice, bool zeroForOne, uint256 floorRatio, uint24 swapFee)
        private
        pure
        returns (bool fits, uint160 limit, uint160 strict)
    {
        if (floorRatio >= WAD || swapFee >= FEE_DENOMINATOR) return (false, 0, 0);
        uint256 k = FullMath.mulDivRoundingUp(floorRatio + EXIT_LIMIT_MARGIN, FEE_DENOMINATOR, FEE_DENOMINATOR - swapFee);
        if (k >= WAD) return (false, 0, 0);
        uint256 a;
        uint256 b;
        if (zeroForOne) {
            // the price falls: round the limits up, which stops the swap earlier
            a = FullMath.mulDivRoundingUp(sqrtPrice, k, WAD);
            b = FullMath.mulDivRoundingUp(sqrtPrice, WAD + k, 2 * WAD);
            uint256 lowest = TickMath.MIN_SQRT_PRICE + 1;
            if (a < lowest) a = lowest;
            if (b < lowest) b = lowest;
            fits = b < sqrtPrice;
        } else {
            // the price rises: round the limits down
            a = FullMath.mulDiv(sqrtPrice, WAD, k);
            b = FullMath.mulDiv(sqrtPrice, 2 * WAD, WAD + k);
            uint256 highest = TickMath.MAX_SQRT_PRICE - 1;
            if (a > highest) a = highest;
            if (b > highest) b = highest;
            fits = b > sqrtPrice;
        }
        // `fits` guarantees `strict` is strictly beyond the spot, and `limit` is at least as far
        return (fits, uint160(a), uint160(b));
    }

    /// @dev The bands apply to every provenance except an explicit exemption list, which holds only the retired value
    ///      (`PROVENANCE_DIRECT`, legs confirmed by the pool's own Swap log, which no deployable watcher sends). Any unknown
    ///      value is treated as the weakest evidence and gets the bands; nothing reverts, so a newer watcher's value is still
    ///      mirrored. A future stronger provenance is exempted deliberately by adding it here.
    function _bandsApply(uint8 provenance) private pure returns (bool) {
        return provenance != PROVENANCE_DIRECT;
    }

    /// @dev The band test for both directions. For a fill detected from the leader's legs alone, the leader's implied output
    ///      for `amount` of its input (`amount * amountBought / amountSold`, raw units) must lie within `band` basis points
    ///      of what this vault's own pool spot quotes for `amount` (`quoted`, which ignores fee and impact). Classification
    ///      passes the leader's whole input; the exit band passes the amount the vault would sell. A band of 0 is off. Never
    ///      reverts: a result that does not fit 256 bits is treated as out of band. The leader's own fee and impact, and
    ///      honest cross-chain divergence, are inside the band by construction of its size; an implied ratio far from this
    ///      pool's spot is not a price a swap would have produced.
    function _inRefBand(Fill memory f, uint256 amount, uint256 quoted, uint16 band) private pure returns (bool) {
        if (band == 0) return true;
        (bool ok, uint256 implied) = _tryMulDiv(amount, f.amountBought, f.amountSold);
        if (!ok) return false;
        (bool loOk, uint256 lo) = _tryMulDiv(quoted, BPS - band, BPS);
        (bool hiOk, uint256 hi) = _tryMulDiv(quoted, BPS + band, BPS);
        if (!loOk) return false;
        if (!hiOk) hi = type(uint256).max;
        return implied >= lo && implied <= hi;
    }

    /// @dev Minimum output for a buy: the leader's fill ratio `priceNum / priceDen` (output per input, raw units, which carry
    ///      over because decimals are checked to match) applied to `amountIn`, less the tolerance. Two floors.
    ///      Never reverts: `ok` is false when the scaled amount is not representable (a pathological payload), and the
    ///      caller skips.
    function _leaderMinOut(uint256 amountIn, uint256 priceNum, uint256 priceDen, uint16 slippageBps)
        private
        pure
        returns (bool ok, uint256 floor)
    {
        uint256 expected;
        (ok, expected) = _tryMulDiv(amountIn, priceNum, priceDen);
        if (ok) floor = FullMath.mulDiv(expected, BPS - slippageBps, BPS);
    }

    /// @dev `a * b / d` rounded down, or `ok = false` instead of a revert when `d` is zero or the result does not fit 256
    ///      bits. The result fits exactly when the high word of the 512-bit product is below `d`, which is the same condition
    ///      `FullMath.mulDiv` reverts on, so the call after the check cannot revert.
    function _tryMulDiv(uint256 a, uint256 b, uint256 d) private pure returns (bool ok, uint256 r) {
        if (d == 0) return (false, 0);
        uint256 prod1;
        unchecked {
            uint256 prod0 = a * b;
            uint256 mm = mulmod(a, b, type(uint256).max);
            prod1 = mm - prod0 - (mm < prod0 ? 1 : 0);
        }
        if (d <= prod1) return (false, 0);
        return (true, FullMath.mulDiv(a, b, d));
    }

    /// @dev The current sqrt price (slot0) of the pool this route trades.
    /// @dev The route pool's current sqrt price and the swap fee (LP fee plus any protocol fee, in pips) for a sale of the
    ///      token for the base.
    function _spotAndFee(Route memory r) private view returns (uint160 sqrtPriceX96, uint24 swapFee) {
        uint24 protocolFee;
        uint24 lpFee;
        (sqrtPriceX96,, protocolFee, lpFee) =
            POOL_MANAGER.getSlot0(_poolKey(r.localBase, r.localToken, r.fee, r.tickSpacing).toId());
        uint16 directional = r.localToken < r.localBase ? protocolFee.getZeroForOneFee() : protocolFee.getOneForZeroFee();
        swapFee = directional == 0 ? lpFee : directional.calculateSwapFee(lpFee);
    }

    function _sqrtPrice(Route memory r) private view returns (uint160) {
        return _spotSqrtPrice(r.localBase, r.localToken, r.fee, r.tickSpacing);
    }

    function _spotSqrtPrice(address a, address b, uint24 fee, int24 tickSpacing)
        private
        view
        returns (uint160 sqrtPriceX96)
    {
        (sqrtPriceX96,,,) = POOL_MANAGER.getSlot0(_poolKey(a, b, fee, tickSpacing).toId());
    }

    /// @dev Output expected for `amountIn` at the pool's mid price `sqrtPriceX96`, in raw token units, ignoring the pool fee
    ///      and the trade's own price impact (the slippage tolerance absorbs both). The v4 price is
    ///      `price = token1 / token0 = (sqrtPriceX96 / 2^96)^2` in RAW units, so token decimals are already inside it and
    ///      need no separate handling. With the input being token0 (`zeroForOne`) the output is `amountIn * price`; with the
    ///      input being token1 it is `amountIn / price`. The square is taken at full precision (X192, or X128 when the sqrt
    ///      price is above 2^128, the same split Uniswap's oracle library uses) and each product goes through `mulDiv`, so
    ///      there is no intermediate overflow and a single rounding down.
    ///      Never reverts: at an extreme price with a very large amount the result may not fit 256 bits, and `ok` is then
    ///      false so the caller skips instead of reverting the whole callback.
    function _quote(uint160 sqrtPriceX96, bool zeroForOne, uint256 amountIn)
        private
        pure
        returns (bool ok, uint256 out)
    {
        if (sqrtPriceX96 <= type(uint128).max) {
            uint256 ratioX192 = uint256(sqrtPriceX96) * sqrtPriceX96;
            return zeroForOne
                ? _tryMulDiv(amountIn, ratioX192, 1 << 192)
                : _tryMulDiv(amountIn, 1 << 192, ratioX192);
        }
        uint256 ratioX128;
        (ok, ratioX128) = _tryMulDiv(sqrtPriceX96, sqrtPriceX96, 1 << 64);
        if (!ok) return (false, 0);
        return zeroForOne ? _tryMulDiv(amountIn, ratioX128, 1 << 128) : _tryMulDiv(amountIn, 1 << 128, ratioX128);
    }

    /// @param invBefore The inventory held before a sell (unused for buys); the average-cost release is taken over it.
    /// @return ok Whether the swap executed.
    /// @return spent The input that actually left the vault (0 when it failed).
    /// @return guardTripped True when the minimum-out guard refused the swap, as opposed to a hard swap failure.
    function _execute(
        Fill memory f,
        Route memory r,
        bool isBuy,
        uint256 amountIn,
        uint256 minOut,
        bool clipped,
        uint256 invBefore
    ) private returns (bool ok, uint256 spent, bool guardTripped, bool capacitySkip, bool marketSkip) {
        (address tokenIn, address tokenOut) = isBuy ? (r.localBase, r.localToken) : (r.localToken, r.localBase);
        // Gas capping. The swap gets everything except `SWAP_GAS_RESERVE`, which stays with this function so that, whatever
        // the swap does (including running out of gas), the bookkeeping and the event below complete and nothing is left
        // half written. For an exit's second attempt, with its smaller reserve, that was measured with `MAX_BASES` bases all
        // holding the token. The EVM already withholds 1/64 of the gas at a call; the cap is lowered to that bound if it
        // would exceed it, so `cap` is always the gas the swap really receives, and the reserve always exceeds the 1/64
        // that would otherwise bind unless the caller supplied more than 12.8M gas (then 1/64 itself exceeds the reserve).
        uint256 cap = _gasReserve(isBuy, r); // first what to keep back, then what the swap gets
        uint256 gasBefore = gasleft();
        if (gasBefore < cap + MIN_SWAP_GAS) {
            // The callback was provisioned with too little gas to run a swap and still finish: report, do not attempt.
            _skip(f, SkipReason.CapacityExceeded);
            return (false, 0, false, true, false);
        }
        cap = gasBefore - cap;
        uint256 maxForward = gasBefore - gasBefore / 64;
        if (cap > maxForward) cap = maxForward;
        try this.executeSwap{gas: cap}(tokenIn, tokenOut, r.fee, r.tickSpacing, amountIn, minOut, r.priceLimit) returns (
            uint256 out, uint256 used
        ) {
            ok = true;
            spent = used;
            // `spent` is what actually left the vault, which can be less than `amountIn` if the pool filled only part of it.
            if (isBuy) {
                inventory[r.localBase][r.localToken] += out;
                costBasis[r.localBase][r.localToken] += spent;
                totalCostBasis[r.localBase] += spent;
            } else {
                _accountSell(f, r, spent, out, invBefore);
            }
            emit Mirrored(f.leaderTx, isBuy, r.localToken, r.localBase, spent, out, clipped, f.provenance);
        } catch (bytes memory reason) {
            guardTripped = reason.length >= 4 && bytes4(reason) == BelowMinimumOut.selector;
            if (guardTripped) {
                if (r.priceLimit != r.strictLimit) {
                    // an exit whose liquidity is too uneven for the average-price limit: retry once at the limit where
                    // every unit clears the floor (`_exitLimits`)
                    r.priceLimit = r.strictLimit;
                    return _execute(f, r, isBuy, amountIn, minOut, clipped, invBefore);
                }
                _skip(f, SkipReason.GuardTripped);
                return (false, 0, true, false, false);
            }
            // A pool already at its price limit cannot fill this direction at any price: a market condition, not a
            // malfunction, so it is a skip that never touches the failure streak. The revert data alone is not trusted (a
            // token can revert with any bytes), so the pool's real price is checked against the limit too.
            if (_atPriceLimit(reason, tokenIn, tokenOut, r.fee, r.tickSpacing)) {
                _skip(f, SkipReason.MarketUnfillable);
                return (false, 0, false, false, true);
            }
            // An exit's limit is derived from the price read just above, so the pool can only report it as already passed if
            // the price it swaps at is not the one it reported: the price guard, not a malfunction.
            if (!isBuy && reason.length >= 4 && bytes4(reason) == PRICE_LIMIT_ALREADY_EXCEEDED) {
                _skip(f, SkipReason.GuardTripped);
                return (false, 0, true, false, false);
            }
            // A failure that consumed most of the gas it was given is the swap running out of gas, not a malfunction. It
            // cannot be told apart by the revert data: a plain out of gas inside the swap often surfaces as an empty or
            // wrapped error from an outer frame, which then returns the 1/64 it kept at each call level to us. With
            // roughly eight nested frames between this call and a token's transfer, an exhausted swap hands back about
            // 12% of the cap, so the line is drawn at 75% consumed: far above what a genuine early revert (a frozen
            // token, no liquidity) uses, and well below an exhausted swap.
            uint256 used = gasBefore - gasleft();
            if (used * 4 >= cap * 3) {
                _skip(f, SkipReason.CapacityExceeded);
                return (false, 0, false, true, false);
            }
            _skip(f, SkipReason.SwapFailed);
        }
    }

    function _gasReserve(bool isBuy, Route memory r) private pure returns (uint256) {
        return !isBuy && r.priceLimit == r.strictLimit ? RETRY_GAS_RESERVE : SWAP_GAS_RESERVE;
    }

    /// @dev True when a swap revert is the market refusing the direction rather than a malfunction: the revert is
    ///      PoolManager's `PriceLimitAlreadyExceeded` AND the pool's current price really sits at or beyond the price limit
    ///      this vault swaps with. The second condition makes the classification unforgeable by a token that reverts with
    ///      look-alike data. v4 has no other market-condition revert for an exact-input swap: running out of in-range
    ///      liquidity is not a revert (the swap fills partially and the output floor reports it as a guard trip), and the
    ///      other swap errors (`SwapAmountCannotBeZero`, `PriceLimitOutOfBounds`, `CurrencyNotSettled`, a token's own revert)
    ///      stay genuine failures.
    function _atPriceLimit(bytes memory reason, address tokenIn, address tokenOut, uint24 fee, int24 tickSpacing)
        private
        view
        returns (bool)
    {
        if (reason.length < 4 || bytes4(reason) != PRICE_LIMIT_ALREADY_EXCEEDED) return false;
        bool zeroForOne = tokenIn < tokenOut;
        (uint160 sqrtPriceX96,,,) = POOL_MANAGER.getSlot0(_poolKey(tokenIn, tokenOut, fee, tickSpacing).toId());
        uint160 limit = _priceLimit(zeroForOne);
        return zeroForOne ? sqrtPriceX96 <= limit : sqrtPriceX96 >= limit;
    }

    /// @dev Inventory, average-cost release and realized PnL for an executed sell. `sold` is the real executed input, so a
    ///      partial fill releases only its share. Every subtraction is floored, so no ledger can underflow.
    function _accountSell(Fill memory f, Route memory r, uint256 spent, uint256 out, uint256 invBefore) private {
        uint256 cur = inventory[r.localBase][r.localToken];
        uint256 sold = spent;
        if (sold > cur) sold = cur;
        if (sold > invBefore) sold = invBefore;
        inventory[r.localBase][r.localToken] = cur - sold;

        uint256 cb = costBasis[r.localBase][r.localToken];
        uint256 released = FullMath.mulDiv(cb, sold, invBefore); // sold <= invBefore, so released <= cb
        costBasis[r.localBase][r.localToken] = cb - released;
        uint256 total = totalCostBasis[r.localBase];
        totalCostBasis[r.localBase] = total > released ? total - released : 0;

        int256 pnl = SafeCast.toInt256(out) - SafeCast.toInt256(released);
        realizedPnl[r.localBase] += pnl;
        emit Realized(f.leaderTx, r.localToken, r.localBase, released, pnl);
    }

    /// @notice Performs the swap. External only so a failure can be caught and reported instead of reverting the callback.
    /// @return out Output received. @return spent Input that actually left the vault (balance change), which is what the
    ///         accounting uses rather than the requested amount.
    function executeSwap(
        address tokenIn,
        address tokenOut,
        uint24 fee,
        int24 tickSpacing,
        uint256 amountIn,
        uint256 minOut,
        uint160 priceLimit
    ) external returns (uint256 out, uint256 spent) {
        if (msg.sender != address(this)) revert NotSelf();
        uint256 inBefore = IERC20Min(tokenIn).balanceOf(address(this));
        uint256 outBefore = IERC20Min(tokenOut).balanceOf(address(this));
        bool zeroForOne = tokenIn < tokenOut;
        _swapExactIn(
            _poolKey(tokenIn, tokenOut, fee, tickSpacing),
            zeroForOne,
            amountIn,
            priceLimit == 0 ? _priceLimit(zeroForOne) : priceLimit
        );
        out = IERC20Min(tokenOut).balanceOf(address(this)) - outBefore;
        spent = inBefore - IERC20Min(tokenIn).balanceOf(address(this));
        if (priceLimit != 0) {
            // An exit may fill in part: the floor applies, pro rata, to what was actually sold. Selling nothing, or giving
            // tokens for nothing, is not a fill.
            if (spent == 0 || out == 0) revert BelowMinimumOut(out, minOut);
            minOut = FullMath.mulDiv(minOut, spent, amountIn);
        }
        if (out < minOut) revert BelowMinimumOut(out, minOut);
    }

    // ------------------------------------------------------------------ internals

    /// @dev The one place the tracked leader position is written by a fill. Runs once per leader transaction, before every
    ///      gate on the follower's trade, and sets `f.leaderPosBefore`. A fill that cannot be attributed (wrong leader, zero
    ///      amount, not exactly one base side) is left to the gates in `mirror` to report.
    ///      A SALE always lowers the position (floored at zero), pool or no pool, in band or not, whether the leader sold into
    ///      a base or into another token. A band-rejected phantom sale lowers it too (see "Classify first").
    ///      A BUY raises the position only if (1) a pool is configured for this token against this base, so that the fill can
    ///      be judged, and (2) the fill is in band against that pool's spot (or the band does not apply or is off). With no
    ///      configured pool nothing is tracked and the gates report the skip. With a pool, a fill that is out of band, or that
    ///      cannot be judged because the pool's price is unreadable, the pool is too thin or the quote is unrepresentable,
    ///      is reported here and the call ends: returns false.
    function _classifyAndRecord(Fill memory f, address leader) private returns (bool proceed) {
        if (leader != LEADER || f.amountSold == 0 || f.amountBought == 0) return true;
        bool soldIsBase = bases[f.tokenSold].active;
        if (soldIsBase == bases[f.tokenBought].active) {
            // One base for another says nothing about a token. Neither side a base (one token for another, or a sale into a
            // base since removed) is still a sale of `tokenSold`: lower its position. What was received is not tracked.
            if (!soldIsBase) {
                uint256 held = leaderPosition[f.tokenSold];
                if (held != 0) _setPosition(f, f.tokenSold, held, held > f.amountSold ? held - f.amountSold : 0);
            }
            return true;
        }
        address remoteToken = soldIsBase ? f.tokenBought : f.tokenSold;
        uint256 posBefore = leaderPosition[remoteToken];
        f.leaderPosBefore = posBefore;
        uint256 posAfter;
        if (soldIsBase) {
            TokenConfig memory t = tokens[remoteToken];
            PoolConfig memory p = pools[remoteToken][f.tokenSold];
            if (!t.active || !p.active) return true;
            uint16 band = _bandsApply(f.provenance) ? refBandBps[f.tokenSold] : 0;
            if (band != 0) {
                // The band compares prices, so the leader's whole fill is judged, independently of how much the vault would
                // spend: the leader's output against what this pool's spot quotes for the leader's input.
                address localBase = bases[f.tokenSold].local;
                PoolId id = _poolKey(localBase, t.local, p.fee, p.tickSpacing).toId();
                (uint160 sqrtPrice,,,) = POOL_MANAGER.getSlot0(id);
                if (sqrtPrice == 0) {
                    _skip(f, SkipReason.SwapFailed);
                    return false;
                }
                // A price with little liquidity behind it is cheap to move, so it can judge nothing: require the base side
                // of the pool's active virtual reserve to be at least one trade at the per-trade cap. With no active
                // liquidity that reserve is zero. This is a threshold, not a guarantee (see "Classify first").
                uint256 depth = POOL_MANAGER.getLiquidity(id);
                depth = localBase < t.local ? (depth << 96) / sqrtPrice : FullMath.mulDiv(depth, sqrtPrice, 1 << 96);
                if (depth < limits[f.tokenSold].perTradeCap) {
                    _skip(f, SkipReason.MarketUnfillable);
                    return false;
                }
                (bool quoteOk, uint256 quoted) = _quote(sqrtPrice, localBase < t.local, f.amountSold);
                if (!quoteOk) {
                    _skip(f, SkipReason.MarketUnfillable);
                    return false;
                }
                if (!_inRefBand(f, f.amountSold, quoted, band)) {
                    _skip(f, SkipReason.RatioOutOfBand);
                    return false;
                }
            }
            posAfter = posBefore + f.amountBought; // a leader buy adds what the leader received
        } else {
            posAfter = posBefore > f.amountSold ? posBefore - f.amountSold : 0; // a sell subtracts, floored at zero
        }
        _setPosition(f, remoteToken, posBefore, posAfter);
        return true;
    }

    function _setPosition(Fill memory f, address remoteToken, uint256 before_, uint256 after_) private {
        leaderPosition[remoteToken] = after_;
        emit LeaderPositionUpdated(f.leaderTx, remoteToken, before_, after_);
    }

    /// @dev Observe the ETH balance against the low threshold. Emits `EthLow` once when the balance is first seen below it,
    ///      and re-arms the first time it is seen at or above it again. The vault cannot hook the proxy's `pay` (not virtual
    ///      in the library), so a payment is seen at the next observation: the next callback, ETH withdrawal or `coverDebt`.
    function _observeEth(uint256 balance) private {
        uint256 threshold = ethLowThreshold;
        if (threshold == 0) return;
        if (balance < threshold) {
            if (!ethLowSignalled) {
                ethLowSignalled = true;
                emit EthLow(balance, threshold);
            }
        } else if (ethLowSignalled) {
            ethLowSignalled = false;
        }
    }

    function _skip(Fill memory f, SkipReason reason) private {
        emit Skipped(f.leaderTx, reason, f.tokenSold, f.tokenBought, f.provenance);
    }

    /// @dev Reads `decimals()` without trusting the token: a plain staticcall, success and a full word required, and the word
    ///      must fit a uint8. Used at configuration time only, never in the callback path.
    function _localDecimals(address token) private view returns (uint8) {
        (bool ok, bytes memory data) = token.staticcall(abi.encodeCall(IERC20Min.decimals, ()));
        if (!ok || data.length < 32) revert DecimalsUnavailable(token);
        uint256 d = abi.decode(data, (uint256));
        if (d > type(uint8).max) revert DecimalsUnavailable(token);
        return uint8(d);
    }

    function _configureBase(address remote, address local, uint8 remoteDecimals, Limits memory limits_) private {
        if (remote == address(0) || local == address(0)) revert ZeroAddress();
        if (tokens[remote].active || _isLocalToken[local]) revert InvalidBase();
        uint8 d = _localDecimals(local);
        if (d != remoteDecimals) revert DecimalsMismatch(d, remoteDecimals);
        BaseConfig memory existing = bases[remote];
        if (existing.local != address(0) && existing.local != local) revert InvalidBase(); // a remote keeps its local
        if (existing.local == address(0)) {
            if (_isLocalBase[local]) revert InvalidBase(); // each local base maps from one remote
            if (_baseRemotes.length == MAX_BASES) revert TooManyBases();
            _baseRemotes.push(remote);
            _isLocalBase[local] = true;
            refBandBps[remote] = REF_BAND_DEFAULT_BPS;
            emit RefBandSet(remote, REF_BAND_DEFAULT_BPS);
            exitBandBps[remote] = EXIT_BAND_DEFAULT_BPS;
            emit ExitBandSet(remote, EXIT_BAND_DEFAULT_BPS);
        }
        bases[remote] = BaseConfig(local, remoteDecimals, true);
        _setLimits(remote, limits_);
        emit BaseConfigured(remote, local, remoteDecimals);
    }

    function _setLimits(address remoteBase, Limits memory l) private {
        // No separate comparison for the buy tolerance: it may not exceed the exit one (below), which may not exceed
        // `widest`, so it cannot exceed `widest` either.
        uint16 widest = _contained() ? MAX_SLIPPAGE_BPS : UNCONTAINED_SLIPPAGE_BPS;
        if (l.perTradeCap == 0 || l.perTokenMaxSlippageBps > widest) {
            revert InvalidLimits();
        }
        // exits are never tighter than buys, and the chase premium is a fraction of the price
        if (l.exitSlippageBps > widest || l.exitSlippageBps < l.maxSlippageBps) {
            revert InvalidLimits();
        }
        // a drawdown above int256 max cannot be negated for the halt check, and would revert every later buy
        if (l.maxDrawdown > uint256(type(int256).max)) revert InvalidLimits();
        // the optional exit leader-ratio floor is off (0) or a tolerance of at most 50%
        if (l.exitLeaderFloorBps > MAX_EXIT_LEADER_FLOOR_BPS) revert InvalidLimits();
        // the window needs both a length and a cap, or neither: one without the other would silently do nothing
        if ((l.rollingWindow == 0) != (l.rollingWindowBuyCap == 0)) revert InvalidLimits();
        // a floor above the cap would skip every buy
        if (l.minBuySize > l.perTradeCap) revert InvalidLimits();
        limits[remoteBase] = l;
        emit LimitsUpdated(remoteBase, l);
    }

    /// @dev Whether the containment rules apply: always, in this contract. Internal and pure, so nothing outside can call,
    ///      set or change it. It is `virtual` for one reason: the test suite switches the rules off in a subclass, to
    ///      exercise the exit logic on pools and settings this vault refuses.
    function _contained() internal pure virtual returns (bool) {
        return true;
    }

    /// @dev Hookless pool key with the currencies sorted.
    function _poolKey(address a, address b, uint24 fee, int24 tickSpacing) private pure returns (PoolKey memory) {
        (address c0, address c1) = a < b ? (a, b) : (b, a);
        return PoolKey(Currency.wrap(c0), Currency.wrap(c1), fee, tickSpacing, IHooks(address(0)));
    }
}
