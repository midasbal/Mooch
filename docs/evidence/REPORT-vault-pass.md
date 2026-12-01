# Vault pass

> **Curated copy.** This is an internal record. **Nothing here is an audit, and the code is not audited.** Where a record says "independent" or "reviewer", it means a separate internal review pass; no outside person or firm took part. The text below is the dated record as written. Nothing was removed.
>
> **Read with care:** Its figures of 670,000 gas delivered at an 800,000 request, and 520,000 at 650,000, are **wrong**: the vault receives about 612,700 and 465,000. Its claim that the position reset is safe by construction was **corrected** by REPORT-batch-review.md.

2026-11-30. Vault only; the watcher and deploy script are unchanged. No git, deploys or live transactions. **Not deployed.**

## Result

- **Full suite on the final code: 340 passed, 0 failed** (294 before, 46 new), fork tests included. Invariant campaign: 640 runs, depth 500, **320,000 calls, 0 reverts**, 389 s, `--fuzz-seed 1`.
- **Buy-path mutation: 35 of 36 killed.** The survivor is equivalent.
- **Gas:** worst measured callback 365,536 of the 520,000 the vault receives.
- **Size:** 19,668 to 21,448 bytes (3,128 below the 24,576 limit).
- No separate adversarial read of this diff has been done. It remains in PLAN.md step 5.

## What changed

### 1. Classify first (the fix)

`_classifyAndRecord` replaces "record, then undo at the band". It runs after the replay check and before every gate.

| Fill | Position | Reported |
|---|---|---|
| Buy, pool configured, out of band | untouched | `RatioOutOfBand`, even if frozen, exit-only, latched or capped |
| Buy, pool configured, in band (or band off, or provenance 1) | rises | the gates decide |
| Buy, no configured pool | untouched | the gates' reason, normally `UnsupportedToken` |
| Buy that cannot be judged | untouched | `SwapFailed` (unreadable price) or `MarketUnfillable` (unrepresentable quote) |
| Sell into an active base | falls | exit path, as before |

Choices I made where the instruction did not spell it out:
- **"Configured pool" means this token against this base.** A buy paid with a base that has no pool for the token cannot be judged, so it is not tracked.
- **Sells still lower the position without a pool.** Otherwise removing and restoring a pool would leave an over-count.
- **The band judges the leader's whole fill**, not the clipped spend. The ratio is the same; only rounding and extreme sizes differ.
- Duplicate, wrong leader, zero amount and not-base-pair behave as before.

Behaviour changes to know about:
- **Buys made before a token or pool is configured are no longer tracked** (they were). A later partial sale can then sell a larger fraction, up to everything. Safe direction, but visible. It matters when adding a token the leader already holds.
- A real buy priced more than 20 percent off spot (very large leader impact) is now dropped even while the vault cannot buy. Before, it stayed tracked if an earlier gate skipped it.
- The verdict uses the spot at delivery. Someone who moves the pool can drop a real buy from tracking (safe direction).
- A rejected buy no longer emits the pair of `LeaderPositionUpdated` events. It emits none.

