# Build report: legs-only detection (Option A) and the R7 band

> **Curated copy.** This is an internal record. **Nothing here is an audit, and the code is not audited.** Where a record says "independent" or "reviewer", it means a separate internal review pass; no outside person or firm took part. The text below is the dated record as written. Removed from this copy: a local path.
>
> **Read with care:** Its figures of 670,000 gas delivered at an 800,000 request, and 520,000 at 650,000, are **wrong**: the vault receives about 612,700 and 465,000.

Implementation and local tests, stopping before the fork-crafting and mutation gates. No deploys, no git, no live transactions, no keys printed. The README is untouched. Files changed: `src/MoochWatcher.sol` (rewritten), `src/MoochVault.sol`, `src/interfaces/IMoochVault.sol`, `script/MoochDeploy.s.sol`, `test/MoochWatcher.t.sol` (rewritten), `test/MoochVault.t.sol`, `test/MoochIntegration.t.sol`, `test/fork/MoochFork.t.sol`. The band research scripts are in `notes/script/coverage/`.

## 1. R7: the band decision

**Decision: implement R7, default 500 basis points (5 percent), per base, owner-tunable between 0 (off) and 5,000.** The data separates legitimate cross-chain divergence from implausible ratios by a wide margin; the band cannot separate a phantom whose ratio happens to be market-like, and says so.

### What was measured

For two pairs that exist on both chains, the leader-side pool (Unichain v4) against the follower-side pool (Base v3), at the moment of each Unichain swap plus 2 seconds (the callback lag):

- **Sample:** 30 random 1,000-block windows (about 8.3 hours of chain time) inside the last 12 days; every swap in the Unichain ETH/USDC and ETH/UNI pools in those windows, matched to the last price printed by the Base pool before that time (Base logs aligned by block timestamp). The Base public RPC prunes history beyond about 14 days, so older windows were not available.
- **The statistic is exactly what R7 tests:** the leader's realized ratio (amount in over amount out from the swap) against the other chain's spot.

| Pair (Base pool) | Swaps matched | p50 | p99 | p99.9 | Max | of which the leader's own fee and impact (vs its own post-swap spot) |
|---|---|---|---|---|---|---|
| ETH/USDC (Base v3 0.05 percent, about 599 swaps per 2,000 blocks) | 3,605 | 0.04 percent | 0.24 percent | 0.56 percent | **0.85 percent** | p99.9 0.11 percent, max 0.18 percent |
| UNI/ETH (Base v3 1 percent, thin: 7 swaps per 2,000 blocks) | 222 | 0.42 percent | 1.39 percent | 1.53 percent | **1.54 percent** | constant 0.30 percent (the fee tier) |

Swaps with a deviation above 2, 3, 5, 10, 15 or 25 percent: **0 of 3,827** in every case. Median swap size 0.057 ETH (ETH/USDC) and 0.004 ETH (UNI/ETH).

### Why 5 percent

- **Margin over the worst observed:** 5 percent is 5.8 times the worst ETH/USDC deviation and 3.2 times the worst of the thin UNI/ETH pair, which already includes the 1 percent Base fee tier and staleness from a pool that trades about every 10 minutes.
- **It sits above the existing buy tolerance:** the live buy tolerance is 3 percent, so on the high side the leader-ratio floor already refuses anything the band would (the band adds a clearer reason); the band's new protection is the low side, where the leader floor is lax and the local floor only binds 25 percent below spot.
- **Tighter is not defensible on this data:** at 2 percent the thin pair's tail (1.5 percent plus fee) leaves almost no margin, and a calm 8-hour sample says nothing about a 5 percent move in minutes.

### The false-negative risk (legitimate swaps the band would reject)

- In sample: zero. The honest limits: 8 hours in calm conditions on two liquid-to-thin pairs on one week's market. The pairs the leader sample actually traded (USDC against HYPE, SOL, UNI wrappers) do not exist on Base, so their divergence is unmeasured. A fast market, or a vault pool much thinner than Base's, could exceed 5 percent; the owner can widen the band per base.
- The cost of a false negative is a skipped buy (visible as `RatioOutOfBand`, no breaker effect, no spend), never funds. Exits are not gated.

### The catch rate against the phantom cases

