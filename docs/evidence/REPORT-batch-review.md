# Batch review: vault and watcher passes

> **Curated copy.** This is an internal record. **Nothing here is an audit, and the code is not audited.** Where a record says "independent" or "reviewer", it means a separate internal review pass; no outside person or firm took part. The text below is the dated record as written. Nothing was removed.
>
> **Read with care:** Its figures of 670,000 gas delivered at an 800,000 request, and 520,000 at 650,000, are **wrong**: the vault receives about 612,700 and 465,000. It describes the code before partial exits.

2026-11-30. Findings only: **nothing under `src/` or `script/` was changed**. Only tests were added. No git, deploys or live transactions.

## Verdict

**Do not redeploy yet.** I found no new way to move funds out, corrupt the inventory, cost or PnL ledgers, or execute a buy that fails an enabled band. But **the vault can end up unable to follow the leader out** (H-1), and the safety argument behind both classify-first and the position reset is false for real swaps.

**A correction to my earlier work.** In REPORT-vault-pass.md I called the zero-only reset "safe by construction", said it makes every later exit sell at least as large a fraction, and cited a fuzz test. I also wrote that under-counting "over-exits and is safe". The arithmetic holds for the amount **requested**. It does not hold for the amount **sold**: an exit is all-or-nothing, so a larger request can sell zero. My fuzz test passed only because its pool is very deep (1e24).

| ID | Severity | Finding | Source | Evidence |
|---|---|---|---|---|
| H-1 | **High** | A large exit sells nothing; an under-count or zero position can strand the whole holding | Both | Reproduced |
| M-1 | Medium | A leader's token-to-token sale never lowers the position | Reviewer | Reproduced |
| L-1 | Low | With no active liquidity the classification price is free to move | Mine | Reproduced |
| L-2 | Low | Front-running a buy callback is not harmless | Reviewer | Reproduced |
| L-3 | Low | An unfinished exit is diluted if the leader buys again | Reviewer | Reproduced |
| L-4 | Low | A rejected phantom exit still zeroes the position | Reviewer | Reproduced |
| L-5 | Low | More ways to over-count than documented | Mine | Reasoned |
| I-1 to I-5 | Info | Double signal, split control, constructor owner, monitoring gaps, stale comments | Both | Mixed |

**Method.** I reviewed the diffs against both scratch baselines (both still present). One independent reviewer got the code and baselines, but not my notes or conclusions. I reran its 11 proofs on identical source (same output) and checked the code facts behind them. Its proofs mostly print results rather than assert; mine assert.

Reproductions, kept **out of the suite** because they pass when a bug is present: `script/review/repro_batch_review.t.sol` (3 tests) and `script/review/repro_independent_review.t.sol` (11). All 14 pass from those saved copies.

---

## H-1. An exit is all-or-nothing, so selling more can mean selling nothing

**Cause.** `executeSwap` reverts if the whole sale misses `spot * (1 - exitSlippageBps)`. Buys are capped one at a time and accumulate; an exit is not capped. Once the position is 0, **every** later leader sale asks for the whole holding and fails the same way.

**When it bites.** In one active range, with a 0.3 percent fee, a single exit fails above roughly **4.9 percent of the pool's active reserve** of the token at the 5 percent default (8.4 percent at 8; 10.8 percent at the 10 percent maximum). This is arithmetic, consistent with the runs. With the deploy defaults (exposure up to 0.05 ETH), a full exit at the ceiling needs about 1 ETH of active reserve. **I did not check the demo pool's depth.**

