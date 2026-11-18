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
///      Swap logs. Instead the leader's ERC20 Transfer logs against the PoolManager are subscribed (OUT: leader to
///      PoolManager, IN: PoolManager to leader) for an allowlist of tokens. On the common path, the Universal Router with
///      Permit2 into a v4 pool, the settle and the take move tokens directly between the wallet and the PoolManager, so
///      pinning the PoolManager as the counterparty loses nothing there and stops anyone else from billing the watcher by
///      sending the leader dust. A swap whose legs do not transfer directly against the PoolManager (a custody forwarder,
///      a permissioned-token adapter) is not seen. A swap is reconstructed as a Transfer OUT of one token and a Transfer IN of a different
///      token with the same origin transaction hash. Each log reaches `react` as a separate call, in no guaranteed order,
///      so state is kept per transaction hash.
///
///      Corroboration. A pair of legs alone can be a coincidence (a multicall that sells one token and receives another
///      from an unrelated source). The pair is therefore confirmed only against the PoolManager's own Swap log in the same
///      transaction, for an allowlisted pool: the pool must show the swapper paying exactly the amount the leader sent out
///      and receiving exactly the amount the leader took in, in the same tokens and direction. Swap logs from the pools
///      listed at construction are subscribed too. Cost: a reaction for every swap on those pools, whoever made it.
///
///      Accumulation state. Everything held per transaction lives in one bounded, direct-mapped table of `TABLE_SIZE` entries
///      (1024), indexed by transaction hash modulo the table size. An entry is valid for a transaction only if it names that
///      transaction's hash; a log whose transaction maps to a slot owned by another transaction overwrites it in place.
///      Nothing is deleted or zeroed, so a reused slot costs a dirty-slot write rather than a fresh one, and nothing grows
///      without bound. 1024 is large against the number of transactions that can be mid-accumulation at once (logs of one
///      transaction are delivered together, so normally one), unused entries cost nothing until written, and the size has
///      no effect on an attacker, who can aim at a slot by choosing a transaction hash. Losing an entry (overwrite, reset)
///      can only remove parts of a transaction's evidence, so it can make a swap fail to confirm but never confirm wrongly.
///      A completed entry stays (marked done) until overwritten, so late duplicates are ignored cheaply; a full replay after
///      that is rejected by the vault's own per-transaction dedup. Each entry records the log indices already counted, so
///      an exact re-delivery is ignored, and the low bits of the block hash of its first log: a log for the same
///      transaction from a different block is a reorg re-inclusion and restarts the entry (see `_load`). While paused the
///      highest origin block seen is recorded, and after `unpause` logs at or below it are ignored.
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

    /// @dev One slot of the accumulation table. A transaction owns the slot at `txHash % TABLE_SIZE` for as long as no other
    ///      transaction that maps there writes over it. Fields after `flags` are meaningful only when their flag is set, so
    ///      claiming or resetting an entry rewrites just `txHash`, `blockHash96`, `flags` and `nSeen` (two slots).
    struct Entry {
        uint256 txHash; // the owner of this slot; an entry is valid for a transaction only when this equals its hash
        uint96 blockHash96; // low 96 bits of the block hash of the entry's first counted log: a re-inclusion detector
        address tokenOut; // the leader's OUT token (sold); valid with HAS_OUT
        address tokenIn; // the leader's IN token (bought); valid with HAS_IN
        uint8 flags;
        uint8 nSeen; // how many entries of `seen` are in use
        uint128 amountOut;
        uint128 amountIn;
        uint128 paid; // the pool flow, valid with HAS_FLOW: what the pool took from the swapper...
        uint128 got; // ...and what it paid out
        bytes32 pairKey; // keccak(abi.encode(paid token, got token)) of the flow's ordered token pair
        uint32[8] seen; // log indices already counted for this entry
        bytes32 flaggedPool; // a configured pool in this tx that cannot be mirrored; valid with HAS_FLAGGED
    }

    uint8 private constant HAS_OUT = 1;
    uint8 private constant HAS_IN = 2;
    uint8 private constant AMBIGUOUS = 4; // more than one distinct token or flow pair, or a leg list too long to track
    uint8 private constant DONE = 8; // confirmed (callback requested) or dropped while paused: ignore everything further
    uint8 private constant SKIP_EMITTED = 16;
    uint8 private constant HAS_FLOW = 32;
    uint8 private constant HAS_FLAGGED = 64;
    uint8 private constant MAX_SEEN = 8;

    /// @notice Size of the accumulation table. See the contract notes.
    uint256 public constant TABLE_SIZE = 1024;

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
    /// @notice Logs from origin blocks at or below this are ignored. Raised on `unpause` to the highest origin block seen
    ///         while paused, so a swap dropped during a pause cannot be revived by a re-delivery. Shares a slot with `vault`,
    ///         `paused` and `retired`, which the reaction path reads anyway.
    uint40 public pauseFloor;
    /// @notice The highest origin block seen while paused. Written only while paused.
    uint40 public pausedHighBlock;

    mapping(address token => bool) public watched;
    mapping(bytes32 poolId => PoolInfo) public pools;
    /// @dev The accumulation table, bounded at `TABLE_SIZE` entries. Nothing is ever deleted or zeroed.
    Entry[TABLE_SIZE] private _table;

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
        // One-time and irreversible. The vault lives on the DESTINATION chain, so its code can only be checked when this
        // watcher runs on that same chain (a same-chain deployment); on the Reactive network the vault address has no code
        // by definition and the check would reject every real deployment. The deploy script verifies the binding instead.
        if (DEST_CHAIN_ID == block.chainid && vault_.code.length == 0) revert VaultHasNoCode();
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
        if (pausedHighBlock > pauseFloor) pauseFloor = pausedHighBlock;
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
        uint256 pm = uint256(uint160(POOL_MANAGER));
        // Transfer(from indexed, to indexed, value), with the PoolManager pinned as the counterparty on both legs. OUT: the
        // leader to the PoolManager (the settle). IN: the PoolManager to the leader (the take). A transfer between the leader
        // and anyone else, such as dust sent to the leader, matches nothing, is never delivered and is never billed.
        SYSTEM.subscribe(ORIGIN_CHAIN_ID, token, TRANSFER_T, me, pm, REACTIVE_IGNORE);
        SYSTEM.subscribe(ORIGIN_CHAIN_ID, token, TRANSFER_T, pm, me, REACTIVE_IGNORE);
        emit TokenAdded(token);
    }

    function _unsubscribeToken(address token) private {
        uint256 me = uint256(uint160(LEADER));
        uint256 pm = uint256(uint160(POOL_MANAGER));
        SYSTEM.unsubscribe(ORIGIN_CHAIN_ID, token, TRANSFER_T, me, pm, REACTIVE_IGNORE);
        SYSTEM.unsubscribe(ORIGIN_CHAIN_ID, token, TRANSFER_T, pm, me, REACTIVE_IGNORE);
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
        // One slot holds the pause state and the block floor; the swap path reads it for `vault` anyway.
        uint256 bn = log_.blockNumber;
        if (bn <= pauseFloor) return; // a re-delivery of something from before the last pause
        if (paused) {
            uint40 b40 = bn > type(uint40).max ? type(uint40).max : uint40(bn);
            if (b40 > pausedHighBlock) pausedHighBlock = b40;
        }
        if (log_.topic0 == TRANSFER_T) _onTransfer(log_);
        else if (log_.topic0 == SWAP_T) _onSwap(log_);
    }

    /// @dev Find the accumulation entry for this log's transaction, claiming or resetting it as needed, and record the log
    ///      index. Returns `ignore` when the log must not be counted: the transaction is already done, or this exact log
    ///      index was already counted for the entry.
    ///
    ///      Claim: the slot holds a different transaction (or nothing). The older entry is overwritten in place, whatever
    ///      state it was in. If it was a live half-built entry its transaction simply loses its partial state, which can only
    ///      make that transaction fail to confirm, never confirm wrongly (confirmation needs every part to be present).
    ///
    ///      Reset: the slot is this transaction's but the log's block hash differs from the one recorded. The same
    ///      transaction hash in a different block is a re-inclusion after a reorg, so the partial state belongs to a
    ///      superseded block and accumulation restarts from this log. This assumes the network delivers the superseding
    ///      inclusion's logs after the superseded ones. If logs of an orphaned block arrived after the canonical ones the
    ///      entry would restart on the orphaned logs; they could complete only if all of them arrive, so the cost is a
    ///      missed follow or the same phantom exposure as before, not a new way to mis-size. Interleaved logs of two
    ///      inclusions keep resetting each other and never confirm (fail safe). A DONE entry is never reset: a second
    ///      confirmation would only produce a callback the vault rejects as a duplicate, and for an entry dropped while
    ///      paused it must stay dropped.
    function _load(LogRecord calldata log_) private returns (Entry storage e, bool ignore) {
        uint256 h = log_.txHash;
        e = _table[h % TABLE_SIZE];
        uint96 bh = uint96(log_.blockHash);
        if (e.txHash != h) {
            e.txHash = h;
            e.blockHash96 = bh;
            e.flags = 0;
            e.nSeen = 0;
        } else {
            uint8 f = e.flags;
            if (f & DONE != 0) return (e, true);
            if (e.blockHash96 != bh) {
                e.blockHash96 = bh;
                e.flags = 0;
                e.nSeen = 0;
            }
        }
        uint256 li = log_.logIndex;
        uint8 n = e.nSeen;
        if (li > type(uint32).max) {
            e.flags |= AMBIGUOUS;
            return (e, false);
        }
        for (uint256 i = 0; i < n; i++) {
            if (e.seen[i] == li) return (e, true);
        }
        if (n < MAX_SEEN) {
            e.seen[n] = uint32(li);
            e.nSeen = n + 1;
        } else {
            e.flags |= AMBIGUOUS;
        }
        return (e, false);
    }

    // ------------------------------------------------------------------ leader transfers

    function _onTransfer(LogRecord calldata log_) private {
        address token = log_.contractAddress;
        if (!watched[token] || log_.data.length != 32) return; // not followed, or an ERC721 transfer

        // Defense in depth for the subscription pin: only the leader's settle to the PoolManager (OUT) and the PoolManager's
        // take to the leader (IN) count. A log with any other counterparty is ignored even if it reaches react().
        address from = address(uint160(log_.topic1));
        address to = address(uint160(log_.topic2));
        bool isOut = from == LEADER && to == POOL_MANAGER;
        bool isIn = from == POOL_MANAGER && to == LEADER;
        if (!isOut && !isIn) return;

        uint256 amount = abi.decode(log_.data, (uint256));
        if (amount == 0 || amount > type(uint128).max) return;

        (Entry storage e, bool ignore) = _load(log_);
        if (ignore) return;
        uint8 f = e.flags;
        if (isOut) {
            if (f & HAS_OUT == 0) {
                f |= HAS_OUT;
                e.tokenOut = token;
                e.amountOut = uint128(amount);
            } else if (e.tokenOut == token) {
                uint256 sum = uint256(e.amountOut) + amount;
                if (sum > type(uint128).max) f |= AMBIGUOUS;
                else e.amountOut = uint128(sum);
            } else {
                f |= AMBIGUOUS;
            }
        } else {
            if (f & HAS_IN == 0) {
                f |= HAS_IN;
                e.tokenIn = token;
                e.amountIn = uint128(amount);
            } else if (e.tokenIn == token) {
                uint256 sum = uint256(e.amountIn) + amount;
                if (sum > type(uint128).max) f |= AMBIGUOUS;
                else e.amountIn = uint128(sum);
            } else {
                f |= AMBIGUOUS;
            }
        }
        e.flags = f;
        _maybeEmitSkip(e);
        _tryConfirm(e);
    }

    // ------------------------------------------------------------------ pool swaps

    function _onSwap(LogRecord calldata log_) private {
        if (log_.contractAddress != POOL_MANAGER) return;
        bytes32 id = bytes32(log_.topic1);
        PoolInfo memory p = pools[id];
        if (!p.configured) return;
        if (address(uint160(log_.topic2)) == vault) return; // reflexivity guard

        // A pool that cannot be mirrored is only remembered, so the matching leader leg can be explained.
        if (p.currency0 == address(0) || !watched[p.currency0] || !watched[p.currency1]) {
            (Entry storage fe, bool ign) = _load(log_);
            if (ign) return;
            if (fe.flags & HAS_FLAGGED == 0) {
                fe.flags |= HAS_FLAGGED;
                fe.flaggedPool = id;
            }
            _maybeEmitSkip(fe);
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
        (Entry storage e, bool ignore) = _load(log_);
        if (ignore) return;
        uint8 f = e.flags;
        bytes32 pk = keccak256(abi.encode(paidToken, gotToken));
        if (f & HAS_FLOW == 0) {
            f |= HAS_FLOW;
            e.pairKey = pk;
            e.paid = paid;
            e.got = got;
        } else if (e.pairKey == pk) {
            uint256 sp = uint256(e.paid) + paid;
            uint256 sg = uint256(e.got) + got;
            if (sp > type(uint128).max || sg > type(uint128).max) {
                f |= AMBIGUOUS;
            } else {
                e.paid = uint128(sp);
                e.got = uint128(sg);
            }
        } else {
            f |= AMBIGUOUS; // swaps of two different ordered pairs in one transaction: do not guess which is the leader's
        }
        e.flags = f;
        _tryConfirm(e);
    }

    // ------------------------------------------------------------------ decisions

    /// @dev Confirm once both legs and a matching pool flow have been seen, in any order.
    function _tryConfirm(Entry storage e) private {
        uint8 f = e.flags;
        if (f & (DONE | AMBIGUOUS) != 0 || f & (HAS_OUT | HAS_IN | HAS_FLOW) != (HAS_OUT | HAS_IN | HAS_FLOW)) return;
        address tokenOut = e.tokenOut;
        address tokenIn = e.tokenIn;
        if (tokenOut == tokenIn) return;
        if (e.pairKey != keccak256(abi.encode(tokenOut, tokenIn))) return;
        uint128 amountOut = e.amountOut;
        uint128 amountIn = e.amountIn;
        if (e.paid != amountOut || e.got != amountIn) return;
        uint256 txHash = e.txHash;
        if (paused) {
            // Dropped on purpose and marked done: a stale swap must never be mirrored after an unpause.
            e.flags = f | DONE;
            emit Skipped(txHash, SkipReason.Paused, address(0));
            return;
        }
        address vault_ = vault;
        if (vault_ == address(0)) return;

        e.flags = f | DONE;
        emit SwapDetected(txHash, tokenOut, tokenIn, amountOut, amountIn);
        SYSTEM.requestCallbackV_1_0(
            ISystemContract.CallbackConfiguration_V_1_0({
                chainId: DEST_CHAIN_ID,
                recipient: vault_,
                gasLimit: CALLBACK_GAS_LIMIT,
                payload: abi.encodeCall(
                    IMoochVault.mirror,
                    (
                        address(0),
                        bytes32(txHash),
                        LEADER,
                        tokenOut,
                        tokenIn,
                        uint256(amountOut),
                        uint256(amountIn),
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
    function _maybeEmitSkip(Entry storage e) private {
        uint8 f = e.flags;
        if (f & HAS_FLAGGED == 0 || f & SKIP_EMITTED != 0) return;
        bool hasOut = f & HAS_OUT != 0;
        if (hasOut == (f & HAS_IN != 0)) return; // only when exactly one leader leg exists
        PoolInfo memory p = pools[e.flaggedPool];
        address leg = hasOut ? e.tokenOut : e.tokenIn;
        if (leg != p.currency0 && leg != p.currency1) return; // the leader's leg is not in this pool
        e.flags = f | SKIP_EMITTED;
        uint256 txHash = e.txHash;
        if (p.currency0 == address(0)) {
            emit Skipped(txHash, SkipReason.NativeLeg, address(0));
        } else {
            emit Skipped(txHash, SkipReason.UnwatchedToken, watched[p.currency0] ? p.currency1 : p.currency0);
        }
    }

    /// @notice What the accumulation table currently holds for a transaction (zeros if the slot is empty or belongs to a
    ///         different transaction). For observability; the layout is not an interface.
    function txState(uint256 txHash)
        external
        view
        returns (
            address tokenOut,
            address tokenIn,
            bool hasOut,
            bool hasIn,
            bool ambiguous,
            bool done,
            bool skipEmitted,
            uint128 amountOut,
            uint128 amountIn,
            bytes32 flaggedPool
        )
    {
        Entry storage e = _table[txHash % TABLE_SIZE];
        if (e.txHash != txHash) return (address(0), address(0), false, false, false, false, false, 0, 0, bytes32(0));
        uint8 f = e.flags;
        return (
            f & HAS_OUT != 0 ? e.tokenOut : address(0),
            f & HAS_IN != 0 ? e.tokenIn : address(0),
            f & HAS_OUT != 0,
            f & HAS_IN != 0,
            f & AMBIGUOUS != 0,
            f & DONE != 0,
            f & SKIP_EMITTED != 0,
            f & HAS_OUT != 0 ? e.amountOut : 0,
            f & HAS_IN != 0 ? e.amountIn : 0,
            f & HAS_FLAGGED != 0 ? e.flaggedPool : bytes32(0)
        );
    }
}
