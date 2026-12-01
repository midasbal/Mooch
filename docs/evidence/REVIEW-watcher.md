# Adversarial review: MoochWatcher

> **Curated copy.** This is an internal record. **Nothing here is an audit, and the code is not audited.** Where a record says "independent" or "reviewer", it means a separate internal review pass; no outside person or firm took part. The text below is the dated record as written. Removed from this copy: a local path, a local path with a session id.
>
> **Read with care:** It reviews the code as it stood on its date. Detection, exits and pool rules changed afterwards, and some findings were fixed later.

Scope: `src/MoochWatcher.sol` read in full, against `lib/reactive-lib-omni` (`AbstractReactive`, `AbstractPayer`, `ISubscriptionService`, `IReactive`), the prior Test C evidence in an earlier spike project (not published), and the public Reactive docs (dev.reactive.network: Reactive Contracts, Economy, System Contract, Getting Started). an earlier spike project (not published) itself holds only the library and our own reports, so I fetched the official pages for subscription, `react()` caller, fee and debt semantics. Review only: no source or committed test was changed (the watcher file is untouched), no git, no deploy, no live transaction.

Evidence method: 20 throwaway proof tests in a scratch Foundry project OUTSIDE the repo, `<scratch>/review/` (symlinks to `src` and `lib`, copies of the test utilities, proofs in `proof/Proof.t.sol`). They drive the real watcher with logs recorded from a real v4 PoolManager and deliver them as the system contract would. All 20 pass. Test numbers P01 to P12 below refer to them.

## Premise correction

The brief assumes a ring buffer. There is none. Per-transaction state is plain mappings (`txs`, `flows`, `seenLog`) keyed by transaction hash, never pruned. So "eviction griefing" does not apply; the corresponding risk is unbounded state growth, covered in finding 8.

## Vault backstops, for realistic severity

What they do bound: `perTradeCap`, the exposure ceiling, window cap, drawdown and breaker bound the money a wrong or phantom mirror can move. Exits are ungated, so no watcher fault can trap a position. `processed[leaderTx]` stops the same transaction hash executing twice.

What they do NOT bound: they do not validate the payload (the vault trusts token pair, amounts and that the swap happened); `processed` is per hash only, so it cannot tell a phantom (reorged-out) transaction from a real one; and the vault's `leaderPosition` denominator is driven entirely by what the watcher reports, so every watcher false negative or phantom permanently skews later proportional exits (a missed leader sell leaves the denominator too high, so the follower under-exits; a phantom buy inflates it the same way; the zero-position fallback exits everything only once the tracked position reaches zero).

## Findings, by severity

### 1. Corroboration binds amounts, not the swapper: unrelated legs plus a third party's swap in one transaction confirm. Verdict: hardening-worthwhile. Severity: Low to Medium (conditional). Crown jewel 1.

Vector. `_tryConfirm` mirrors when the leader's summed OUT of token A equals the summed `paid` of the pool's A to B Swap logs in that transaction, and the leader's summed IN of B equals the summed `got`. The v4 Swap log names the router as `sender`, so nothing ties the pool swap to the leader. If ONE transaction contains (a) a real Transfer of A out of the leader (not a swap, for example a payment), (b) a real third-party swap of exactly that amount of A for B on a listed pool, and (c) a real Transfer of exactly that swap's output into the leader, the watcher reports a leader swap.

Proof. P04 confirms a callback for exactly that three-part transaction (amounts and tokens decode correctly in the payload). P04b delivers the identical three actions as three separate transactions and nothing confirms. P03b shows an attacker's real swap of exactly the leader's amount in another transaction never pairs.