There are **no real phantoms to test against**: the leader sample contained zero liquidity operations that formed a pair (REVIEW-legs-only.md). The catch rate is therefore a Monte Carlo model of my own, stated as such: random in-range and one-sided positions with log-uniform ranges (0.5 to 100 percent around the price), random liquidity, netted per currency, keeping only the cases that leave one token out and one different token in (46 percent of random draws in this model, which is not a real rate):

| Band | Rebalance phantoms inside the band (missed) | Zap-with-leftover phantoms inside the band (missed) |
|---|---|---|
| 1 percent | 0.3 percent | 0.0 percent |
| 2 percent | 0.7 percent | 0.0 percent |
| **5 percent** | **1.7 percent** (98.3 caught) | **1.0 percent** (99.0 caught) |
| 10 percent | 3.4 percent | 3.4 percent |
| 25 percent | 8.7 percent | 11.7 percent |

Reading: at 5 percent a modelled phantom passes about 1 to 2 percent of the time, and a phantom that passes by definition prints a ratio within 5 percent of this pool's spot, so the resulting buy is a trade at a plausible price whose only flaw is the notional. That is the residual: the hole is narrowed, not closed, and rests on leader selection and the caps for the rest.

### Side effect worth knowing

The band also skips a buy when the vault's own pool was pumped before the callback, because the leader's ratio is then far from the pumped spot. The integration test `test_theDestinationPoolMovesAwayFromTheLeadersPrice_vaultStandsAside` used to see `GuardTripped` from the leader floor; it now sees `RatioOutOfBand` first, and a new test with the band off confirms the leader floor still refuses it (two layers).

## 2. The ruleset as implemented

Watcher, confirming at the first complete pinned pair (R1 to R4, R6):

| Rule | Implementation |
|---|---|
| R1 pinned legs | unchanged: two subscriptions per followed token, `Transfer` with the leader and the PoolManager pinned as counterparties; `_onTransfer` re-checks the pin; zero and over-`uint128` amounts ignored |
| R2 one token per side, different | a second token on a side marks AMBIGUOUS; the same token on both sides marks AMBIGUOUS |
| R3 one log per side | a second distinct log on a side, even of the same token and even if the sum would be clean, marks AMBIGUOUS. Legs are no longer summed |
| R4 amounts | nonzero, at most `uint128` max (as before) |
| Confirmation | `_tryConfirm` on both legs present and not AMBIGUOUS: `SwapDetected`, then the callback with the leader's legs |
| Late legs | ignored once the entry is done (interleaved legs after the first pair stay ignored, as today) |
| R6 provenance | payload carries `PROVENANCE_LEGS = 2`; `PROVENANCE_DIRECT = 1` is retired (kept in the interface so old events decode) |
| Ambiguity | not mirrored and reported once as `Skipped(Ambiguous)` (see deviations) |

Vault, R7:

- `refBandBps[remoteBase]`, a separate mapping (so the `Limits` struct and its many test call sites are unchanged), default 500 set when a base is first configured (event `RefBandSet`), `setRefBand(base, bps)` owner-only, known bases only, 0 to 5,000.
- In `_mirrorBuy`, after the local spot quote the buy already reads: for `PROVENANCE_LEGS` payloads, the leader's implied output for the amount to be spent (`spend * amountBought / amountSold`) must lie within the band of the pool's quote for the same spend, or the buy is skipped with the new `SkipReason.RatioOutOfBand` (19). No new external call, no revert path (`_tryMulDiv`).

### Deviations from REVIEW-legs-only.md, for your review

1. **R7 applies to buys only, not exits.** The review said "buys" for the floor but the band was described generally. Exits are completion-guaranteed by design (the README says a price gap can never trap a position); gating them would break that. A phantom exit only reduces risk. Stated in the contract notes.
2. **R7 is two-sided.** The low side is the new protection; the high side duplicates the leader floor above about 3.3 percent but gives one clear reason. (A one-sided low band is equivalent for safety; two-sided is simpler to explain.)
3. **R7 applies to `PROVENANCE_LEGS` only.** Existing tests that use the retired value are unaffected, and the check is explicit about what it protects.
4. **An `Ambiguous` skip event was added** (the review specified silent skips). It only fires from the leader's own legs, costs a log not a reaction, and gives an operator some visibility for LP-like topologies. A lone leg (native, custody, an unfollowed token) is still silent, as the review said.
5. **The claim wording was corrected in the code notes:** the ambiguity rules see only legs of followed tokens (legs of other tokens are never delivered), so the claim is "no other leg of a followed token", not "nothing else of the leader's".
6. **R5 (the ModifyLiquidity exclusion) is not built**, per Option A.

