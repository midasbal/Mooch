# Gate review: legs-only detection and R7, with real v4 operations

> **Curated copy.** This is an internal record. **Nothing here is an audit, and the code is not audited.** Where a record says "independent" or "reviewer", it means a separate internal review pass; no outside person or firm took part. The text below is the dated record as written. Removed from this copy: a local path.
>
> **Read with care:** It reviews the code as it stood on its date. Detection, exits and pool rules changed afterwards, and some findings were fixed later. Its buy band was 5 percent by default; it is now 20 percent.

2026-11-20. Design and test only: no deploys, no git, no live transactions, no keys printed. Source files are unchanged by this gate (the mutation runs restored them byte for byte, verified by hash). Added: `test/MoochLegsGate.t.sol` (17 tests), `test/fork/MoochLegsGateFork.t.sol` (the same 17 on the real Base Sepolia PoolManager), `test/utils/CraftRouter.sol`, `test/utils/HostileHook.sol`, one watcher test and one vault test from the mutation run, and `notes/script/mutate_legs.py` with its logs `mutation-legs.run1.jsonl` (all 31 mutants) and `mutation-legs.run2.jsonl` (the three re-run after the test gaps were closed). Full suite: **256 passed, 0 failed** (7 integration, 55 watcher, 17 crafted gate, 155 vault, 17 crafted gate on the fork, 5 fork).

## Verdict

**The gate found three real problems and no failure of the rules as written.** Legs-only plus R7 does what the review claimed for the shapes it was designed against, but the real v4 operations show the hole is wider than the model said in two places, and hooked origin pools open a new way to craft a mis-join. I would not redeploy until the first three findings below are decided.

1. **Hooked pools can mis-join legs, craftably, and can poison the leader's tracked position (new, material).** A hook that gifts the output token to the leader mid-swap produces an IN leg that pairs with the router's OUT leg before the real IN arrives. The mirror then carries the hook's chosen amount, not the swap's. R7 rejects an absurd gift as a buy, but the leader's tracked position still advances by the fake amount, and a later real exit is then sized against it: in the test the vault sold **0 bps** of its inventory for a real exit.
2. **A phantom exit is not gated, and it is large.** Of 117 phantom exits mirrored in the local run, the vault sold on average **97 percent of its inventory**, and 95 percent of them carried an implied price more than 5 percent from the local spot (85 percent more than 25 percent). R7 is buys only by design; this is the cost of that choice.
3. **The R7 gate is a provenance equality.** Any provenance other than 2 from the authorized callback path skips the band. No path in the system as built emits anything but 2, but the vault accepts any value.
4. **R7's real catch rate is about 81 percent of phantom buys that reach it, not the modelled 98 to 99 percent** (section 2), because real zaps and donations with a small liquidity part print market-like ratios. The ones that pass are mild (notional overstated by 2.7 percent at most) and clipped by the per-trade cap.

What held: no phantom was ever mirrored through R1 to R4 that I did not expect; interleaved pairs always took only the first pair; the positive cases mirrored the leader's exact legs; the real PoolManager on Base Sepolia gave the same results as the vendored one.

## 1. The crafted operations

Every case is a real transaction on a real PoolManager: swaps, liquidity changes with a salt, donations, several unlocks in one transaction, and a hook, composed by `CraftRouter` inside one unlock and settled by net per currency exactly as a real router does (it can take or settle first, to give both log orders). The leader's logs are delivered to the real watcher through its own subscriptions; any callback it requests is executed on the real vault with the vault's own limits (per-trade cap 1.0, buy tolerance 3 percent, R7 at the default 5 percent). Each sweep reverts the chain state between cases. Nothing is modelled. Two runs: a PoolManager built from the vendored v4-core source, and the deployed Base Sepolia PoolManager on a fork (the leader's tokens and pools are created on the fork; the vault's own pool sits on a vendored PoolManager). Results were the same wherever the token order did not matter and within a few cases where it did.

What the grids are: uniform sweeps of plausible parameters (ranges, liquidity ratios, sizes), not a population. The real-world population evidence is separate and unchanged: none of 149 real liquidity, donate and non-swap PoolManager transactions formed a pair (REVIEW-legs-only.md). The numbers below say what the rules do when such a transaction does occur.

## 2. Phantoms: what R1 to R4 and R7 did

"Buy-shaped" means the base token left the leader (R7 applies); "exit-shaped" means the traded token left (the exit path, not gated). Local run first, fork in brackets where it differs.

