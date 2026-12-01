# Verification: bounded stateful invariants (vault)

> **Curated copy.** This is an internal record. **Nothing here is an audit, and the code is not audited.** Where a record says "independent" or "reviewer", it means a separate internal review pass; no outside person or firm took part. The text below is the dated record as written. Nothing was removed.
>
> **Read with care:** The gap it reports was fixed afterwards by classifying each fill before any gate.

## Result

**All six invariants held.** The full suite ran once: **294 passed, 0 failed** (293 existing plus 1 invariant), fork tests included. Campaign: **320,000 calls, 0 handler reverts**. No file under `src/` changed (SHA-256 checked before and after). No git, deploys or live transactions; no symbolic checks.

Separately, **one gap outside the wording of the invariants** was found by code reading and reproduced (see "Finding"). It is not fixed.

## Configuration

- `runs = 640`, `depth = 500`, `fail-on-revert = true` (inline in the test). Seed used: `--fuzz-seed 1`.
- Time: **385 s** inside the full suite, 370 s in the instrumented rerun. The full suite's wall time was 627 s, including compilation.
- One `invariant_vaultSafety` function checks everything, so each property gets all the calls.
- Files: `test/invariant/MoochVaultInvariant.t.sol`, `test/invariant/MoochVaultHandler.sol`.

## Setup

- Real vault, real vendored v4 PoolManager, real swaps. Two bases, two mirrored tokens, three hookless pools, one of them thin.
- 16 handler actions: leader buys and exits through the callback path (in band, past the slippage floor, far outside the band, dust, uint128-sized, provenance 2, 1 and random, starved gas), replays with fresh payloads, unauthorized calls, owner withdrawals, limit and band changes, pause, resume, route and base removal and restore, outside market moves, token transfer freezes, funding and donations, callback gas payments, time.

## How each invariant is checked

| Invariant | Check |
|---|---|
| Inventory within balance | Per token, summed over both bases, after every call |
| Tokens leave only to owner, pool or gas | The test token logs each vault outflow **in storage**, so reverted swaps leave no entry. A mirrored trade: one transfer, to the PoolManager, equal to the reported input. A withdrawal: to the owner, exact amount. Every other action: none. All balance changes reconcile. ETH goes only to the owner or the callback proxy. Zero allowance to the pool and router |
| Band and position | An independent model of the leader position, compared after every delivery: only a band-rejected buy is left out; a blocked exit decrements |
| No double mirror | Per-hash mirror count at most 1; every replay must report `Duplicate` |
| Zero exposure at zero inventory | Zero inventory implies zero cost basis; zero inventory for a base implies zero `totalCostBasis`; total equals the sum of the parts |
| Authorized path only | Wrong sender, wrong reactive id, direct `executeSwap`, `unlockCallback`, `withdraw` and `pay` must revert and change nothing |

Also checked: one outcome event per delivery, and `mirror` never reverts with ample gas.

## Can the suite fail?

Eight bugs planted one at a time in a **scratch copy** (128 runs, depth 500). **All 8 caught**, each shrunk to 1 to 3 calls: inventory not reduced on a sell; extra token leak; band-rejected buy not undone; blocked exit not decremented; replay guard removed; withdrawal leaving cost basis; callback-sender check removed; proxy check removed.

## Reach (same configuration and seed)

| State | Count | Runs reaching it (of 641 rows) |
|---|---|---|
| Mirrored buys / exits | 9,764 / 6,121 | 641 / 633 |
| Band-rejected buys / blocked exits | 5,771 / 2,701 | 641 / 595 |
| Replays / of an already mirrored tx | 19,895 / 4,581 | 641 / 627 |
| Unauthorized attempts | 19,361 | 641 |
| Withdrawals clamping inventory / to zero | 3,685 / 1,665 | 628 / 595 |
| Breaker / drawdown skips | 353 / 146 | 98 / 48 |
| Guard / swap-failed / capacity skips | 2,234 / 5,525 / 564 | 580 / 608 / 367 |

Foundry reported 640 runs; the stats file has one extra row.

**Not reached:** `MarketUnfillable` (0). No starved delivery reverted the whole `mirror` call.

**Not covered:** the watcher (payloads are built directly); ownership transfer; whether exposure, per-token and window caps are respected (not in this list; unit tests cover them); non-18 decimals; fee-on-transfer, rebasing or reentrant tokens; hooked pools. A bounded random search is evidence, not proof.

## Changes made while building the handler

All three failures seen during construction were in the test, not the vault:
1. My extra check "base addresses never have a position" was wrong: after `removeBase`, that address is an ordinary token to the position record.
2. Oversized market moves pushed pools to extreme prices and the handler's price math overflowed. Moves are now bounded and lean to parity; the calculation saturates.
3. Reach tuning: added token freezes, smaller drawdown limits, fewer pauses, and fixed a bias where one huge buy starved later exits.

## Finding: an out-of-band buy stays in the position if an earlier gate skips it

**Severity: Medium.** No funds leave the vault. The failure is in the unsafe direction: the follower keeps tokens the leader has sold.

**Why the invariants pass.** "A band-rejected buy never advances the position" holds. This buy is never band-rejected: it is skipped for another reason before the band is evaluated.

**Root cause.** `mirror` records the fill into `leaderPosition` first (`_recordLeaderFill`). `_undoLeaderBuy` runs only at the band check in `_mirrorBuy`. Earlier exits keep the recorded amount: disabled, breaker or drawdown latch, the size skips (funds, exposure, per-token cap, window, minimum buy), zero-size or unrepresentable leader floor, unreadable or unfillable pool price, and unsupported token or pool.

Keeping *real* skipped buys is correct. The problem is a *phantom* one, which the band would have rejected.

**Minimal reproduction** (invariant setup, default 20 percent bands, provenance 2):
1. Real buy: 0.1 base for 0.099 token. The vault mirrors it and holds about 0.0997.
2. `setEnabled(false)`.
3. Phantom buy: 0.1 base for 100 token (about 1000 times off spot). Skipped `Disabled`.
4. `setEnabled(true)`.
5. The leader sells its whole real position, 0.099 token.

| | Position after the phantom | Vault holdings left after the leader's full exit |
|---|---|---|
| Phantom while active (control) | 0.099 | 0 |
| Phantom while paused | 100.099 | 0.0996 of 0.0997 (**99.9 percent kept**) |

Only the paused case was run. The other gates follow from the same code path and were **not** individually reproduced. The probe was a scratch test and is not in the suite.

**Impact.**
- Later exits of that token are undersized by the ratio of the real position to the inflated one. The damage scales with the phantom's size; a small one only dilutes.
- Nothing resets `leaderPosition` for the owner. The inflation lasts until the leader's recorded sales consume it. The zero-position full-exit fallback does not trigger meanwhile.
- Recovery for held tokens is `withdraw`. Later exits of that token stay undersized.

**Likelihood.** It needs two things together: an out-of-band two-leg shape from the leader's own transaction or a hooked pool (see REVIEW-legs-only-gate.md), and an active gate. Size skips are routine for a fully deployed vault, so a pause is not required. No frequency was measured.

**Plan impact.** The planned exit-only mode (PLAN.md step 2) adds another gate ahead of the band, and the plan keeps exit-only-skipped buys in the position. That would widen this gap. Decide on it before the vault pass.

**Fix direction (not designed or implemented).** Evaluate the band for position-recording purposes before any gate, wherever a pool is configured. Unsupported tokens have no pool to quote, so that case needs its own decision, for example discarding the position when a route is configured again.