## 3. The exact deletions

**`src/MoochWatcher.sol`** (663 to 504 lines, including a rewritten contract note; the Entry shrinks from 8 storage slots to 5):

- Imports `PoolKey`, `Currency`.
- Constants `SWAP_T`; flags `HAS_FLOW`, `HAS_FLAGGED`.
- Struct `PoolInfo`; Entry fields `paid`, `got`, `pairKey`, `flaggedPool`.
- State `pools` mapping and `_poolIds`.
- Constructor parameter `PoolKey[] pools_` and its loop; `retire()` pool loop.
- Functions `addPool`, `removePool`, `listedPools`, `_addPool`, `_unsubscribePool`, the `bytes32[]` overload of `_removeFromList`, `_onSwap`, `_maybeEmitSkip`.
- Events `PoolAdded`, `PoolRemoved`; errors `HookedPool`, `PoolNotListed`, `PoolAlreadyListed`.
- `SkipReason.NativeLeg` and `UnwatchedToken` (the enum is now `Paused`, `Ambiguous`); the `Skipped` event's `token` argument.
- The Swap branch in `react`, the reflexivity guard (it keyed on the Swap sender), and the Swap-flow checks in `_tryConfirm` (pair key, paid and got equality).
- The leg-summing code in `_onTransfer` and `txState`'s `flaggedPool` return.

**`script/MoochDeploy.s.sol`:** `WatcherConfig.pools`, the constructor argument, the `listedPools()` check in `check()`, and the pool setup in `watcher()`.

**Tests:** from `MoochWatcher.t.sol` (rewritten, kept 54 tests): the hooked-pool, pool-list, add and remove pool, native and unwatched skip-event, reflexivity, corroboration, Swap-flow and flow-pair tests were deleted or rewritten as the legs-only equivalents; the vault test arity is unchanged.

**What is kept on purpose:** `PROVENANCE_DIRECT` in the interface (retired comment); the vault's own `removePool` (a vault pool config, unrelated).

**Nothing dangles:** a repository search for `listedPools`, `addPool` (watcher), `NativeLeg`, `UnwatchedToken`, `HookedPool`, `PoolAdded`, `SWAP_T`, `corroborat` in `src`, `script` and `test` finds only the intentional text above and the vault's unrelated `removePool`.

## 4. Test results

**Full suite, final run: 220 passed, 0 failed** (7 integration, 54 watcher, 154 vault, 5 fork on the real pair).