| Phantom (real operations) | Cases | R1 to R4 skip (ambiguous) | Buy-shaped pairs | R7 rejects | Leader floor refuses | **Mirrored as a buy** | Exit-shaped pairs | Mirrored as an exit |
|---|---|---|---|---|---|---|---|---|
| Rebalance: remove A, add B, one unlock (grid) | 384 | 184 (47.9 %) | 94 [104] | 90 (95.7 %) [98] | 2 [4] | **2 (2.1 %)** [2] | 106 [96] | 104 [94] |
| Rebalance, tuned (A to a one-sided X position, L_new scanned) | 61 | 11 | 50 | 49 | 0 | **1** (at L_new = 51 percent of L_old) | 0 | 0 |
| Zap: swap X for Y then add liquidity with part of Y (grid) | 120 | 15 (12.5 %) | 105 | 75 (71.4 %) | 0 | **30 (28.6 %)** | 0 | 0 |
| Collect fees from A and add B | 24 | 4 | 7 [13] | 7 (100 %) [13] | 0 | **0** | 13 [7] | 13 [7] |
| Donate X or Y netted against a swap | 16 | 1 | 15 | 7 (46.7 %) | 0 | **8 (53.3 %)** | 0 | 0 |
| **All grids, buy-shaped pairs that reach R7 (excluding the tuned scan)** | 544 | | **221 [237]** | **179 (81.0 %) [193, 81.4 %]** | 2 [4] | **40 (18.1 %) [40, 16.9 %]** | | |

### The real phantom-catch number

- **Against the modelled 98.3 and 99.0 percent:** rebalances alone are 95.7 percent (94.2 percent on the fork), which agrees with the model. Collect-and-add is 100 percent. But zaps are 71.4 percent and donations 46.7 percent, because a swap with a small liquidity add or a small donation prints a ratio within 5 percent of market. Pooled over these grids, **81 percent of phantom buys that reach the band are rejected and 18 percent pass.** The mix is my choice of grid, so the honest statement is the range: **47 to 100 percent depending on the operation, 81 percent on this grid.**
- **What passes is mild.** For passing zaps the notional is overstated by 0.77 percent on average and 2.72 percent at most; for donations 0.2 percent and 1.0 percent. The ratio is market-like by construction, so the resulting buy is a trade at a plausible price, and its size is capped: the largest spend in every sweep was exactly the per-trade cap (1.0), as the swap sizes exceeded it. A repeated phantom is then bounded by the exposure ceiling and the window cap.
- **A deliberate rebalance can be tuned to pass.** Scanning L_new in steps, the first value that passes the band was 51 percent of L_old, which matches the analytic point where the netted ratio equals market. So R7 stops accidents, not a leader who wants to fool it (an adversarial leader is outside the model; it is stated here so the README does not imply otherwise).
- **A cross-operation join passes naturally.** Two unrelated liquidity operations in two unlocks of one transaction (add X-only, remove Y-only, symmetric ranges) paired up as a buy at a ratio of 1.0000 and were mirrored at the cap. Real symmetric LP management could do this by accident.
- **R1 to R4 do real work:** 48 percent of rebalances, 12.5 percent of zaps, 17 percent of collect-and-adds and 6 percent of donations were skipped as ambiguous (same-sign flows give two OUT or two IN tokens). None slipped through silently without a reason.

### Phantom exits (the unguarded direction)

Exit-shaped phantoms are mirrored by the vault whenever it holds inventory, because exits are never gated:

- Local: 117 mirrored (104 from rebalances, 13 from collect-and-add). Mean sold **96.9 percent** of inventory (99.1 percent for rebalances, 79.6 percent for collect-and-add); largest 100 percent. Fork: 101 mirrored, mean 98.1 percent.
- **Their implied prices are far from market:** 111 of 117 (94.9 percent) are more than 5 percent off the local spot and 99 of 117 (84.6 percent) more than 25 percent off (fork: 96 and 88 percent). A wide band on exits would catch most of them. Legitimate divergence measured earlier is at most 1.5 percent.
- Consequence: a leader rebalancing a liquidity position in the followed pair can cause the vault to liquidate almost all its inventory at market, paying fees and slippage within the exit tolerance. It is risk reducing and recoverable (the vault is then flat and can follow the next buy), but it is not harmless, and it makes the vault mirror a leader's liquidity management as full exits.

## 3. Hooked origin pools

`HostileHook` (afterSwap and afterSwap-returns-delta permissions, etched at an address carrying the flags) was used in pools the leader swaps through.