**Reproductions** (holding about 10 percent of the pool's reserve unless noted):

| Case | Result |
|---|---|
| Accurate position, leader sells 20 percent | sells 20 percent |
| **After `resetLeaderPosition`**, same sale, then two more including the whole remainder | all `GuardTripped`; **100 percent kept** |
| Position under-counted, leader sells a tenth | `GuardTripped`, nothing sold |
| **One honest 100 percent leader sale**, nothing unusual | fails; a later small sale also fails; position 0, holding stuck |
| Attacker front-runs **one** buy callback so a real buy goes untracked (about 0.079 WETH round trip), leader later sells that lot | every later sale fails; all stuck |
| Same sequence without the attacker | later sales mirror; holding falls by half |

Tests: `test_repro_A_*`, `test_repro_A2_*`; `test_poc1a` to `test_poc1e`.

**What is old and what is new.** The all-or-nothing exit and the zero-position retry predate this batch (the honest case needs neither new feature). New: the reset is a direct route into it, classify-first creates under-counts in more situations, and new comments call both safe.

**Also false** (reasoned, not run): the reset "cannot make the vault keep more". Besides the above, a bigger exit frees room under the exposure and per-token caps, so later buys the caps would have refused can execute.

**Impact.** No theft. The follower stays in a position the leader has left. Recovery is manual: `withdraw`, or raising `exitSlippageBps`. A later tracked buy or a deeper pool can also unstick it.

**I raised this from my first rating of Medium to High** after the honest single-sale case: it breaks the product's main promise without any attacker or owner action.

**Proposed fix: let exits fill partially.** Pass a real price limit for sells instead of the extreme one. Set the **marginal** price limit to spot times `(1 - exitSlippage) / (1 - fee)`, converted to a square-root price in the swap's direction. Every unit sold then clears the floor whatever the liquidity shape. Check `out` against the floor on `spent`, apply the optional leader floor to `spent` too, and treat "already past the limit" or zero fill as a skip. Accounting already uses `spent`.
- The amount sold becomes `min(requested, what fits)`, which never decreases as the request grows. That restores "asking for more is safe" for a single exit. **This is reasoning; it is not built or tested.**
- The remainder sells on later leader sales as the pool recovers. If the leader never sells again it stays until `withdraw`; document that.
- It changes `V4Swapper` and the `executeSwap` signature, so the exit path needs unit tests, the invariants and mutation again. There are 3,128 bytes of size margin.

**Until fixed:** correct the claims, do not use the reset while holdings are large for the pool, and keep exposure well below the threshold above.

## M-1. A token-to-token sale never lowers the position

**Cause.** The watcher pairs **any** two followed tokens. For A to B (neither a base), `_classifyAndRecord` returns early and the vault reports `NotBasePair`. The leader's sale of A is delivered and ignored.

**Reproduction** (`test_poc2`): the leader swaps all TOK to TOKB (reason `NotBasePair`), later rebuys TOK and sells that lot. The leader then holds none; the vault keeps its original lot and the position stays over-counted.

**Exposure.** Needs two followed non-base tokens. **The deploy script follows only the base and one token, so the demo setup is not exposed**; adding tokens, a supported feature, exposes it. The logic is old; the comment "A SELL always lowers the position" is new and wrong.

**Proposed fix:** when neither side is an active base, lower `leaderPosition[tokenSold]` (floored at zero) and emit the update. Keep `NotBasePair`. This also covers the documented gap for sales into a removed base. Fix H-1 first, since it makes under-counts safer. Whether such a sale should also trigger an exit is a separate decision.

## L-1. With no active liquidity, the price used to classify is free to move

**Cause.** Classification trusts `slot0`. In a v4 pool with no liquidity in range, anyone can move the price at **no token cost**. Configuration only requires the pool to be initialized.

**Reproduction** (`test_repro_B_*`): control, a phantom about 1,000 times off spot is rejected. All liquidity leaves. A helper moves the price for zero tokens (asserted). The same phantom is now **tracked**, and the vault loses nothing at that moment (its own buy trips the guard). Price and liquidity return. The leader sells its whole real holding and the vault sells **0.09 percent**.

**Needs:** an empty active range at delivery **and** a phantom from the leader's own activity or a hook; a stranger cannot make one alone. The reverse (not separately run) lets anyone get real buys rejected for free. Thin but non-empty pools remain cheap to move. That limit stays.

**Proposed fix:** in classification, treat zero active liquidity (`getLiquidity == 0`) as unjudgeable: report and do not track. State the thin-pool limit.

## L-2. Front-running a buy callback is not "harmless"

The contract notes say a front-run only causes a guard trip. A push beyond the band instead gives `RatioOutOfBand`, the buy goes untracked, and later exits are sized too large. **Reproduction** (`test_poc1d`): honest, the leader's 10 percent sale sells 10 percent; with the push, it sells about **100 percent**.

**Why Low (the reviewer rated Medium):** on its own, the effect is an early full exit at the restored price. In that run the push was 1,400 against a holding of about 2, so two 0.3 percent fee legs would cost about 8 (my arithmetic, not measured), more than the holding. It is cheap on thin pools, where it feeds H-1 (the 0.079 case). Classify-first extends it to frozen, exit-only and latched states.

**Proposed fix:** correct the comments. Tracking rejected buys would bring back phantom over-counting, and a time-averaged price is a larger design change; I propose neither for this submission.

## L-3. An unfinished exit is diluted by a later buy

The notes say a skipped exit is retried because the position is zero and the next sale sells everything. That holds only if **no tracked buy comes first**, including one the vault does not follow. **Reproduction** (`test_poc3b`): a full exit is rejected; in exit-only mode the leader rebuys 100 times as much and sells 1 percent. The vault **keeps 99 percent** of the lot the leader had left.

**Proposed fix:** document it. A per-token "unfinished exit" amount that later buys cannot dilute would close it, but adds state to the exit path; decide after H-1, which makes guard-trip leftovers smaller. Band rejections remain.

## L-4. A rejected phantom exit still zeroes the position

Lowering the position on a blocked exit was a deliberate choice, justified as "the leader did sell". For a **phantom** the leader did not. **Reproduction** (`test_poc3`): a phantom exit is rejected, the position goes to 0, and the next dust-sized sale **sells the entire holding** (or hits H-1).

**Proposed fix:** correct the reason and state the cost. Not lowering the position would risk over-counting real blocked exits. I would keep the behaviour.

## L-5. More over-count sources than documented (reasoned)

The notes list in-band phantoms, invisible sales and removed bases. Any **lost** sale also over-counts: a watcher pause (never replayed, which an existing test covers), either contract in debt, a reverted or gas-starved callback, `removeToken` on the watcher, or a real sale skipped as ambiguous. That events are lost during debt is the documented expectation, not verified.

**Proposed fix:** extend the list, and add to the operator checklist: after any outage, compare holdings with the leader and decide on a reset or `withdraw`. **Until H-1 is fixed, a reset can strand the holding.**

## Info

- **I-1. `coverDebt{value}` signals twice in one dip**, on both contracts (`test_poc4`, `test_poc4b`). The first observation counts the incoming value, re-arming, although the value only passes through. It costs the caller the debt, so it is not free spam. My unit tests assert this as intended. **Fix:** make the first observation use `balance - msg.value`, which still sees earlier top-ups.
- **I-2. Control can split.** The two ownerships move independently. A watcher owner who is not the vault owner can pause, retire or drain the watcher, cutting the vault's exit signals; changing the followed set also changes which legs pair. "The worst it can do is stop the watcher" understates this (a pause over sales over-counts). **Fix:** say so; the checklist should transfer both together.
- **I-3. The watcher's constructor owner is one step** (new in this pass). A wrong argument locks `setVault` and the reserve; "cannot be lost to a mistyped address" covers only transfers. The deploy script passes the deployer and its check requires it. **Fix:** narrow the comment.
- **I-4. Monitoring blind spots.** `health()` shows `drawdownTripped = false` while the condition already holds, until a buy evaluates it; never in exit-only mode (an existing test shows this). An unconfigured base reads as healthy with unlimited room. A short-balance `coverDebt` reverts, rolling back its own observation. Nothing can signal once in debt. **Fix:** document; optionally add `baseKnown` and a "drawdown condition holds" flag.
- **I-5. Stale or overstated comments.** "The only other caller that can make the vault act is the callback proxy" (`coverDebt` is public). "Exit cost is bounded by `exitSlippageBps`" holds only against the spot read at execution. "Exits always complete" is false (H-1). The watcher's "367k" worst-callback figure is old. **Fix:** with H-1.

---

## Integration coverage

Before this review, `MoochIntegration.t.sol` exercised **none** of the four features through the callback path, and delivered callbacks with unlimited gas.

| Feature, through watcher and vault together | Added test |
|---|---|
| Exit-only during a leader buy and exit | `test_e2e_exitOnly_*` |
| Reserve signal crossing during reactions | `test_e2e_reserveSignal_*` |
| Vault low-ETH signal | `test_e2e_vaultLowEth_*` |
| Watcher debt and `coverDebt` | `test_e2e_watcherDebt_*` |
| Vault debt, `health` and `coverDebt` | `test_e2e_vaultDebt_*` |
| Classify-first under freeze | `test_e2e_classifyFirst_*` |
| Position reset after unseen sales | `test_e2e_reset_*` |
| Vault `coverDebt` on the **real** Base Sepolia proxy (fork) | `test_F7_vaultCoverDebtSettlesADebtOnTheRealCallbackProxy` |

- In the new tests, callbacks get exactly **520,000 gas**, and fees go through each contract's real `pay()`.
- **The rule that debt blocks delivery is modelled by the test harness** from Reactive's documentation.
- `test_F7` **closes the gap in the vault report:** the real proxy credited the payment against a debt planted in its storage. How a debt arises and whether delivery resumes are still unverified.
- The reset test uses a deep pool, so it does **not** cover H-1.

## What tests and invariants do not cover

- **Nothing checks that an exit completes or how much is kept.** H-1, L-2 and the reset claim cannot fail the suite. The reset fuzz test uses only the deep pool.
- The invariant handler never sends a token-to-token fill (M-1), never empties a pool's active range (L-1), and never pushes and restores the price around one delivery.
- Its position model repeats the contract's rule, so it cannot show that the rule is wrong.
- It never transfers vault ownership or removes the first base, and checks the `EthLow` count only on callbacks.
- No invariant suite for the watcher. `MarketUnfillable` is never reached by the invariant run. Caps are not asserted there.

With the fix for H-1, add: an invariant that an exit attempt in a pool that can fill something sells something, and a fuzz test across thin pools that **the amount sold never decreases as the amount requested grows**.

## Checked and found sound

Within what the two reviews examined:
- No buy executes, and no configured-pool buy is tracked, while failing an enabled band on a non-exempt provenance. Classification and execution read the same pool with nothing in between. The retired provenance and a band of 0 skip the check by design.
- Replays return before classification. Exit-only touches no latch, window or streak and never blocks exits.
- `coverDebt` on both pays exactly the reported debt, only to the proxy or system contract, and touches no trade ledger. Re-entry during a swap cannot change swap accounting. The only nuisance is forcing a real debt to be paid early, which can make a withdraw-everything call revert. A second helper who sends value after the debt is cleared donates it to the owner.
- The reset is owner-only, can only write zero, and moves no funds (its effect on exits is H-1).
- Both ownership handovers: replace and cancel work, a zero nominee cannot accept, and authority follows the current owner.
- Reserve tiers and ETH threshold boundaries behave as described, apart from I-1.

## Suite

Run once on the final tree: **378 passed, 0 failed** (370 before, 7 end-to-end, 1 fork). Vault invariants: 640 x 500, 320,000 calls, 0 reverts, 418 s, `--fuzz-seed 1`. All source files unchanged. A passing suite does not contradict the findings: none is covered by it.

## Suggested order (your decision)

1. **H-1**, before any redeploy.
2. **M-1** and **L-1**: both small changes in classification. M-1 matters only if more tokens will be followed.
3. **I-1** and all the comment and checklist corrections (L-2 to L-5, I-2, I-3, I-5), in the same pass.
4. After the code changes: invariants with the new properties, mutation on the exit and classification paths, and a re-check of the 520,000 budget.

Submission is Dec 5. If H-1 cannot be built and verified in time, the honest alternative is to deploy with exposure small against the demo pool's measured depth, remove or clearly warn about the reset, and state the exit limit in the README.
