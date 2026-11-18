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

import {IMoochVault} from "./interfaces/IMoochVault.sol";
import {IERC20Min} from "./interfaces/IERC20Min.sol";
import {V4Swapper} from "./libs/V4Swapper.sol";
import {SafeTransfer} from "./libs/SafeTransfer.sol";

/// @title MoochVault
/// @notice A follower's non-custodial vault on the destination chain. It mirrors one leader wallet's ERC20 swaps,
///         reported by a MoochWatcher on the Reactive network, inside hard limits the owner sets.
///
/// @dev Custody and trust model
///      - The owner is the only account that can move funds out, and `withdraw` always pays the owner.
///      - The only other caller that can make the vault act is the Reactive callback proxy, and only when the callback
///        comes from the one watcher this vault was deployed against (`_CALLBACK_SENDER`, immutable). The worst a
///        compromised or misbehaving watcher can do is cause bad swaps inside the owner's limits: base asset spent per
///        trade is capped, swaps must clear a minimum output derived from the leader's own fill price, and the vault
///        only trades a configured base asset against owner-approved tokens on owner-approved, hookless v4 pools.
///      - The vault holds a small native balance because the callback proxy collects callback gas from it
///        (`AbstractPayer.pay`). Keep it small.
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
///        "Leader position and proportional exits"). The cap limits exposure; exits are never throttled.
///      - Price safety: the leader's fill price (amountBought / amountSold, carried in the callback) sets the expected
///        output. The swap must return at least that minus the base's `maxSlippageBps`, otherwise it reverts and is
///        reported as a skipped trade. This is a guard relative to the leader's price, not an oracle.
///      - Idempotency: each leader transaction is handled at most once (`processed`).
///      - Every outcome that is not a trade is an event, so silent divergence from the leader is observable.
///
/// @dev Leader position and proportional exits
///      `leaderPosition[remoteToken]` is a running record, in origin-token units, of what the leader holds of a token as
///      far as this vault has been told: it rises by `amountBought` on every leader buy and falls by `amountSold` (floored
///      at zero) on every leader sell. It is a fact about the leader, so it is updated on every processed fill of the
///      followed leader that can be attributed to a token, whether or not the follower's trade executes, is clipped or
///      is skipped. A leader sell of fraction f = min(amountSold / positionBefore, 1) makes the vault sell f of its OWN
///      inventory, so a follower whose buys were capped or skipped still exits in proportion to what the leader sold.
///      With no tracked position there is no fraction to compute and the vault sells its whole remaining inventory.
///
/// @dev Cost basis and realized PnL (accounting only; nothing reads these yet)
///      Per local base and local token the vault keeps `costBasis` (base spent on the inventory still held), per base
///      `totalCostBasis`, and per base a signed `realizedPnl`. A buy adds the base actually spent. A sell releases
///      `costBasis * executedInput / inventoryBefore` (average cost) and adds `baseReceived - costReleased` to realized PnL.
///      Owner withdrawals that shrink inventory release cost basis in the same proportion without touching PnL.
///
/// @dev Fan-out. One vault is bound to one watcher and one leader. Serving many followers from one watcher is deferred;
///      when added it will use direct callbacks from the watcher to a registry of vaults, each deployed in full. It will
///      never use minimal-proxy clones, because the callback sender is a Solidity immutable that every clone would share.
contract MoochVault is IMoochVault, AbstractCallback, V4Swapper {
    using SafeTransfer for address;
    using StateLibrary for IPoolManager;

    uint16 public constant BPS = 10_000;
    /// @dev Fixed-point scale for the exit fraction.
    uint256 internal constant WAD = 1e18;
    /// @notice Upper bound the owner can set for any slippage tolerance (10%).
    uint16 public constant MAX_SLIPPAGE_BPS = 1_000;

    /// @dev Append only: existing values never change. The last four are reserved for the risk controls that store their
    ///      parameters in `Limits` today and are enforced in a later step; nothing emits them yet.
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
        GuardTripped, // the swap would have returned less than the minimum output
        SwapFailed, // the swap reverted for another reason (for example no liquidity)
        ExposureExceeded, // reserved: max open exposure per base
        TokenCapExceeded, // reserved: per-token cap
        WindowCapExceeded, // reserved: rolling-window buy cap
        BreakerTripped // reserved: failure-streak breaker or realized-drawdown stop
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

    /// @notice All limits for one base asset. Amounts are in that base asset's units. Stored per base.
    /// @dev ENFORCED today: `perTradeCap` (buys) and `maxSlippageBps`.
    ///      STORED ONLY, ENFORCED IN THE NEXT STEP: `perTokenCap`, `perTokenMaxSlippageBps`, `maxOpenExposure`,
    ///      `rollingWindow` and `rollingWindowBuyCap`. The per-token fields are defaults for every token; per-token
    ///      overrides, if needed, will reuse this struct in a mapping. Limits apply to buys only: exits are never limited.
    struct Limits {
        // Packed into one storage slot, so the two fields the callback reads cost two loads in total.
        uint16 maxSlippageBps; // tolerance versus the leader's fill price (enforced)
        uint16 perTokenMaxSlippageBps; // tighter tolerance for tokens, 0 = use maxSlippageBps (next step)
        uint32 rollingWindow; // seconds (next step)
        uint256 perTradeCap; // max base spent by one mirrored buy (enforced)
        uint256 perTokenCap; // max base deployed into any one token (next step)
        uint256 maxOpenExposure; // max base deployed across all open mirrored positions (next step)
        uint256 rollingWindowBuyCap; // max base bought within the rolling window (next step)
    }

    error NotOwner();
    error NotPendingOwner();
    error NotSelf();
    error ZeroAddress();
    error InvalidLimits();
    error InvalidToken();
    error InvalidBase();
    error UnknownBase();
    error DecimalsMismatch(uint8 local, uint8 remote);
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
    event BaseConfigured(address indexed remote, address indexed local, uint8 decimals);
    event BaseRemoved(address indexed remote);
    event TokenConfigured(
        address indexed remote, address indexed local, address indexed remoteBase, uint24 fee, int24 tickSpacing
    );
    event PoolRemoved(address indexed remoteToken, address indexed remoteBase);
    event TokenRemoved(address indexed remote);
    event LimitsUpdated(address indexed remoteBase, Limits limits);
    event EnabledChanged(bool enabled);
    event Withdrawn(address indexed token, address indexed to, uint256 amount);
    event OwnershipTransferStarted(address indexed previousOwner, address indexed newOwner);
    event OwnershipTransferred(address indexed previousOwner, address indexed newOwner);

    /// @notice The leader wallet this vault follows (fixed at deployment, matching the watcher's subscriptions).
    address public immutable LEADER;

    address public owner;
    address public pendingOwner;
    bool public enabled;

    mapping(address remoteBase => BaseConfig) public bases;
    mapping(address remoteBase => Limits) public limits;
    mapping(address remoteToken => TokenConfig) public tokens;
    mapping(address remoteToken => mapping(address remoteBase => PoolConfig)) public pools;
    /// @notice Per local base, per local token: the amount acquired by mirroring against that base and not yet sold.
    mapping(address localBase => mapping(address localToken => uint256)) public inventory;
    mapping(bytes32 leaderTx => bool) public processed;

    /// @notice The leader's tracked position per origin-chain token, in origin-token units. See the contract notes.
    mapping(address remoteToken => uint256) public leaderPosition;
    /// @notice Base spent on the inventory still held, per local base and local token, in base units.
    mapping(address localBase => mapping(address localToken => uint256)) public costBasis;
    /// @notice Sum of `costBasis` over tokens, per local base, in base units.
    mapping(address localBase => uint256) public totalCostBasis;
    /// @notice Cumulative realized profit and loss from mirrored sells, per local base, in base units. Signed.
    mapping(address localBase => int256) public realizedPnl;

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

    /// @dev The resolved route for a fill: which base, which token, which pool, and the limits that apply.
    struct Route {
        address localBase;
        address localToken;
        uint24 fee;
        int24 tickSpacing;
        uint256 perTradeCap;
        uint16 maxSlippageBps;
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
    ///         vault trades. Calling again for the same token with another base adds a pool against that base.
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
        BaseConfig memory b = bases[remoteBase];
        if (!b.active) revert UnknownBase();
        if (remote == address(0) || local == address(0) || bases[remote].active || _isLocalBase[local]) {
            revert InvalidToken();
        }
        uint8 d = IERC20Min(local).decimals();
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

    function setEnabled(bool enabled_) external onlyOwner {
        enabled = enabled_;
        emit EnabledChanged(enabled_);
    }

    function transferOwnership(address newOwner) external onlyOwner {
        if (newOwner == address(0)) revert ZeroAddress();
        pendingOwner = newOwner;
        emit OwnershipTransferStarted(owner, newOwner);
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
            (bool ok,) = payable(owner).call{value: amount}("");
            if (!ok) revert TransferFailed();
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
        // The leader's position is a fact about the leader, so it is recorded here, once per leader transaction, before
        // any check that can skip the follower's trade (disabled, unsupported token, no funds, guard, ...).
        f.leaderPosBefore = _recordLeaderFill(f, leader);
        if (!enabled) {
            _skip(f, SkipReason.Disabled);
            return;
        }
        if (leader != LEADER) {
            _skip(f, SkipReason.WrongLeader);
            return;
        }
        if (amountSold == 0 || amountBought == 0) {
            _skip(f, SkipReason.InvalidPayload);
            return;
        }

        bool soldIsBase = bases[tokenSold].active;
        if (soldIsBase == bases[tokenBought].active) {
            _skip(f, SkipReason.NotBasePair); // neither side, or both sides, is a base asset
            return;
        }
        address remoteBase = soldIsBase ? tokenSold : tokenBought;
        address remoteToken = soldIsBase ? tokenBought : tokenSold;
        TokenConfig memory t = tokens[remoteToken];
        PoolConfig memory p = pools[remoteToken][remoteBase];
        if (!t.active || !p.active) {
            _skip(f, SkipReason.UnsupportedToken);
            return;
        }
        Limits memory lim = limits[remoteBase];
        Route memory r =
            Route(bases[remoteBase].local, t.local, p.fee, p.tickSpacing, lim.perTradeCap, lim.maxSlippageBps);

        if (soldIsBase) _mirrorBuy(f, r);
        else _mirrorSell(f, r);
    }

    /// @dev The leader sold a base asset for a token. Spend base, clipped to the cap and to the vault's balance.
    function _mirrorBuy(Fill memory f, Route memory r) private {
        uint256 spend = f.amountSold; // the leader's notional, in base asset units
        bool clipped;
        if (spend > r.perTradeCap) {
            spend = r.perTradeCap;
            clipped = true;
        }
        uint256 bal = IERC20Min(r.localBase).balanceOf(address(this));
        if (bal == 0) {
            _skip(f, SkipReason.InsufficientFunds);
            return;
        }
        if (spend > bal) {
            spend = bal;
            clipped = true;
        }
        uint256 minOut = _minOut(spend, f.amountBought, f.amountSold, r.maxSlippageBps);
        if (minOut == 0) {
            _skip(f, SkipReason.ZeroSize);
            return;
        }
        _execute(f, r, true, spend, minOut, clipped, 0);
    }

    /// @dev The leader sold a token for a base asset. The exit is proportional: with `leaderPosBefore` the leader's tracked
    ///      position in the token before this sale, the leader sold fraction f = min(amountSold / leaderPosBefore, 1) of it,
    ///      and the vault sells f of its OWN inventory (`invBefore`). The denominator is the leader's position and the
    ///      quantity scaled is the follower's holding, so buys that were capped, clipped or skipped do not distort the exit.
    ///      Rounding is down at both steps; the final exit (f = 1) sells everything that remains, so dust cannot be stranded.
    ///
    ///      If the leader's position is zero there is no fraction to compute (the leader sold something this vault never
    ///      saw acquired, or has already sold all it was told about). The vault then exits its ENTIRE remaining inventory of
    ///      the token. This is a deliberate branch that favors reducing risk; it also lets a later leader sale retry an
    ///      exit that an earlier guard or swap failure left unfinished. `clipped` is true when f was clamped to 1 (the
    ///      leader sold more than its tracked position) or in the zero-position branch.
    ///
    ///      `perTradeCap` is deliberately NOT applied: the cap governs exposure (buys), and exits are never throttled.
    function _mirrorSell(Fill memory f, Route memory r) private {
        uint256 invBefore = inventory[r.localBase][r.localToken];
        if (invBefore == 0) {
            _skip(f, SkipReason.InsufficientInventory);
            return;
        }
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
            amountIn = FullMath.mulDiv(invBefore, fraction, WAD);
        }
        if (amountIn == 0) {
            _skip(f, SkipReason.ZeroSize); // a tiny fraction of a tiny inventory rounds to nothing; a later exit finishes it
            return;
        }
        uint256 minOut = _minOut(amountIn, f.amountBought, f.amountSold, r.maxSlippageBps);
        if (minOut == 0) {
            _skip(f, SkipReason.ZeroSize);
            return;
        }
        _execute(f, r, false, amountIn, minOut, clipped, invBefore);
    }

    /// @dev Expected output at the leader's price (`priceNum / priceDen` output per input) less the slippage tolerance.
    function _minOut(uint256 amountIn, uint256 priceNum, uint256 priceDen, uint16 slippageBps)
        private
        pure
        returns (uint256)
    {
        uint256 expected = FullMath.mulDiv(amountIn, priceNum, priceDen);
        return FullMath.mulDiv(expected, BPS - slippageBps, BPS);
    }

    /// @param invBefore The inventory held before a sell (unused for buys); the average-cost release is taken over it.
    function _execute(
        Fill memory f,
        Route memory r,
        bool isBuy,
        uint256 amountIn,
        uint256 minOut,
        bool clipped,
        uint256 invBefore
    ) private {
        (address tokenIn, address tokenOut) = isBuy ? (r.localBase, r.localToken) : (r.localToken, r.localBase);
        try this.executeSwap(tokenIn, tokenOut, r.fee, r.tickSpacing, amountIn, minOut) returns (
            uint256 out, uint256 spent
        ) {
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
            bool guard = reason.length >= 4 && bytes4(reason) == BelowMinimumOut.selector;
            _skip(f, guard ? SkipReason.GuardTripped : SkipReason.SwapFailed);
        }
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
        uint256 minOut
    ) external returns (uint256 out, uint256 spent) {
        if (msg.sender != address(this)) revert NotSelf();
        uint256 inBefore = IERC20Min(tokenIn).balanceOf(address(this));
        uint256 outBefore = IERC20Min(tokenOut).balanceOf(address(this));
        _swapExactIn(_poolKey(tokenIn, tokenOut, fee, tickSpacing), tokenIn < tokenOut, amountIn);
        out = IERC20Min(tokenOut).balanceOf(address(this)) - outBefore;
        spent = inBefore - IERC20Min(tokenIn).balanceOf(address(this));
        if (out < minOut) revert BelowMinimumOut(out, minOut);
    }

    // ------------------------------------------------------------------ internals

    /// @dev Records what the leader did. A fact about the leader, independent of anything the vault does next, so it does
    ///      not depend on mirroring being enabled, the token being allowlisted, a pool existing, funds, inventory, or the
    ///      swap succeeding. It applies only to a fill that can be attributed: the followed leader, non-zero amounts, and
    ///      exactly one side a configured base asset (otherwise there is no way to say which side is the token). Returns the
    ///      position before the fill (0 when nothing was recorded).
    function _recordLeaderFill(Fill memory f, address leader) private returns (uint256 posBefore) {
        if (leader != LEADER || f.amountSold == 0 || f.amountBought == 0) return 0;
        bool soldIsBase = bases[f.tokenSold].active;
        if (soldIsBase == bases[f.tokenBought].active) return 0;
        address remoteToken = soldIsBase ? f.tokenBought : f.tokenSold;
        posBefore = leaderPosition[remoteToken];
        uint256 posAfter;
        if (soldIsBase) posAfter = posBefore + f.amountBought; // a leader buy adds what the leader received
        else posAfter = posBefore > f.amountSold ? posBefore - f.amountSold : 0; // a sell subtracts, floored at zero
        leaderPosition[remoteToken] = posAfter;
        emit LeaderPositionUpdated(f.leaderTx, remoteToken, posBefore, posAfter);
    }

    function _skip(Fill memory f, SkipReason reason) private {
        emit Skipped(f.leaderTx, reason, f.tokenSold, f.tokenBought, f.provenance);
    }

    function _configureBase(address remote, address local, uint8 remoteDecimals, Limits memory limits_) private {
        if (remote == address(0) || local == address(0)) revert ZeroAddress();
        if (tokens[remote].active || _isLocalToken[local]) revert InvalidBase();
        uint8 d = IERC20Min(local).decimals();
        if (d != remoteDecimals) revert DecimalsMismatch(d, remoteDecimals);
        BaseConfig memory existing = bases[remote];
        if (existing.local != address(0) && existing.local != local) revert InvalidBase(); // a remote keeps its local
        if (existing.local == address(0)) {
            if (_isLocalBase[local]) revert InvalidBase(); // each local base maps from one remote
            _baseRemotes.push(remote);
            _isLocalBase[local] = true;
        }
        bases[remote] = BaseConfig(local, remoteDecimals, true);
        _setLimits(remote, limits_);
        emit BaseConfigured(remote, local, remoteDecimals);
    }

    function _setLimits(address remoteBase, Limits memory l) private {
        if (l.perTradeCap == 0 || l.maxSlippageBps > MAX_SLIPPAGE_BPS || l.perTokenMaxSlippageBps > MAX_SLIPPAGE_BPS) {
            revert InvalidLimits();
        }
        limits[remoteBase] = l;
        emit LimitsUpdated(remoteBase, l);
    }

    /// @dev Hookless pool key with the currencies sorted.
    function _poolKey(address a, address b, uint24 fee, int24 tickSpacing) private pure returns (PoolKey memory) {
        (address c0, address c1) = a < b ? (a, b) : (b, a);
        return PoolKey(Currency.wrap(c0), Currency.wrap(c1), fee, tickSpacing, IHooks(address(0)));
    }
}