| Hostile behaviour | Result |
|---|---|
| Gift of the output token Y to the leader mid-swap (0.99e18 on a 1e18 swap) | **Confirmed, with the hook's amount.** The gift's IN leg arrives before the router's OUT and IN legs (the hook acts inside the swap), so the first pair is (IN gift, OUT x). The real IN (1.987e18 including the gift) arrives after and is ignored. Payload: bought = 0.99e18. The vault mirrored a buy at the cap, and the tracked leader position moved by the gift amount. **R3 cannot catch this: the pair completes before the second IN log exists.** |
| Huge gift (1e27) | Payload ratio absurd: R7 rejects the buy (`RatioOutOfBand`). **But the tracked leader position advanced by 1e27** (it is recorded before any skip). A later real exit of 0.5 Y: the vault sold **0 bps** of its inventory. The follower can no longer exit that token by following the leader until the owner intervenes. |
| Gift of a third followed token Z | Pairs (OUT X, IN Z): confirmed; the vault skipped it as `UnsupportedToken` because Z is not configured. If Z were a configured token this is a phantom buy of Z. |
| 60 percent skim of the output | The legs are the real flows; the ratio is off-market; R7 rejects it. Safe. |

So the answer to "can it skip or stay bounded and not craft a passing phantom" is: it stays bounded by the cap, but **a hook author can craft a passing mis-join (a near-market gift) and a position inflation**, when the leader swaps in their pool. The earlier corroborated design refused hooked pools at the watcher; legs-only cannot see them. This is the principal finding. It needs the leader to trade in a hostile pool, which an aggregator can route a leader into without the leader choosing.

## 4. Interleaved legs and several pairs

| Transaction | Result |
|---|---|
| Two swaps of the same pair in two unlocks (O I O I), settle first or take first | Only the first pair (1e18) is mirrored; the second (3e18) is ignored. A safe under-size, never a sum |
| Swaps X for Y then Z for Y in two unlocks | First pair only; no mis-join |
| Swaps X for Y and Z for Y in one unlock | Two OUT tokens: reported ambiguous, nothing mirrored |
| Two liquidity operations in two unlocks that leave OUT X and IN Y | Confirmed as a buy (the cross-operation phantom above) |

Within legitimate unlock sessions a mis-join across pairs cannot occur: each unlock must net to zero, so legs of different swaps in different unlocks never interleave. The only mis-join routes are hooks, and operations that the leader itself nets into one pair.

## 5. Positive cases on the real PoolManager

All three mirrored with the leader's exact legs, on both PoolManagers: a normal buy (the vault clipped to the per-trade cap) and a normal sell (an exit); a real two-pool multi-hop X to Z to Y (nets to one pair, mirrored with the net legs); and a fee-bearing swap (a 0.5 percent router fee taken from the output, so the leader's IN leg is net; mirrored with exactly that amount).

## 6. Provenance

- **Nothing in the system as built emits provenance 1.** The only producer is the watcher payload (`MoochWatcher.sol:456`, `PROVENANCE_LEGS`); `PROVENANCE_DIRECT` appears only in the interface constant and in tests. A test runs two real swaps through the watcher and decodes every requested callback: all carry 2.
- **But R7's gate is a bypass for anything else.** The vault takes the provenance byte from its authorized callback path (the callback proxy with the immutable watcher as sender) and applies R7 only when it equals 2. With provenance 0, 1, 3 or 255, the same off-market buy (ratio 0.5) executes; with 2 it is rejected (tested). The sender is trusted, so this is not an attack by a stranger, and a compromised or non-conforming watcher can already send arbitrary amounts. It is still the wrong shape for a safety check: the exemption should be the exception, not the default.
- **Recommendation:** invert the gate (apply R7 to every provenance except an explicit exemption) or reject unknown provenance values at `mirror`. Either is a few lines.

## 7. Mutation run

31 mutants, scoped to the changed money-path code (the watcher's leg accumulation and confirmation, and the vault's R7, `setRefBand`, and the default band), running only the relevant tests (watcher and integration suites for the watcher; the R7, provenance, limits and construction tests for the vault). The runner restores the files and checks their hash after every batch: **restored byte for byte, true.**

| Result | Count |
|---|---|
| Killed | **29** |
| Survived, equivalent by design | **2** (W4a, W4b) |

- **The two survivors are one redundancy.** Ambiguity is enforced twice: `_onTransfer` returns after flagging, and `_tryConfirm` refuses an ambiguous entry. Removing either alone changes nothing; removing both (the multi-patch mutant) is killed by 16 tests. They show defense in depth, not a gap.
- **The first pass found two real test gaps, now closed.** (a) Dropping the done flag on a swap dropped while paused survived, because the pause floor and the log dedup masked it; a re-inclusion of the dropped swap in a later block above the floor would have been mirrored. Added `test_pause_aReInclusionOfADroppedSwapAboveTheFloorIsStillNeverMirrored`; the mutant is now killed. (b) R7 comparing the leader's whole output instead of the output for the amount spent survived, because no test clipped a legs-detected buy; added `test_r7_aClippedBuyIsComparedPerUnitSpent_notAgainstTheLeadersWholeNotional`; killed.
- Killed mutants include: both R3 second-log rules, the same-token-on-both-sides rule, confirming on one leg, swapped payload amounts, wrong provenance, repeated ambiguity reports, reopening a done entry, no reorg reset, counting an exact re-delivery, zero amounts, both halves of the pin, the 32-bit log index rule, R7's upper edge, lower edge, band-off behaviour, both band-arithmetic signs, the provenance gate, never applying R7, a zero band, the `setRefBand` bound and base check, the missing default band, and a wrong skip reason.

