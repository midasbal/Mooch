// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.29;

import {AbstractReactive} from "reactive-lib-omni/base/AbstractReactive.sol";
import {ISystemContract} from "reactive-lib-omni/interfaces/ISystemContract.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {Currency} from "v4-core/types/Currency.sol";

import {IMoochVault, PROVENANCE_DIRECT} from "./interfaces/IMoochVault.sol";

/// @title MoochWatcher
/// @notice Reactive contract (Lasna) that watches one leader wallet on an origin chain, recognises its ERC20 swaps and asks
///         a MoochVault on the destination chain to mirror them.
///
/// @dev Detection. Uniswap v4's Swap event names the router, not the trader, so a wallet's swaps cannot be filtered from
///      Swap logs. Instead the leader's ERC20 Transfer logs are subscribed (OUT: topic1 = leader, IN: topic2 = leader) for
///      an allowlist of tokens. A swap is reconstructed as a Transfer OUT of one token and a Transfer IN of a different
///      token with the same origin transaction hash. Each log reaches `react` as a separate call, in no guaranteed order,
///      so state is kept per transaction hash.
///
///      Corroboration. A pair of legs alone can be a coincidence (a multicall that sells one token and receives another
///      from an unrelated source). The pair is therefore confirmed only against the PoolManager's own Swap log in the same
///      transaction, for an allowlisted pool: the pool must show the swapper paying exactly the amount the leader sent out
///      and receiving exactly the amount the leader took in, in the same tokens and direction. Swap logs from the pools
///      listed at construction are subscribed too. Cost: a reaction for every swap on those pools, whoever made it.
///
///      Ambiguity is rejected, never guessed. If one transaction shows more than one distinct token on either side, no
///      swap is reported. Multi-hop swaps (no single pool trades the leader's two tokens directly) are not confirmed in v1.
///
///      Skips. A swap the vault cannot mirror is reported when it can be seen: a swap through a native-currency pool (the
///      native leg has no ERC20 Transfer) or through a pool containing a token this watcher does not follow. Both rely on
///      the pool being listed at construction; a swap through an unlisted pool that leaves a single leg is not observable.
///
///      Lifecycle. The parameters of every subscription are stored, so the owner can add or remove followed tokens and
///      listed pools, pause and resume callbacks, retire the watcher (remove every subscription, irreversibly) and take the
///      lREACT reserve back. The owner cannot touch any vault's funds; the worst it can do is stop the watcher.
///
///      Reflexivity guard. Swap logs whose sender is the vault are ignored. With the leader on one chain and the vault on
///      another this never triggers; it keeps a same-chain deployment from reacting to its own mirror trades.
contract MoochWatcher is AbstractReactive {
    uint256 public constant TRANSFER_T = uint256(keccak256("Transfer(address,address,uint256)"));
    uint256 public constant SWAP_T =
        uint256(keccak256("Swap(bytes32,address,int128,int128,uint160,uint128,int24,uint24)"));
    /// @notice Minimum callback gas limit. The callback proxy withholds gas before it calls the vault: on Base Sepolia it
    ///         sets aside `_extraGas` (80,000) for its own accounting and `_maxChargeGas` (50,000) for settling payment, 130k
    ///         in all (read from the proxy on 2026-11-18; the values are per-proxy and owner-changeable, so re-read them
    ///         before deployment). A request of 650,000 therefore forwards 520,000 to the vault. The costliest measured vault
    ///         callback is the first-ever buy with every buy control enabled, 367k in the unit environment, which leaves
    ///         about 150k of margin. Reactive bills on gas used plus a fixed surcharge, not gas requested, so the higher
    ///         ceiling costs nothing at steady state.
    uint64 public constant MIN_CALLBACK_GAS = 650_000;
    /// @notice Maximum callback gas limit, kept at the 900k react cap.
    uint64 public constant MAX_CALLBACK_GAS = 900_000;

    enum SkipReason {
        NativeLeg, // the swap used a native-currency pool; the native leg has no ERC20 Transfer, so it cannot be mirrored
        UnwatchedToken, // the swap involved a token this watcher does not follow
        Paused // the swap was confirmed while the watcher was paused or retired, so no callback was requested
    }

    struct PoolInfo {
        address currency0;
        address currency1;
        bool configured;
    }

    /// @dev Per origin transaction. Legs accumulate across `react` calls.
    struct TxState {
        address tokenOut; // the leader's OUT token (sold)
        bool hasOut;
        bool hasIn;
        bool ambiguous;
        bool done;
        bool skipEmitted;
        address tokenIn; // the leader's IN token (bought)
        uint128 amountOut;
        uint128 amountIn;
        bytes32 flaggedPool; // a configured pool in this tx that cannot be mirrored
    }

    /// @dev Net amounts the pool's Swap logs show for one ordered token pair within one transaction.
    struct Flow {
        uint128 paid;
        uint128 got;
    }

    error NotOwner();
    error VaultAlreadySet();
    error ZeroAddress();
    error GasLimitTooLow();
    error GasLimitTooHigh();
    error EmptyTokenList();
    error Retired();
    error AlreadyWatched();
    error NotWatched();
    error PoolAlreadyListed();
    /// @notice v1 follows hookless pools only: a hook can run code inside the leader's transaction and so distort or
    ///         suppress detection.
    error HookedPool();
    /// @notice The vault address holds no contract code, so callbacks to it could never be received.
    error VaultHasNoCode();
    error PoolNotListed();
    error InsufficientReserve();
    error WithdrawFailed();

    event SwapDetected(
        uint256 indexed txHash, address tokenSold, address tokenBought, uint256 amountSold, uint256 amountBought
    );
    event Skipped(uint256 indexed txHash, SkipReason indexed reason, address token);
    event VaultSet(address vault);
    event TokenAdded(address indexed token);
    event TokenRemoved(address indexed token);
    event PoolAdded(bytes32 indexed poolId);
    event PoolRemoved(bytes32 indexed poolId);
    event PausedChanged(bool paused);
    event RetiredPermanently();
    event ReserveWithdrawn(address indexed to, uint256 amount);

    address public immutable OWNER;
    address public immutable LEADER;
    address public immutable POOL_MANAGER;
    uint256 public immutable ORIGIN_CHAIN_ID;
    uint256 public immutable DEST_CHAIN_ID;
    uint64 public immutable CALLBACK_GAS_LIMIT;

    /// @notice The vault callbacks are sent to. Set once by the owner after the vault is deployed.
    /// @dev One vault per watcher for now. Serving many followers from one watcher is deferred; when added it will use direct
    ///      callbacks from this watcher to a registry of vaults, each deployed in full. It will never use minimal-proxy
    ///      clones, because the vault's callback sender is a Solidity immutable that every clone would share.
    address public vault;

    /// @notice While true no callback is requested; a swap confirmed in that time is reported as `Skipped(Paused)` and is
    ///         not replayed after unpausing. Set by `pause`, and permanently by `retire`.
    bool public paused;
    /// @notice True once `retire` has run: every subscription is removed and the watcher cannot be reconfigured or resumed.
    bool public retired;

    mapping(address token => bool) public watched;
    mapping(bytes32 poolId => PoolInfo) public pools;
    mapping(uint256 txHash => TxState) public txs;
    mapping(uint256 txHash => mapping(bytes32 pairKey => Flow)) public flows;
    mapping(bytes32 logKey => bool) public seenLog;

    // The parameters of every active subscription, kept so each one can be removed exactly as it was made.
    address[] private _tokens; // followed tokens: two subscriptions each (leader OUT and leader IN)
    bytes32[] private _poolIds; // listed pools: one Swap subscription each

    modifier onlyOwner() {
        if (msg.sender != OWNER) revert NotOwner();
        _;
    }

    /// @param originChainId_ Chain the leader trades on.
    /// @param destChainId_ Chain the vault lives on.
    /// @param leader_ The leader wallet.
    /// @param poolManager_ The Uniswap v4 PoolManager on the origin chain.
    /// @param tokens_ Tokens the leader's swaps are followed for.
    /// @param pools_ Pools whose Swap logs corroborate (and, for native or unwatched-token pools, explain skipped) swaps.
    /// @param callbackGasLimit_ Gas requested for each vault callback; between `MIN_CALLBACK_GAS` and `MAX_CALLBACK_GAS`.
    /// @dev The constructor subscribes on the Reactive system contract. On the Omni network that contract is always
    ///      present, so there is no separate "ReactVM" constructor path to skip; a deployment where it is absent reverts
    ///      rather than producing an inert watcher.
    constructor(
        uint256 originChainId_,
        uint256 destChainId_,
        address leader_,
        address poolManager_,
        address[] memory tokens_,
        PoolKey[] memory pools_,
        uint64 callbackGasLimit_
    ) payable {
        if (leader_ == address(0) || poolManager_ == address(0)) revert ZeroAddress();
        if (tokens_.length == 0) revert EmptyTokenList();
        if (callbackGasLimit_ < MIN_CALLBACK_GAS) revert GasLimitTooLow();
        if (callbackGasLimit_ > MAX_CALLBACK_GAS) revert GasLimitTooHigh();

        OWNER = msg.sender;
        LEADER = leader_;
        POOL_MANAGER = poolManager_;
        ORIGIN_CHAIN_ID = originChainId_;
        DEST_CHAIN_ID = destChainId_;
        CALLBACK_GAS_LIMIT = callbackGasLimit_;

        for (uint256 i = 0; i < tokens_.length; i++) {
            _addToken(tokens_[i]);
        }
        for (uint256 i = 0; i < pools_.length; i++) {
            _addPool(pools_[i]);
        }
    }

    /// @notice Set the vault that callbacks are sent to. Once only.
    function setVault(address vault_) external onlyOwner {
        if (vault != address(0)) revert VaultAlreadySet();
        if (vault_ == address(0)) revert ZeroAddress();
        // One-time and irreversible, so refuse what can never work: an address with no contract. The vault is deployed before
        // this call (it needs the watcher's address in its constructor), so a real vault always has code here. This cannot
        // prove the address is the right vault; the owner must still check it.
        if (vault_.code.length == 0) revert VaultHasNoCode();
        vault = vault_;
        emit VaultSet(vault_);
    }

    // ------------------------------------------------------------------ lifecycle (owner only)

    /// @notice Follow another token: subscribe to the leader's transfers of it, in and out.
    function addToken(address token) external onlyOwner {
        if (retired) revert Retired();
        _addToken(token);
    }

    /// @notice Stop following a token. Pools that include it are then reported as involving an unwatched token.
    function removeToken(address token) external onlyOwner {
        if (retired) revert Retired();
        if (!watched[token]) revert NotWatched();
        _removeFromList(_tokens, token);
        _unsubscribeToken(token);
        watched[token] = false;
        emit TokenRemoved(token);
    }

    /// @notice List another pool: subscribe to its Swap logs so swaps through it can be corroborated or explained.
    function addPool(PoolKey calldata key) external onlyOwner {
        if (retired) revert Retired();
        _addPool(key);
    }

    /// @notice Stop listing a pool.
    function removePool(PoolKey calldata key) external onlyOwner {
        if (retired) revert Retired();
        bytes32 id = keccak256(abi.encode(key));
        if (!pools[id].configured) revert PoolNotListed();
        _removeFromList(_poolIds, id);
        _unsubscribePool(id);
        delete pools[id];
        emit PoolRemoved(id);
    }

    /// @notice Stop requesting callbacks. Subscriptions stay, so state keeps accumulating; swaps confirmed while paused are
    ///         reported as `Skipped(Paused)` and never replayed.
    function pause() external onlyOwner {
        paused = true;
        emit PausedChanged(true);
    }

    /// @notice Resume requesting callbacks. Not possible after `retire`.
    function unpause() external onlyOwner {
        if (retired) revert Retired();
        paused = false;
        emit PausedChanged(false);
    }

    /// @notice Permanently shut the watcher down: remove every stored subscription and stop requesting callbacks.
    ///         Irreversible. Take the reserve back with `withdrawReserve`.
    function retire() external onlyOwner {
        if (retired) revert Retired();
        retired = true;
        paused = true;
        for (uint256 i = 0; i < _tokens.length; i++) {
            _unsubscribeToken(_tokens[i]);
            watched[_tokens[i]] = false;
        }
        for (uint256 i = 0; i < _poolIds.length; i++) {
            _unsubscribePool(_poolIds[i]);
            delete pools[_poolIds[i]];
        }
        delete _tokens;
        delete _poolIds;
        emit RetiredPermanently();
    }

    /// @notice Return `amount` of the watcher's reserve (lREACT) to the owner. If the watcher is still running, a low
    ///         reserve means it can no longer pay for reactions.
    function withdrawReserve(uint256 amount) external onlyOwner {
        if (amount > address(this).balance) revert InsufficientReserve();
        (bool ok,) = payable(OWNER).call{value: amount}("");
        if (!ok) revert WithdrawFailed();
        emit ReserveWithdrawn(OWNER, amount);
    }

    /// @notice Tokens currently followed.
    function watchedTokens() external view returns (address[] memory) {
        return _tokens;
    }

    /// @notice Pool ids currently listed.
    function listedPools() external view returns (bytes32[] memory) {
        return _poolIds;
    }

    // ------------------------------------------------------------------ subscriptions

    function _addToken(address token) private {
        if (token == address(0)) revert ZeroAddress();
        if (watched[token]) revert AlreadyWatched();
        watched[token] = true;
        _tokens.push(token);
        uint256 me = uint256(uint160(LEADER));
        // Transfer(from indexed, to indexed, value): topic1 = from (leader sells), topic2 = to (leader receives).
        SYSTEM.subscribe(ORIGIN_CHAIN_ID, token, TRANSFER_T, me, REACTIVE_IGNORE, REACTIVE_IGNORE);
        SYSTEM.subscribe(ORIGIN_CHAIN_ID, token, TRANSFER_T, REACTIVE_IGNORE, me, REACTIVE_IGNORE);
        emit TokenAdded(token);
    }

    function _unsubscribeToken(address token) private {
        uint256 me = uint256(uint160(LEADER));
        SYSTEM.unsubscribe(ORIGIN_CHAIN_ID, token, TRANSFER_T, me, REACTIVE_IGNORE, REACTIVE_IGNORE);
        SYSTEM.unsubscribe(ORIGIN_CHAIN_ID, token, TRANSFER_T, REACTIVE_IGNORE, me, REACTIVE_IGNORE);
    }

    function _addPool(PoolKey memory key) private {
        if (address(key.hooks) != address(0)) revert HookedPool();
        bytes32 id = keccak256(abi.encode(key));
        if (pools[id].configured) revert PoolAlreadyListed();
        pools[id] = PoolInfo(Currency.unwrap(key.currency0), Currency.unwrap(key.currency1), true);
        _poolIds.push(id);
        // Swap(id indexed, sender indexed, ...): topic1 = pool id.
        SYSTEM.subscribe(ORIGIN_CHAIN_ID, POOL_MANAGER, SWAP_T, uint256(id), REACTIVE_IGNORE, REACTIVE_IGNORE);
        emit PoolAdded(id);
    }

    function _unsubscribePool(bytes32 id) private {
        SYSTEM.unsubscribe(ORIGIN_CHAIN_ID, POOL_MANAGER, SWAP_T, uint256(id), REACTIVE_IGNORE, REACTIVE_IGNORE);
    }

    function _removeFromList(address[] storage list, address item) private {
        for (uint256 i = 0; i < list.length; i++) {
            if (list[i] == item) {
                list[i] = list[list.length - 1];
                list.pop();
                return;
            }
        }
    }

    function _removeFromList(bytes32[] storage list, bytes32 item) private {
        for (uint256 i = 0; i < list.length; i++) {
            if (list[i] == item) {
                list[i] = list[list.length - 1];
                list.pop();
                return;
            }
        }
    }

    /// @notice Entry point for subscribed logs, called by the Reactive system contract.
    function react(LogRecord calldata log_) external onlySystem {
        if (log_.chainId != ORIGIN_CHAIN_ID) return;
        if (log_.topic0 == TRANSFER_T) _onTransfer(log_);
        else if (log_.topic0 == SWAP_T) _onSwap(log_);
    }

    // ------------------------------------------------------------------ leader transfers

    function _onTransfer(LogRecord calldata log_) private {
        address token = log_.contractAddress;
        if (!watched[token] || log_.data.length != 32) return; // not followed, or an ERC721 transfer
        if (_alreadySeen(log_)) return;

        bool isOut = address(uint160(log_.topic1)) == LEADER;
        bool isIn = address(uint160(log_.topic2)) == LEADER;
        if (isOut == isIn) return; // neither, or a transfer from the leader to itself

        uint256 amount = abi.decode(log_.data, (uint256));
        if (amount == 0 || amount > type(uint128).max) return;

        TxState storage s = txs[log_.txHash];
        if (s.done) return;
        if (isOut) {
            if (!s.hasOut) {
                s.hasOut = true;
                s.tokenOut = token;
                s.amountOut = uint128(amount);
            } else if (s.tokenOut == token) {
                s.amountOut += uint128(amount);
            } else {
                s.ambiguous = true;
            }
        } else {
            if (!s.hasIn) {
                s.hasIn = true;
                s.tokenIn = token;
                s.amountIn = uint128(amount);
            } else if (s.tokenIn == token) {
                s.amountIn += uint128(amount);
            } else {
                s.ambiguous = true;
            }
        }
        _maybeEmitSkip(log_.txHash, s);
        _tryConfirm(log_.txHash, s);
    }

    // ------------------------------------------------------------------ pool swaps

    function _onSwap(LogRecord calldata log_) private {
        if (log_.contractAddress != POOL_MANAGER) return;
        bytes32 id = bytes32(log_.topic1);
        PoolInfo memory p = pools[id];
        if (!p.configured) return;
        if (address(uint160(log_.topic2)) == vault) return; // reflexivity guard
        if (_alreadySeen(log_)) return;

        TxState storage s = txs[log_.txHash];
        if (s.done) return;

        // A pool that cannot be mirrored is only remembered, so the matching leader leg can be explained.
        if (p.currency0 == address(0) || !watched[p.currency0] || !watched[p.currency1]) {
            if (s.flaggedPool == 0) s.flaggedPool = id;
            _maybeEmitSkip(log_.txHash, s);
            return;
        }

        // Amounts are from the swapper's side: negative = the swapper paid, positive = the swapper received.
        (int128 a0, int128 a1,,,,) = abi.decode(log_.data, (int128, int128, uint160, uint128, int24, uint24));
        address paidToken;
        address gotToken;
        uint128 paid;
        uint128 got;
        if (a0 < 0 && a1 > 0) {
            (paidToken, gotToken, paid, got) = (p.currency0, p.currency1, uint128(-a0), uint128(a1));
        } else if (a0 > 0 && a1 < 0) {
            (paidToken, gotToken, paid, got) = (p.currency1, p.currency0, uint128(-a1), uint128(a0));
        } else {
            return;
        }
        Flow storage f = flows[log_.txHash][keccak256(abi.encode(paidToken, gotToken))];
        f.paid += paid;
        f.got += got;
        _tryConfirm(log_.txHash, s);
    }

    // ------------------------------------------------------------------ decisions

    /// @dev Confirm once both legs and a matching pool flow have been seen, in any order.
    function _tryConfirm(uint256 txHash, TxState storage s) private {
        if (s.done || !s.hasOut || !s.hasIn || s.ambiguous || s.tokenOut == s.tokenIn) return;
        Flow storage f = flows[txHash][keccak256(abi.encode(s.tokenOut, s.tokenIn))];
        if (f.paid != s.amountOut || f.got != s.amountIn) return;
        if (paused) {
            // Dropped on purpose and marked done: a stale swap must never be mirrored after an unpause.
            s.done = true;
            emit Skipped(txHash, SkipReason.Paused, address(0));
            return;
        }
        if (vault == address(0)) return;

        s.done = true;
        emit SwapDetected(txHash, s.tokenOut, s.tokenIn, s.amountOut, s.amountIn);
        SYSTEM.requestCallbackV_1_0(
            ISystemContract.CallbackConfiguration_V_1_0({
                chainId: DEST_CHAIN_ID,
                recipient: vault,
                gasLimit: CALLBACK_GAS_LIMIT,
                payload: abi.encodeCall(
                    IMoochVault.mirror,
                    (
                        address(0),
                        bytes32(txHash),
                        LEADER,
                        s.tokenOut,
                        s.tokenIn,
                        uint256(s.amountOut),
                        uint256(s.amountIn),
                        PROVENANCE_DIRECT
                    )
                )
            })
        );
    }

    /// @dev Report a swap that cannot be mirrored, once, when exactly one leader leg and the pool that explains it are known.
    ///      A transaction with both legs is a candidate swap, not a skip. A transaction that contains both a mirrorable swap
    ///      and a swap through a flagged pool involving the same token can still produce a spurious skip event if the legs
    ///      arrive one at a time; it does not affect the trade, which is confirmed independently.
    function _maybeEmitSkip(uint256 txHash, TxState storage s) private {
        if (s.flaggedPool == 0 || s.skipEmitted || s.hasOut == s.hasIn) return; // only when exactly one leader leg exists
        PoolInfo memory p = pools[s.flaggedPool];
        address leg = s.hasOut ? s.tokenOut : s.tokenIn;
        if (leg != p.currency0 && leg != p.currency1) return; // the leader's leg is not in this pool
        s.skipEmitted = true;
        if (p.currency0 == address(0)) {
            emit Skipped(txHash, SkipReason.NativeLeg, address(0));
        } else {
            emit Skipped(txHash, SkipReason.UnwatchedToken, watched[p.currency0] ? p.currency1 : p.currency0);
        }
    }

    function _alreadySeen(LogRecord calldata log_) private returns (bool) {
        bytes32 k = keccak256(abi.encode(log_.chainId, log_.txHash, log_.logIndex));
        if (seenLog[k]) return true;
        seenLog[k] = true;
        return false;
    }
}