Regression test: `test_regression_aPhantomDeliveredWhileFrozenDoesNotUndersizeTheLeadersFullExit` (the report's sequence; the full exit now sells everything). Nine further tests put an out-of-band and an in-band buy through each gate: freeze, exit-only, breaker, drawdown, funds, exposure, per-token cap, window and minimum size.

Two older tests asserted the replaced behaviour and were changed: the unsupported-token assertion in `test_leaderPosition_advancesEvenWhenTheFollowerDoesNotTrade` now expects no tracking, and the corrective-event test now expects no position event.

### 2 to 6

| Item | As built |
|---|---|
| Exit-only | `exitOnly`, in slot 1 beside `enabled` (checked with `forge inspect` and a test). `setExitOnly`, event, `SkipReason.ExitOnly` = 20, first in the buy path, so no latch or window is touched. Freeze takes precedence. Exits and `withdraw` work |
| `health(remoteBase)` | ETH balance, proxy debt with `proxyDebtKnown`, ETH threshold, live `ethLow`, `enabled`, `exitOnly`, and the `buyControls` struct (exposure, failure streak, latches, window, PnL). A proxy that reverts or returns nothing does not revert the view |
| Low-ETH signal | `setEthLowThreshold(wei)`, **0 (off) by default**. `EthLow(balance, threshold)` once per dip; re-arms when the balance is seen at or above the threshold. Setting the threshold re-arms and checks at once |
| `coverDebt()` | Permissionless and payable, so anyone can fund and clear in one call. Pays exactly the debt to the proxy. Reverts if the balance is short. Excess stays in the vault |
| `VERSION` | `2` |

**Limits of the low-ETH signal.** The proxy's `pay` is not virtual in the library, so the vault cannot react to a payment. It observes on each delivery, ETH withdrawal, `coverDebt` and threshold change, so a crossing normally shows one callback late. An indebted vault may get no further callbacks: **set the threshold to several callbacks' worth**, and have monitors read `health().ethLow`, which is computed live. I did not override `receive`, because the extra storage read could break senders limited to 2,300 gas. As a result, a top-up followed by a payment with no observation in between would not re-arm.

**`coverDebt` evidence.** On the Base Sepolia fork, the real proxy's `debt()` is readable and a zero-debt `coverDebt()` succeeds (added to `test_F2`). **Settling a non-zero debt is tested against a mock only.**

Not built, though PLAN.md had them: a `mode()` view, and proxy reserves or the bands inside `health`. They were not in this request; the bands are already public.

## Position reset: recommendation

**Build it, zero-only. I built it** (`resetLeaderPosition(remoteToken)`, owner only, one event).

Reasons:
- **Classify first does not end over-counting.** Left over: phantoms priced inside the band (in the earlier legs-only measurement, 34 percent of phantom buys that reached the check passed it), leader sales the watcher cannot see (other venues, native ETH, transfers; coverage research suggests this is common), and sales into a base the owner removed.
- **Without it an over-count has no remedy.** `withdraw` saves the tokens held, but the record stays high and later exits of that token stay undersized. Removing and re-adding the token does not clear it. With one redeploy left, it cannot be added later.
- **Zero-only is safe by construction.** The position after any later fills is never higher when starting from zero than from the old value, so every later exit sells at least as large a fraction. It moves no funds and touches no ledger. A fuzz test checks that a reset never makes the next exit smaller.

I would **not** build a resync that sets any value: a wrong high value undersizes exits, which is the failure being repaired, and the "true" figure has to be worked out off chain.

Costs, which belong in the README:
- It is blunt: the next leader sale of that token, however small, sells **everything** held against that base.
- The record is per token, not per base. Until a new buy is tracked, the next sale into each base empties that base's holding.
- If a new buy is tracked first, later exits are sized against the new buys only, so they sell more than proportionally.

It is about eight lines and one test group, if you would rather drop it.

## Tests

- 46 new unit tests in `test/MoochVault.t.sol`; new mock `test/utils/MockCallbackProxy.sol`. `forge fmt` also rewrapped some older lines in that file (whitespace only).
- **Invariant suite** (same 640 x 500 configuration):
  - The handler now computes **its own band verdict** from pre-trade state. New assertion: **an out-of-band buy never advances the tracked position, on any skip path.** Fills within 1 bp plus 2 units of an edge, or dust, follow the vault's report.
  - Its position model follows classify first. New actions: exit-only, ETH threshold, `coverDebt`, reset. Also checked: no trade while frozen, no buy in exit-only, `EthLow` once per crossing, `coverDebt` pays only the debt to the proxy, and the new owner calls reject others.
- **The new assertion can fail.** In a scratch copy, with the per-step checks removed, an out-of-band buy was allowed into the position on one path at a time: frozen, exit-only, latched. **All three caught** (2 to 4 calls).

Reach (separate instrumented run, same seed; 641 rows):

| State | Count | Rows reaching it |
|---|---|---|
| Out-of-band buys | 6,686 | 640 |
| ... while frozen / exit-only / latched / no room | 952 / 1,650 / 56 / 696 | 400 / 533 / 38 / 266 |
| In-band tracked / of which not bought | 18,209 / 11,753 | 641 |
| Buys with no configured pool | 4,090 | 625 |
| Edge verdicts (vault report followed) | 506 | 364 |
| Mirrored buys / exits | 6,456 / 4,070 | 638 / 619 |
| `coverDebt` paid / short | 13,267 / 2,736 | 641 / 624 |
| `EthLow` events / resets | 106 / 5,048 | 97 / 641 |

Mirrored trades are fewer than in the previous campaign (9,764 / 6,121) because exit-only and the new actions take a share. Unjudgeable quotes and `MarketUnfillable` were **never reached**; unit tests cover them.

## Mutation (buy path only)

Script: `script/mutate_vault_pass.py`; results: `mutation-vault-pass.jsonl`. Scratch copies only; unit, integration and local gate tests.

| Group | Mutants | Killed |
|---|---|---|
| Classification and position record (C01 to C19) | 19 | 18 |
| Exit-only (X1 to X6) | 6 | 6 |
| Buy gates and sizing (B01 to B11) | 11 | 11 |

- **C06 survived and is equivalent:** `removeToken` deletes the token's pools for every base, so an inactive token never has an active pool.
- **C09 (wrong quote direction) was at first killed only by the extreme-price test**, because the test pools sit at 1:1. I added a direction test at 4:1 and re-ran C09: the new test fails on it too. That re-run is the extra pair of lines at the end of the results file.
- `health`, the ETH signal, `coverDebt` and the reset are outside this scope: unit and invariant tests only, not mutated.

## Gas

| Same test, before and after | Before | After | Change |
|---|---|---|---|
| Fork, real PoolManager: first buy, every control on | 333,866 | 340,241 | +6,375 |
| Local integration: first buy | 301,940 | 308,108 | +6,168 |
| Local integration: steady buy | 199,340 | 205,508 | +6,168 |
| Local integration: sell | 227,781 | 230,312 | +2,531 |

New test: local PoolManager, cold accesses, **exactly 520,000 gas delivered** (650,000 requested less the proxy's 130,000). Every trade executed, with no capacity skip.

| Case | Gas |
|---|---|
| First buy, all controls on, `EthLow` firing (worst) | 365,536 |
| Steady buy | 221,341 |
| Proportional exit | 229,194 |
| Out-of-band skip | 78,867 |
| Exit-only skip | 90,356 |

The fork figure has the ETH signal off; `EthLow` firing was not measured on the real PoolManager.

## Follow-ups for step 5 (also in PLAN.md)

- The deploy script must set `ethLowThreshold`, and `check()` should verify it and `exitOnly`. Without this the signal ships off.
- The soak driver needs skip reason 20 and the new position-event behaviour.
- The watcher still needs its version marker.
- One adversarial read of the batch diff.

PLAN.md now records the classify-first rule, marks this pass built, and notes that its schedule table is out of date.