## 8. Adversarial read of the slimmed watcher and the R7 path

Findings, ordered by weight. "New" means introduced by the restructure.

**F1. Hook mis-join and tracked-position poisoning (new, high).** As in section 3. Root cause: confirmation fires at the first complete pair and there is no end-of-transaction signal, so a leg injected by a hook before the router's own legs becomes half of the pair. The position poisoning is a separate weakness in the vault: `_recordLeaderFill` advances the tracked position before any check, including R7. Options: (a) do not advance the tracked position when a legs-detected buy is skipped as `RatioOutOfBand` (record after the band, or undo on that skip), which removes the lock-out from a rejected fake ratio; (b) bound a single position increment against the amount the vault could have mirrored; (c) say plainly in the README that the watcher cannot see hooks and a hostile hook in a pool the leader uses can distort what is mirrored. (a) is small and closes the worst effect. The near-market gift mis-join itself cannot be closed at the watcher without the pool.

**F2. Ungated phantom exits (design consequence, medium).** An exit band, wide (for example 25 percent) and applied only to legs-detected payloads, would reject about 85 percent of phantom exits in the data while rejecting no legitimate exit measured. The cost is the completion guarantee: an exit blocked by the band is not retried until the leader's next sale (the existing zero-position branch retries a stuck exit). That is a real trade; a one-line README statement of either choice is the minimum.

**F3. R7 gated on `provenance == 2` (low to medium).** Section 6.

**F4. Near-market phantoms pass by construction (information).** A zap or donation within about 5 percent of market, a tuned rebalance, and a symmetric cross-operation join all pass. R7 narrows the hole, it does not close it, which the README must say.

**F5. A removed token can pair with an earlier leg (low).** If the owner removes a followed token while an entry holds one of its legs, a later leg of a followed token can still complete the pair, because the watched check runs per log, not at confirmation. Bounded by the vault's own token allowlist. A one-line check at confirmation would close it.

**F6. Nothing dangling from the Swap path.** No reference to a Swap subscription, a pool list, the flow fields or the removed skip reasons remains in `src`, `script` or `test`. The Entry is 5 slots. `SKIP_EMITTED` was repurposed for the ambiguity report and is covered by the report-once test and mutant W8.

**F7. The restructure did not weaken the table.** Because every log that reaches `react` is a leader leg, a stranger cannot aim logs at a slot, evict an entry or bill the watcher. Collision, eviction, reorg reset, dedup and the pause floor are all covered by tests and killed mutants. The only new abuse surface is the leader's own transactions (including through a hook), and the new `Skipped(Ambiguous)` log costs a log, not a reaction.

**F8. R7 arithmetic is sound.** It compares the leader's output for the amount actually spent with the quote for the same amount (mutant V13 proves a clipped buy is handled), has no revert path, cannot overflow for bands up to the 5,000 cap, and is off only when the owner sets 0.

**No new way for a stranger to create a phantom** was found: every confirmation needs the leader's own OUT leg against the PoolManager, which no third party can emit; the only third-party route is a hook in a pool the leader chose to swap in.

## 9. What I would change before a redeploy (not made; for your decision)

1. **F1(a):** do not advance the leader's tracked position on a `RatioOutOfBand` skip. Small, vault-only, directly closes the lock-out.
2. **F3:** invert the R7 provenance gate or reject unknown provenance. Small.
3. **F2:** decide the exit question. My lean: a wide exit band (25 percent) on legs-detected payloads with the existing retry, because it removes about 85 percent of phantom exits at no measured cost, but it is a policy change to the completion guarantee and you should make it.
4. **F5:** re-check `watched` at confirmation. Tiny.
5. **README:** state the hook limitation (F1), that near-market phantoms pass the band (F4), and the real catch range (47 to 100 percent by operation, 81 percent on this grid).

## 10. Gates, status

| Gate | Status |
|---|---|
| Crafted v4 operations, local and fork | **Done** (this document) |
| Mutation over the changed money-path code | **Done**: 31 mutants, 29 killed, 2 equivalent; two test gaps found and closed |
| Adversarial read | **Done**: F1 to F8 above |
| Larger replay of two-sided flows without Swap logs | Still open: the first pass (149 transactions, 0 pairs) stands; extend to 200 windows and all leader-like wallets |
| Live proof on a redeployed pair | Not started; blocked on the decisions in section 9 and on the README |
