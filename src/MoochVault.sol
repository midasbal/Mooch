// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.29;

import {AbstractCallback} from "reactive-lib-omni/base/AbstractCallback.sol";
import {IPayable} from "reactive-lib-omni/interfaces/IPayable.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {Currency} from "v4-core/types/Currency.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {FullMath} from "v4-core/libraries/FullMath.sol";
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
///        so a follower never buys more than the leader did nor more than the cap. A mirrored SELL sells the leader's
///        token amount bounded only by mirrored inventory: the cap limits exposure, exits are never throttled.
///      - Price safety: the leader's fill price (amountBought / amountSold, carried in the callback) sets the expected
///        output. The swap must return at least that minus the base's `maxSlippageBps`, otherwise it reverts and is
///        reported as a skipped trade. This is a guard relative to the leader's price, not an oracle.
///      - Idempotency: each leader transaction is handled at most once (`processed`).
///      - Every outcome that is not a trade is an event, so silent divergence from the leader is observable.
///
/// @dev Fan-out. One vault is bound to one watcher and one leader. Serving many followers from one watcher is deferred;
///      when added it will use direct callbacks from the watcher to a registry of vaults, each deployed in full. It will
///      never use minimal-proxy clones, because the callback sender is a Solidity immutable that every clone would share.
contract MoochVault is IMoochVault, AbstractCallback, V4Swapper {
    using SafeTransfer for address;
    using StateLibrary for IPoolManager;

    uint16 public constant BPS = 10_000;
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
            uint256 remaining = IERC20Min(token).balanceOf(address(this));
            for (uint256 i = 0; i < _baseRemotes.length; i++) {
                address localBase = bases[_baseRemotes[i]].local;
                uint256 inv = inventory[localBase][token];
                if (inv > remaining) inv = remaining;
                inventory[localBase][token] = inv;
                remaining -= inv;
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
        Fill memory f = Fill(leaderTx, tokenSold, tokenBought, amountSold, amountBought, provenance);
        if (processed[leaderTx]) {
            _skip(f, SkipReason.Duplicate);
            return;
        }
        // Set before anything runs. Conscious v1 decision: a transient swap failure marks the leader transaction processed
        // and is NOT retried. The watcher fires once per leader swap, so there is no redelivery to retry from, and a retry
        // path would reopen replay and stale-price risk. The failure is reported through `Skipped` (SwapFailed or
        // GuardTripped) so the follower can see the divergence.
        processed[leaderTx] = true;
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
        _execute(f, r, true, spend, minOut, clipped);
    }

    /// @dev The leader sold a token for a base asset. Sell the leader's token amount (`amountSold`), bounded only by the
    ///      inventory this vault acquired by mirroring against that base and by the minimum-output guard. `perTradeCap` is
    ///      deliberately NOT applied: the cap governs exposure (buys), and exits are never throttled, so a leader's full
    ///      exit fully unwinds the vault's mirrored position in one callback. `clipped` is true only when the sale is
    ///      clamped to inventory. Known limitation: the leader's balance is not observable, so a leader's partial exit
    ///      (selling part of a large position) can be a larger proportional exit for the follower, whose mirrored position
    ///      is smaller than the leader's and is therefore sold down further, up to all of it.
    function _mirrorSell(Fill memory f, Route memory r) private {
        uint256 inv = inventory[r.localBase][r.localToken];
        if (inv == 0) {
            _skip(f, SkipReason.InsufficientInventory);
            return;
        }
        uint256 amountIn = f.amountSold;
        bool clipped;
        if (amountIn > inv) {
            amountIn = inv;
            clipped = true;
        }
        uint256 minOut = _minOut(amountIn, f.amountBought, f.amountSold, r.maxSlippageBps);
        if (minOut == 0) {
            _skip(f, SkipReason.ZeroSize);
            return;
        }
        _execute(f, r, false, amountIn, minOut, clipped);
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

    function _execute(Fill memory f, Route memory r, bool isBuy, uint256 amountIn, uint256 minOut, bool clipped)
        private
    {
        (address tokenIn, address tokenOut) = isBuy ? (r.localBase, r.localToken) : (r.localToken, r.localBase);
        try this.executeSwap(tokenIn, tokenOut, r.fee, r.tickSpacing, amountIn, minOut) returns (uint256 out) {
            if (isBuy) inventory[r.localBase][r.localToken] += out;
            else inventory[r.localBase][r.localToken] -= amountIn;
            emit Mirrored(f.leaderTx, isBuy, r.localToken, r.localBase, amountIn, out, clipped, f.provenance);
        } catch (bytes memory reason) {
            bool guard = reason.length >= 4 && bytes4(reason) == BelowMinimumOut.selector;
            _skip(f, guard ? SkipReason.GuardTripped : SkipReason.SwapFailed);
        }
    }

    /// @notice Performs the swap. External only so a failure can be caught and reported instead of reverting the callback.
    function executeSwap(
        address tokenIn,
        address tokenOut,
        uint24 fee,
        int24 tickSpacing,
        uint256 amountIn,
        uint256 minOut
    ) external returns (uint256 out) {
        if (msg.sender != address(this)) revert NotSelf();
        uint256 before = IERC20Min(tokenOut).balanceOf(address(this));
        _swapExactIn(_poolKey(tokenIn, tokenOut, fee, tickSpacing), tokenIn < tokenOut, amountIn);
        out = IERC20Min(tokenOut).balanceOf(address(this)) - before;
        if (out < minOut) revert BelowMinimumOut(out, minOut);
    }

    // ------------------------------------------------------------------ internals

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