What this means. A non-leader cannot assemble this alone: the OUT leg needs the leader's authorization, so the transaction must already be one the leader signs or a spender holding the leader's allowance. Realistic enabling conditions are the leader interacting with an attacker-influenced batching contract (a batch settlement or filler that mixes users' trades, or an OTC or payment contract). In every case the payload's tokens and amounts are the leader's real transfers; the damage is that a non-swap (or a swap not on the pool) is mirrored as a swap. Bounded by the per-trade and exposure caps; the vault also skews its `leaderPosition`.

Recommended hardening (needs verification against the real router first). In v4 the settlement and take transfers go directly between the swapper and the PoolManager. Subscribing the OUT leg with `topic2 = POOL_MANAGER` and the IN leg with `topic1 = POOL_MANAGER` (and re-checking in `_onTransfer`) would require that the leader's legs are PoolManager settlements, which a payment or OTC transfer is not. It also shrinks the dust surface in finding 6. Trade-off: routers that custody funds in between (leader to router, router to PoolManager) would stop matching and become false negatives. I did not test real routers, so treat this as a design option to validate, not a drop-in.

### 2. Phantom mirror if the origin chain reorgs after confirmation. Verdict: hardening-worthwhile, UNVERIFIED. Severity: Low to Medium. Crown jewel 1.

Vector. `done` latches at first confirmation and the callback is requested at once. If the origin block holding the leader's transaction is reorged out and the transaction never returns, the vault has already mirrored a trade that did not happen. `processed[leaderTx]` cannot help (it only prevents a second execution of the same hash).

Evidence and unknowns. The Reactive docs state "No reorgs on Reactive Network" (its own consensus, CometBFT). They say nothing about how origin-chain reorgs or unsafe and preconfirmed blocks (Unichain has 200 ms flashblock preconfirmations) are treated; our own CONCEPTS-v2 and SPEC already list this as unverified. `LogRecord` carries `blockNumber` and `blockHash`, which the watcher ignores. Test C measured exactly-once, in-order delivery in normal operation (0 duplicates in 18 legs), not behavior under reorg.

Bounded by caps; the denominator skew in the backstop section applies (a phantom buy inflates `leaderPosition`). Hardening if this is judged real: record `blockHash` on first sight of a transaction and reset that transaction's state if a later log for the same hash carries a different block hash. That cannot undo an already requested callback; truly closing it needs a confirmation delay, which the watcher has no mechanism for.

### 3. Re-keyed duplicate deliveries can double the reported amounts, but only if interleaved. Verdict: hardening-worthwhile. Severity: Low.

Vector. `seenLog` is keyed by `(chainId, txHash, logIndex)`. A re-delivery with the same key is ignored, and a full replay after confirmation is blocked by the `done` latch (P06: identical redelivery and re-keyed full redelivery both produce no second callback). But if a reorg or replay delivered duplicates of the Swap log and the OUT leg (new `logIndex`) before the final leg, then the final leg twice, the sums double together and still match: P06b produces one callback with amounts exactly 2x (2e18 sold, doubled bought).

Needs a very specific delivery pattern that nothing observed produces (whole-block replays go through the `done` latch). Same `blockHash` reset as finding 2 would fix it. The vault caps the size of such a mirror at `perTradeCap` but the doubled `amountBought` also doubles the leader-position credit.

### 4. Leader's legs missed or mis-sized by in-transaction inflation (false negative). Verdict: safe against an outside adversary, fail-safe by construction. Severity: Low. Crown jewel 2.

What blocks mis-sizing: confirmation requires exact equality of leader OUT sum with pool `paid` and leader IN sum with pool `got` for the same ordered token pair; any extra leader leg, extra swap of the same pair by anyone else, or an extra token leg breaks equality or sets `ambiguous`, and nothing is mirrored (never guessed). P12 proves each: an extra 7 wei of the same token in, a third party's same-pair swap in the same hash, and an extra different token in all leave `callbacks == 1` (no new mirror). P05: two sold tokens in one transaction is not mirrored. P05b: a netted multi-hop (X to Z to Y) is not mirrored because no X to Y flow exists. P05d: both legs through an unlisted pool is not mirrored.

Who could inject inside the leader's transaction. Only code that runs during it: a hook on a listed pool, a recipient-callback token (ERC777 style) among the watched tokens, a batching contract. A third party cannot add transfers to the leader's transaction from outside (different hash: P07b shows dust to the leader in other transactions never interferes). So the risk is suppression, not forgery, and needs the leader to route through attacker-influenced code. Every suppressed swap skews the vault's `leaderPosition` (see backstops).

### 5. Hooked pools can be listed. Verdict: hardening-worthwhile. Severity: Low.

`_addPool` accepts any `PoolKey`, including a non-zero `hooks` address (P09 lists a pool with hooks 0xBEEF). A hook can alter swap deltas and run code inside the leader's transaction, which is the in-transaction injection path of finding 4, or can make the Swap-log amounts differ from the transfers. Only the owner can list pools, and the vault itself trades hookless pools only, so require `key.hooks == address(0)` in `_addPool` for v1.

### 6. Cost-asymmetry griefing: every swap on a listed pool and every transfer to or from the leader costs the watcher a reaction. Verdict: exploitable as a liveness attack (cost ratio UNVERIFIED). Severity: Medium (liveness only, no fund loss).

Vector. The Swap subscription is per listed pool and matches every swap by anyone; the Transfer subscriptions match any sender of dust to the leader (OUT is pinned to the leader as sender, IN to the leader as receiver, with the other side free). Measured react cost: a third-party Swap log 116,323 gas writing 3 storage slots; a 1-wei dust transfer to the leader 128,912 gas writing 4 slots (P07). The Economy docs add a fixed surcharge of 100,000 gas per reaction (fee = base price x coefficient x (gas used + K)), and a reverting `react` is charged in full. An attacker pays an origin-chain swap or transfer on Unichain; the watcher pays about 220k to 230k gas-equivalents on Lasna per event. I could not verify the relative gas prices, so I cannot say the attack is profitable, only that every event costs the watcher.

Consequence. When reserves and balance run out the contract goes into debt and the network stops delivering anything ("a contract in debt receives nothing"); leader swaps during the outage are lost and never replayed, each also skewing the vault's `leaderPosition`. Recovery is `depositTo` on the system contract, which works; the watcher exposes no `coverDebt()` wrapper (the docs recommend one) so direct transfers alone do not clear debt.

Organic version. Listing a busy pool makes the watcher pay for the entire pool's volume in normal operation, with no attacker. This is documented in the contract's header but is the largest practical operating-cost risk.

Mitigations. Pin the PoolManager counterparty on the Transfer subscriptions (finding 1) so arbitrary-sender dust no longer matches; list only low-volume pools; add an `onlyOwner` or open `coverDebt()` wrapper; monitor the reserve. The vault caps are irrelevant here because no mirror is produced.

### 7. No ring buffer: unbounded state growth. Verdict: hardening-worthwhile. Severity: Low.

`txs`, `flows` and `seenLog` are never deleted, so third-party Swap logs and dust permanently add 3 to 4 slots per event (P07). It cannot evict a real pending leg (state is per transaction hash, so no shared capacity), and each write is O(1). The cost is paid through finding 6's gas, and the growth is unbounded on the Lasna chain. Options: clear a transaction's state when it completes (`s.done`, and its `flows`) or accept it.

### 8. Replay of exactly the same log is safe. Verdict: safe.

`_alreadySeen` (P06) ignores a repeated `(txHash, logIndex)`, and `done` blocks anything after confirmation. P11b: a swap confirmed while paused is marked done and never revived by unpausing.

### 9. Swap-log authenticity and Transfer wildcard. Verdict: safe. Crown jewel 1.

- The shipped watcher does NOT use a wildcard. Every Transfer subscription names an exact token contract AND pins the leader on exactly one side; every Swap subscription names the exact PoolManager and one pool id (P01 checks all 11 subscriptions: contract never zero, chain never zero, 6 Transfer, 5 Swap). The wildcard probe in Test C was an experiment, not the product.
- Defense in depth: `react` independently re-checks `chainId == ORIGIN`, `watched[contractAddress]` for transfers, and `contractAddress == POOL_MANAGER` plus `pools[id].configured` for swaps, so even a log delivered by mistake from the wrong emitter does nothing. P03 feeds impostor Transfer logs on an unwatched token and an impostor-emitter Swap log carrying the real pool id and exact amounts straight into `react`: no callback. The docs confirm matching is equality only per subscription and that subscriptions belong to the calling contract.
- A malicious token therefore cannot forge a leader transfer or a Swap log. What anchors the whole argument is the owner supplying the correct `POOL_MANAGER` at construction (immutable, not verifiable on-chain).

### 10. `react` caller. Verdict: safe.

`onlySystem` rejects any caller but 0x8888...8888 (P02: an external account and the watcher's owner both revert with `NotAuthorized`), and the docs state the modifier reverts for anyone else. A contract's subscriptions can only be changed by that contract. Pay and debt paths are `onlyServiceProvider`.

### 11. Native-ETH legs and half-visible swaps. Verdict: safe.

A native pool (`currency0 == address(0)`) is only remembered (`flaggedPool`) and never creates a pool flow, so a native leg cannot be read as a token amount (P05c: ETH to token swap produces one `Skipped(NativeLeg)` and no callback). A swap with only one visible leg, or through an unlisted pool, has no corroborating flow and is not mirrored (P05d).

### 12. Payload integrity and provenance. Verdict: safe.

The callback is built with `abi.encodeCall(IMoochVault.mirror, ...)`, so the signature is compiler-checked against the interface. P08 decodes the actual payload: selector equals `mirror`, placeholder first argument zero (the system injects the reactive address), tx hash equals the origin hash, leader, tokens and amounts equal the leader's real transfer amounts (not pool amounts), provenance equals `PROVENANCE_DIRECT` (1), recipient is the vault and chain is the destination. The vault authenticates via the callback proxy and `_CALLBACK_SENDER`.

### 13. Access control and lifecycle. Verdict: safe, with two hardening notes. Severity: Low.

P11: every lifecycle function (`addToken`, `removeToken`, `addPool`, `removePool`, `pause`, `unpause`, `retire`, `withdrawReserve`, `setVault`) reverts for non-owners; `setVault` is once only. P11b: `pause` drops and does not replay; `retire` removes all 11 subscriptions (subscription count 0), blocks `unpause` and `addToken`, and the reserve can still be withdrawn. The owner cannot reach any vault's funds. What the owner can do: stop the watcher (pause, retire, remove tokens), drain its reserve (silently disabling it), or point the one-time `setVault` at the wrong address permanently (misrouted callbacks, no recovery short of redeploy).
Hardening notes: `OWNER` is immutable with no transfer or two-step handover (key loss means no more pausing; an owner that is a contract without `receive` makes `withdrawReserve` fail); in a future multi-follower design the watcher owner becomes a crown-jewel trust root, because it chooses tokens and pools.

### 14. Reflexivity guard. Verdict: safe, narrower than documented. Severity: informational.

P10: a Swap log whose sender is the vault is dropped, and the identical swap with the router as sender confirms. It guards only that. It cannot matter cross-chain, and on a same-chain deployment the vault's mirror swaps have no leader transfers, so the guard is redundant there; it also does not save the reaction cost (the reaction has already run). A contract at the vault's address on the origin chain (for example via same-address deployment) would make the leader's swaps through it invisible, which is an unlikely edge.

### 15. Minor, informational.

- Legs above `type(uint128).max` are ignored and a sum overflowing `uint128` reverts the reaction (charged): a false negative for tokens with extreme unit counts, fail-safe.
- Non-standard tokens that index the value (empty data) are ignored; ERC721 is excluded by `data.length != 32`. The docs recommend checking `opCode` (3 for an ERC20 Transfer); it would be a more explicit filter.
- `_tryConfirm` returns without marking done if `vault` is unset, and nothing retries it; swaps seen before `setVault` are lost.
- `uint128(-a0)` on a Swap log with `int128.min` would revert; unreachable from the real PoolManager.
- If `requestCallbackV_1_0` itself reverts (for example under debt) the whole reaction, including the leg bookkeeping, rolls back and the swap is not retried.

## Summary table

| # | Finding | Verdict | Severity |
|---|---|---|---|
| 1 | Corroboration binds amounts, not swapper (co-inclusion) | hardening-worthwhile | Low to Medium (conditional) |
| 2 | Phantom mirror after origin reorg | hardening-worthwhile, unverified | Low to Medium |
| 3 | Re-keyed interleaved duplicates double amounts | hardening-worthwhile | Low |
| 4 | In-transaction inflation suppresses a mirror | safe (fail-safe) | Low |
| 5 | Hooked pools can be listed | hardening-worthwhile | Low |
| 6 | Reaction-cost griefing and organic cost | exploitable (liveness, ratio unverified) | Medium |
| 7 | Unbounded state growth, no ring buffer | hardening-worthwhile | Low |
| 8 | Exact replay | safe | none |
| 9 | Swap-log and Transfer authenticity, no wildcard | safe | none |
| 10 | `react` caller | safe | none |
| 11 | Native legs, half-visible swaps | safe | none |
| 12 | Payload and provenance | safe | none |
| 13 | Access control and lifecycle | safe, notes | Low |
| 14 | Reflexivity guard | safe, narrow | informational |

## Answers to the two crown-jewel questions

1. Can anyone other than the leader cause a mirror, or one with wrong amounts or tokens? Not on their own. Tokens and amounts always come from the leader's own real transfers, emitters are pinned, and forged logs and cross-transaction pairing do not confirm (P01, P03, P03b, P04b, P08). The residual is findings 1 to 3: a mirror of genuine leader transfers when one transaction mixes in a matching third-party swap (needs the leader's transaction), and phantom or doubled mirrors under origin reorg or interleaved replay (unverified, needs a reorg).
2. Can an outsider make the watcher miss or mis-size the leader's swaps? Mis-size: no, equality or nothing. Miss: only by running code inside the leader's transaction (finding 4 and 5), or by exhausting the watcher's reserve (finding 6), which is the practical lever.

## Not verified

Origin-chain reorg and preconfirmation treatment by Reactive; real router transfer topology (finding 1's mitigation); the lREACT-to-origin gas price ratio (finding 6); behavior of the production `requestCallback` under debt. Nothing here was run live.
