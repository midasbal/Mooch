// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.29;

import {AbstractReactive} from "reactive-lib-omni/base/AbstractReactive.sol";
import {ISystemContract} from "reactive-lib-omni/interfaces/ISystemContract.sol";

import {IMoochVault, PROVENANCE_LEGS} from "./interfaces/IMoochVault.sol";

/// @title MoochWatcher
/// @notice Reactive contract (Lasna) that watches one leader wallet on an origin chain, recognises its ERC20 swaps and asks
///         a MoochVault on the destination chain to mirror them.
///
/// @dev Detection claim. The watcher reports a leader's NET EXCHANGE of one followed token for another against the Uniswap
///      v4 PoolManager within a single transaction: the leader's wallet sent exactly one token directly to the PoolManager
///      and received exactly one different token directly from it, in one log each, and no other leg of a FOLLOWED token
///      moved between the leader and the PoolManager in that transaction before the pair completed (legs of tokens that are
///      not followed are not delivered, so they can neither complete nor spoil a pair). The amounts are what the leader actually
///      paid and received, fees included. Multi-hop routes through v4 pools are included because the PoolManager nets the
///      intermediate tokens to zero. It is not independently verified that the exchange was a swap: the pool's own Swap log
///      is deliberately NOT used (subscribing to a pool bills this watcher for every swap by anyone on it). A leader's own
///      liquidity operations that net to exactly two legs are therefore indistinguishable at this level; the vault carries a
///      backstop for that (a band on the implied fill ratio against its own pool, see `MoochVault`). The
///      REVIEW-legs-only note in the project notes sets out what this does and does not guarantee.
///
///      Subscriptions. For every followed token two subscriptions are made on the origin chain, and nothing else:
///      Transfer(from indexed, to indexed, value) with the PoolManager pinned as the counterparty on both legs. OUT: the
///      leader to the PoolManager (the settle). IN: the PoolManager to the leader (the take). A transfer between the leader
///      and anyone else, such as dust sent to the leader, matches nothing, is never delivered and is never billed. Because
///      every log that can reach `react` is one of the leader's own legs, no third party can bill this watcher, evict an
///      accumulation entry or aim a log at a table slot.
///
///      Pairing. Each log reaches `react` as a separate call, in no guaranteed order (the PoolManager settles before it takes
///      on some routers and after it on others, about half each), so state is kept per transaction hash. The first pair of
///      one OUT log and one IN log of different tokens confirms. Anything else is ambiguous and mirrors nothing: a second
///      token on either side, the same token on both sides (for example a partial fill that refunds the input), or a second
///      log on either side before the pair has completed. There is no end-of-transaction signal, so a leg that arrives after
///      the pair has completed is ignored: only the first pair is mirrored and its size can be understated. A swap whose legs
///      do not both run directly against the PoolManager (a custody forwarder, a permissioned-token adapter), a swap with a
///      native-currency leg (it has no ERC20 Transfer) and a swap on another venue leave one leg or none and are skipped
///      without an event. An ambiguous topology that was seen is reported once as `Skipped(Ambiguous)`.
///
///      Accumulation state. Everything held per transaction lives in one bounded, direct-mapped table of `TABLE_SIZE` entries
///      (1024), indexed by transaction hash modulo the table size. An entry is valid for a transaction only if it names that
///      transaction's hash; a log whose transaction maps to a slot owned by another transaction overwrites it in place.
///      Nothing is deleted or zeroed, so a reused slot costs a dirty-slot write rather than a fresh one, and nothing grows
///      without bound. Only the leader's own legs ever reach the table, so it is far larger than needed. Losing an entry
///      (overwrite, reset) can only remove parts of a transaction's evidence, so it can make a swap fail to confirm but never
///      confirm wrongly. A completed entry stays (marked done) until overwritten, so late duplicates are ignored cheaply; a
///      full replay after that is rejected by the vault's own per-transaction dedup. Each entry records the log indices
///      already counted, so an exact re-delivery is ignored, and the low bits of the block hash of its first log: a log for
///      the same transaction from a different block is a reorg re-inclusion and restarts the entry (see `_load`). While
///      paused the highest origin block seen is recorded, and after `unpause` logs at or below it are ignored.
///
///      Lifecycle. The parameters of every subscription are stored, so the owner can add or remove followed tokens, pause
///      and resume callbacks, retire the watcher (remove every subscription, irreversibly) and take the lREACT reserve
///      back. The owner cannot touch any vault's funds, but it does steer what the vault is told: pausing, retiring or
///      draining the watcher cuts the vault's exit signals as well as its buys (sales missed meanwhile leave the vault's
///      record of the leader too high, and missed buys leave it too low), and changing the followed tokens changes which
///      legs can pair. This ownership is separate from the vault's: a follower should hold both, and move them together.
///      A TRANSFER of ownership takes two steps (`transferOwnership`, then `acceptOwnership` from the new account, which
///      needs lREACT for gas on this network), so a transfer cannot be lost to a mistyped address. The constructor's
///      `owner_` is taken as given, in one step: a wrong value there locks `setVault` and the reserve.
///
///      Funding. "Reserve" here means this contract's own lREACT BALANCE. FUND IT BY DIRECT TRANSFER (the constructor's
///      value, or a plain send). The system contract charges for each reaction after it returns and, when it holds no
///      prepaid credit for this contract, collects through `pay` from that balance. Do not fund it with the system
///      contract's `depositTo`: that credit is not in the balance, so the signal below cannot see it.
///
///      Reserve signal. Two absolute thresholds in wei, low and critical, off until the owner sets them. The balance is
///      compared with them at the start of every reaction (and on a reserve withdrawal, `coverDebt` and a threshold
///      change). `ReserveLow` is emitted once each time the balance is first seen in a worse tier than the one last
///      signalled; seeing it in a better tier re-arms the tiers above it. A charge is therefore seen at the NEXT
///      reaction. A watcher whose balance cannot cover a charge goes into debt, and the network documents that a contract
///      in debt receives no further reactions, so nothing can be signalled from then on: set both thresholds at many
///      reactions' worth. For the same documented reason the system's `debt` is not read inside `react` (it could only
///      read zero there), and its prepaid `reserves` are not read because direct funding creates none.
///
///      Debt. `coverDebt` lets anyone pay the whole debt to the system contract from this balance, sending the lREACT with
///      the call if needed. It is the library's route (`AbstractPayer._coverDebt`): the debtor itself pays the system
///      contract, whose interface describes that payment as paying debts and resuming subscriptions.
contract MoochWatcher is AbstractReactive {
    /// @notice Version marker for scripts and readers. 2: legs-only detection with two-step ownership, the two-tier
    ///         reserve signal and `coverDebt`.
    uint16 public constant VERSION = 2;
    uint256 public constant TRANSFER_T = uint256(keccak256("Transfer(address,address,uint256)"));
    /// @notice Minimum callback gas limit. The callback proxy withholds gas before it calls the vault: on Base Sepolia it
    ///         sets aside `_extraGas` (80,000) for its own accounting and `_maxChargeGas` (50,000) for settling payment, 130k
    ///         in all (read from the proxy on 2026-11-18; the values are per-proxy and owner-changeable, so re-read them
    ///         before deployment). The minimum request, 650,000, therefore forwards 520,000 to the vault; the deploy script
    ///         requests 800,000 by default, which forwards 670,000. How much an exit needs depends on the vault's POOL, because
    ///         a swap pays for every initialized tick it crosses; the vault accepts only pools and settings under which one
    ///         exit attempt crosses at most one (its "Containment" notes). Measured on a Base Sepolia fork with the deployed
    ///         test tokens, in a deep pool at tick spacing 1,000, with the vault's four bases all holding the token: the
    ///         heaviest contained exit found needs 403,000 to run, and two attempts, with a holding too large for one sale,
    ///         need 472,000. Neither is an upper bound: with mock tokens, one base and a v4 protocol fee, two attempts needed
    ///         519,500, and a costlier token needs more. Reactive bills on gas used plus a fixed surcharge, not gas requested,
    ///         so a higher request costs nothing at steady state.
    uint64 public constant MIN_CALLBACK_GAS = 650_000;
    /// @notice Maximum callback gas limit, kept at the 900k react cap.
    uint64 public constant MAX_CALLBACK_GAS = 900_000;

    enum SkipReason {
        Paused, // the swap was confirmed while the watcher was paused or retired, so no callback was requested
        Ambiguous // the leader's legs in this transaction are not an unambiguous single pair: nothing is mirrored
    }

    /// @notice How low the balance is against the owner's thresholds. Ordered: a higher value is worse.
    enum ReserveLevel {
        Ok,
        Low,
        Critical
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
        uint32[8] seen; // log indices already counted for this entry
    }

    uint8 private constant HAS_OUT = 1;
    uint8 private constant HAS_IN = 2;
    uint8 private constant AMBIGUOUS = 4; // not an unambiguous single pair: never confirms
    uint8 private constant DONE = 8; // confirmed (callback requested) or dropped while paused: ignore everything further
    uint8 private constant SKIP_EMITTED = 16; // the ambiguity has been reported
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
    /// @notice The vault address holds no contract code, so callbacks to it could never be received.
    error VaultHasNoCode();
    error InsufficientReserve();
    error WithdrawFailed();
    error NotPendingOwner();
    /// @notice The critical threshold must not be above the low threshold.
    error InvalidThresholds();

    event SwapDetected(
        uint256 indexed txHash, address tokenOut, address tokenIn, uint256 amountOut, uint256 amountIn
    );
    event Skipped(uint256 indexed txHash, SkipReason indexed reason);
    event VaultSet(address vault);
    event TokenAdded(address indexed token);
    event TokenRemoved(address indexed token);
    event PausedChanged(bool paused);
    event RetiredPermanently();
    event ReserveWithdrawn(address indexed to, uint256 amount);
    event OwnershipTransferStarted(address indexed previousOwner, address indexed newOwner);
    event OwnershipTransferred(address indexed previousOwner, address indexed newOwner);
    event OwnershipTransferCancelled(address indexed owner, address indexed cancelledPending);
    event ReserveThresholdsSet(uint96 low, uint96 critical);
    /// @notice The balance was first seen in this tier. `threshold` is that tier's threshold.
    event ReserveLow(ReserveLevel indexed level, uint256 balance, uint256 threshold);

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

    // The reserve signal, one slot of its own (the slot above is full).
    /// @notice Balance in wei below which the signal is `Low`; 0 turns the whole signal off.
    uint96 public reserveLowThreshold;
    /// @notice Balance in wei below which the signal is `Critical`; never above the low threshold.
    uint96 public reserveCriticalThreshold;
    /// @notice The tier last signalled (and re-armed downward): not necessarily the tier of the balance right now.
    ReserveLevel public reserveSignalled;

    /// @notice The account that controls this watcher. The upper-case name predates two-step ownership; scripts read it.
    address public OWNER;
    address public pendingOwner;

    mapping(address token => bool) public watched;
    /// @dev The accumulation table, bounded at `TABLE_SIZE` entries. Nothing is ever deleted or zeroed.
    Entry[TABLE_SIZE] private _table;

    // The parameters of every active subscription, kept so each one can be removed exactly as it was made.
    address[] private _tokens; // followed tokens: two subscriptions each (leader OUT and leader IN)

    modifier onlyOwner() {
        if (msg.sender != OWNER) revert NotOwner();
        _;
    }

    /// @param originChainId_ Chain the leader trades on.
    /// @param destChainId_ Chain the vault lives on.
    /// @param leader_ The leader wallet.
    /// @param poolManager_ The Uniswap v4 PoolManager on the origin chain.
    /// @param tokens_ Tokens the leader's swaps are followed for.
    /// @param callbackGasLimit_ Gas requested for each vault callback; between `MIN_CALLBACK_GAS` and `MAX_CALLBACK_GAS`.
    /// @param owner_ The controlling account, named explicitly so it need not be the deployer.
    /// @dev The constructor subscribes on the Reactive system contract. On the Omni network that contract is always
    ///      present, so there is no separate "ReactVM" constructor path to skip; a deployment where it is absent reverts
    ///      rather than producing an inert watcher.
    constructor(
        uint256 originChainId_,
        uint256 destChainId_,
        address leader_,
        address poolManager_,
        address[] memory tokens_,
        uint64 callbackGasLimit_,
        address owner_
    ) payable {
        if (leader_ == address(0) || poolManager_ == address(0) || owner_ == address(0)) {
            revert ZeroAddress();
        }
        if (tokens_.length == 0) revert EmptyTokenList();
        if (callbackGasLimit_ < MIN_CALLBACK_GAS) revert GasLimitTooLow();
        if (callbackGasLimit_ > MAX_CALLBACK_GAS) revert GasLimitTooHigh();

        OWNER = owner_;
        emit OwnershipTransferred(address(0), owner_);
        LEADER = leader_;
        POOL_MANAGER = poolManager_;
        ORIGIN_CHAIN_ID = originChainId_;
        DEST_CHAIN_ID = destChainId_;
        CALLBACK_GAS_LIMIT = callbackGasLimit_;

        for (uint256 i = 0; i < tokens_.length; i++) {
            _addToken(tokens_[i]);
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

    /// @notice Stop following a token. Legs of that token are no longer delivered, so an exchange involving it forms no pair.
    function removeToken(address token) external onlyOwner {
        if (retired) revert Retired();
        if (!watched[token]) revert NotWatched();
        _removeFromList(_tokens, token);
        _unsubscribeToken(token);
        watched[token] = false;
        emit TokenRemoved(token);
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
        delete _tokens;
        emit RetiredPermanently();
    }

    /// @notice Return `amount` of the watcher's reserve (lREACT) to the owner. If the watcher is still running, a low
    ///         reserve means it can no longer pay for reactions.
    function withdrawReserve(uint256 amount) external onlyOwner {
        if (amount > address(this).balance) revert InsufficientReserve();
        _observeReserve(address(this).balance); // see a top-up before spending it, so the tiers re-arm
        address to = OWNER;
        (bool ok,) = payable(to).call{value: amount}("");
        if (!ok) revert WithdrawFailed();
        emit ReserveWithdrawn(to, amount);
        _observeReserve(address(this).balance);
    }

    // ------------------------------------------------------------------ ownership (two steps)

    /// @notice Nominate a new owner. Nothing changes until that account calls `acceptOwnership`. Replaces any earlier
    ///         nomination.
    function transferOwnership(address newOwner) external onlyOwner {
        if (newOwner == address(0)) revert ZeroAddress();
        pendingOwner = newOwner;
        emit OwnershipTransferStarted(OWNER, newOwner);
    }

    /// @notice Cancel a pending ownership transfer: the nominated account can no longer accept.
    function cancelOwnershipTransfer() external onlyOwner {
        address pending = pendingOwner;
        if (pending == address(0)) revert NotPendingOwner();
        pendingOwner = address(0);
        emit OwnershipTransferCancelled(OWNER, pending);
    }

    function acceptOwnership() external {
        if (msg.sender != pendingOwner) revert NotPendingOwner();
        emit OwnershipTransferred(OWNER, msg.sender);
        OWNER = msg.sender;
        pendingOwner = address(0);
    }

    // ------------------------------------------------------------------ reserve and debt

    /// @notice Set the reserve thresholds in wei. `low` 0 turns the signal off; `critical` must not exceed `low` (0 leaves
    ///         only the low tier, and equal values leave only the critical one). Re-arms and checks the balance at once.
    function setReserveThresholds(uint96 low, uint96 critical) external onlyOwner {
        if (critical > low) revert InvalidThresholds();
        reserveLowThreshold = low;
        reserveCriticalThreshold = critical;
        reserveSignalled = ReserveLevel.Ok;
        emit ReserveThresholdsSet(low, critical);
        _observeReserve(address(this).balance);
    }

    /// @notice Pay this watcher's whole outstanding debt to the system contract from its balance. Anyone may call it, and
    ///         may send lREACT with the call to fund the payment; anything beyond the debt stays here, for the owner.
    ///         Reverts if the balance is below the debt.
    function coverDebt() external payable {
        // see an earlier top-up before spending it; the value sent with this call only passes through to the system
        // contract, so it is left out of this first look
        _observeReserve(address(this).balance - msg.value);
        _coverDebt();
        _observeReserve(address(this).balance);
    }

    /// @dev Compare the balance with the thresholds and move the signalled tier: an event when it gets worse, silently back
    ///      when it gets better. Never reverts, so it can never cost a reaction. With the signal off it costs one read.
    function _observeReserve(uint256 bal) private {
        uint256 low = reserveLowThreshold;
        if (low == 0) return;
        uint256 critical = reserveCriticalThreshold;
        ReserveLevel level = bal < critical ? ReserveLevel.Critical : bal < low ? ReserveLevel.Low : ReserveLevel.Ok;
        ReserveLevel last = reserveSignalled;
        if (level == last) return;
        reserveSignalled = level;
        if (level > last) emit ReserveLow(level, bal, level == ReserveLevel.Critical ? critical : low);
    }

    /// @notice Tokens currently followed.
    function watchedTokens() external view returns (address[] memory) {
        return _tokens;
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

    function _removeFromList(address[] storage list, address item) private {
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
        _observeReserve(address(this).balance); // first, so every billed reaction observes, whatever it goes on to do
        if (log_.chainId != ORIGIN_CHAIN_ID) return;
        // One slot holds the pause state and the block floor; the confirmation path reads it for `vault` anyway.
        uint256 bn = log_.blockNumber;
        if (bn <= pauseFloor) return; // a re-delivery of something from before the last pause
        if (paused) {
            uint40 b40 = bn > type(uint40).max ? type(uint40).max : uint40(bn);
            if (b40 > pausedHighBlock) pausedHighBlock = b40;
        }
        if (log_.topic0 == TRANSFER_T) _onTransfer(log_);
    }

    /// @dev Find the accumulation entry for this log's transaction, claiming or resetting it as needed, and record the log
    ///      index. Returns `ignore` when the log must not be counted: the transaction is already done, or this exact log
    ///      index was already counted for the entry.
    ///
    ///      Claim: the slot holds a different transaction (or nothing). The older entry is overwritten in place, whatever
    ///      state it was in. If it was a live half-built entry its transaction simply loses its partial state, which can only
    ///      make that transaction fail to confirm, never confirm wrongly (confirmation needs both legs to be present).
    ///
    ///      Reset: the slot is this transaction's but the log's block hash differs from the one recorded. The same
    ///      transaction hash in a different block is a re-inclusion after a reorg, so the partial state belongs to a
    ///      superseded block and accumulation restarts from this log. This assumes the network delivers the superseding
    ///      inclusion's logs after the superseded ones. If logs of an orphaned block arrived after the canonical ones the
    ///      entry would restart on the orphaned logs; they could complete only if both legs arrived, so the cost is a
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
        // One log per side. A second distinct log on a side (even of the same token, even one that would sum to a clean
        // total) makes the transaction ambiguous: the pairing is only trusted when each side is a single transfer.
        if (isOut) {
            if (f & HAS_OUT == 0) {
                f |= HAS_OUT;
                e.tokenOut = token;
                e.amountOut = uint128(amount);
            } else {
                f |= AMBIGUOUS;
            }
        } else {
            if (f & HAS_IN == 0) {
                f |= HAS_IN;
                e.tokenIn = token;
                e.amountIn = uint128(amount);
            } else {
                f |= AMBIGUOUS;
            }
        }
        // The same token on both sides (a refund of the input, a round trip) is not an exchange of one token for another.
        if (f & (HAS_OUT | HAS_IN) == (HAS_OUT | HAS_IN) && e.tokenOut == e.tokenIn) f |= AMBIGUOUS;
        e.flags = f;
        if (f & AMBIGUOUS != 0) {
            _reportAmbiguous(e);
            return;
        }
        _tryConfirm(e);
    }

    // ------------------------------------------------------------------ decisions

    /// @dev Confirm at the first moment both legs are present and unambiguous. There is no end-of-transaction signal, so a
    ///      leg that arrives later is ignored (the entry is then done).
    function _tryConfirm(Entry storage e) private {
        uint8 f = e.flags;
        if (f & (DONE | AMBIGUOUS) != 0 || f & (HAS_OUT | HAS_IN) != (HAS_OUT | HAS_IN)) return;
        address tokenOut = e.tokenOut;
        address tokenIn = e.tokenIn;
        // A token the owner stopped following while this entry was half built must not complete a pair.
        if (!watched[tokenOut] || !watched[tokenIn]) return;
        uint128 amountOut = e.amountOut;
        uint128 amountIn = e.amountIn;
        uint256 txHash = e.txHash;
        if (paused) {
            // Dropped on purpose and marked done: a stale swap must never be mirrored after an unpause.
            e.flags = f | DONE;
            emit Skipped(txHash, SkipReason.Paused);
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
                        PROVENANCE_LEGS
                    )
                )
            })
        );
    }

    /// @dev Report an ambiguous topology of the leader's own legs, once per transaction. Costs a log, not a reaction, and
    ///      can only be triggered by the leader's own transfers against the PoolManager.
    function _reportAmbiguous(Entry storage e) private {
        uint8 f = e.flags;
        if (f & (SKIP_EMITTED | DONE) != 0) return;
        e.flags = f | SKIP_EMITTED;
        emit Skipped(e.txHash, SkipReason.Ambiguous);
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
            uint128 amountIn
        )
    {
        Entry storage e = _table[txHash % TABLE_SIZE];
        if (e.txHash != txHash) return (address(0), address(0), false, false, false, false, false, 0, 0);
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
            f & HAS_IN != 0 ? e.amountIn : 0
        );
    }
}