- **Positive, mirrored with the leader's true net amounts:** a buy-shaped and a sell-shaped real swap; a real two-pool multi-hop (X to Z to Y) whose legs net to one pair; two swaps of the same pair in one unlock (netted by the PoolManager to one settle and one take, mirrored as 3e18, not a sum of logs); a fee-bearing swap (OUT leg 1.0001e18 against any pool figure, mirrored with exactly the legs); both arrival orders; duplicate delivery; the callback payload carries `PROVENANCE_LEGS`.
- **Skips:** partial fill with a refund seen before the pair (ambiguous); the same refund arriving after the pair has completed (mirrored with the first pair, pinned as a known residual); two OUT logs or two IN logs before completion, including a case whose sum would be clean; same token on both sides; two distinct tokens on a side (a real two-pool transaction); a native-ETH leg in both directions (no event, no callback); a swap into an unfollowed token (one leg, silent); LP add and LP remove (ambiguous, reported once, never mirrored); ambiguity reported once; a stranger's gift (a lone IN leg); a Swap log forced into `react` is ignored; no subscription on the PoolManager exists (a test asserts all six subscriptions are pinned Transfer subscriptions).
- **Retained hardening, all tested:** log-index dedup; reorg and block-hash re-inclusion reset (including that a superseded block's ambiguity does not poison the new inclusion); late duplicate on a completed entry is cheap; table collision and eviction; interleaving of different transactions; pause high-water mark and floor; nine-leg and over-32-bit-index ambiguity; gas floor and ceiling in the constructor; owner and lifecycle functions.
- **R7 (10 new vault tests, 1 integration, 1 integration variant):** default set and emitted, owner-only, bounded, known base only; a fill inside the band is mirrored with the legs provenance; legitimate cross-chain divergence (1.5 percent either side, with the live 3 percent tolerance) passes; exact band edges (on the lower edge passes, one wei beyond is skipped; the upper edge reaches the leader floor, one wei beyond is `RatioOutOfBand`); crafted off-market ratios (0.5, 0.2 and 100 times) are rejected with nothing changed (balances, inventory, exposure, window, failure streak, no latch), while the leader's tracked position still advances; the same crafted buy executes with the band off (the stated residual); exits are never gated; the retired provenance is not gated; a wider band lets a wider ratio through.
- **Gas (unit environment, cold):** first OUT leg 148,341; completing IN leg with the callback request 347,380; late duplicate on a completed entry 40,224. On the real system contract the worst `react()` is 148,682 (fork test). Vault, real PoolManager fork: first buy 333,666 (329,922 before, so R7 costs about 3.7k), proportional exit 206,105, both inside the 520k budget.

## 5. README changes this will require (not made)

1. **The detection claim:** replace the corroboration paragraph (How it works step 2, and the "checked against the PoolManager's Swap log" language) with the narrowed claim: the net exchange of one followed token for another against the v4 PoolManager within one transaction, exactly one OUT log and one IN log, amounts as the leader actually paid and received after fees; it is not independently verified as a swap; what it guarantees and does not (late legs, mixed-venue slices, liquidity operations netting to two legs, followed tokens only).
2. **Drop "Nothing is silent" and the native-ETH-swap event line:** native swaps, custody-forwarder swaps and other venues are silent skips with no event; only an ambiguous topology, a paused drop and the vault's own skips are events. List `RatioOutOfBand` among the skip reasons.
3. **v1 scope:** multi-hop leader swaps are now mirrored (as net legs) when the endpoints are a base and an allowlisted token; remove "Multi-hop leader swaps are not mirrored". The hookless-pool statement now applies to the vault's own pools only; the watcher no longer sees or refuses origin pools, so a swap in a hooked origin pool is mirrored from its legs.
4. **Reserve and subscription economics:** the watcher subscribes only to the leader's pinned legs; there is no pool-wide subscription, so a stranger's swaps cost the watcher nothing and the deliberate-drain vector and the busy-pool burn are gone. Replace the finding in the evidence and caveats sections accordingly, and keep the measured figures (0.057 per leader swap, no foreign reactions).
5. **Operating caveats, new:** the leader precondition (choose a leader who does not provide liquidity in the configured pairs; the coverage script can check), the reference band and how to size it (default 5 percent, widen for thin or fast pools, 0 turns it off and leaves the hole to leader selection and the caps), and the residuals above.
6. **Operating caveats, changed:** the "pumped pool" caveat now has the band as a first layer for legs-detected buys; update it.
7. **Live evidence and addresses:** the whole "Live testnet evidence" section describes the old watcher; it is stale until the pair is redeployed (the watcher's constructor and ABI changed, and the vault gained `setRefBand`). The deploy and verify commands lose the pool setup.
8. **Coverage section:** replace the measured pooled leader coverage with the legs-only figures from REVIEW-legs-only.md (29.7 percent against 26.1 percent for leader-like wallets, 39.5 against 37.5 percent chain-wide), and keep the median-leader line.

## 6. Open points for your review

- **R7 buys-only and two-sided** (deviations 1 and 2). If you want exits gated for symmetry, it contradicts the completion guarantee; I would not.
- **Band default 500:** I am confident for liquid pairs and unsure for the hot long-tail tokens, which I could not measure. If the owner's pool is thin, the owner should measure and widen it.
- **The new `Ambiguous` event** is an addition to the review; it is cheap to remove.
- **Hooked origin pools are now mirrored** (their legs are the real flows). That is a behaviour change; say if you want it restricted (it cannot be restricted at the watcher without the pool, so it would need a vault-side or documentation answer).
- **The residuals stay:** late legs after the first pair, mixed-venue slices, and liquidity operations that net to a pair and land inside the band.

## 7. Not done, by instruction

The crafted fork test (rebalance, collect-and-add, zap with leftover, donate plus swap, partial fill, interleaved ordering, multi-hop), the mutation run over the reduced watcher and the new vault check, the larger replay of two-sided flows without Swap logs, and the live proof on a redeployed pair. None of them has been started.
