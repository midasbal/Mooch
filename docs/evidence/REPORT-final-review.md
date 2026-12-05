# Final pre-redeploy gate

> **Curated copy.** This is an internal record. **Nothing here is an audit, and the code is not audited.** Where a record says "independent" or "reviewer", it means a separate internal review pass; no outside person or firm took part. The text below is the dated record as written. Nothing was removed.
>
> **Read with care:** Its figures of 670,000 gas delivered at an 800,000 request, and 520,000 at 650,000, are **wrong**: the vault receives about 612,700 and 465,000. Everything below its update section describes the code before the last fix pass.

2026-12-01. No git, deploys or live transactions. **After Part 1, nothing in `src/`, `test/` or `script/` changed;** review fixes were tried only in scratch copies.

## Update, 2026-12-01: the fix pass

No git, deploys or live transactions. I did not edit `.env`. **Everything below this section describes the code before the fix pass.**

### Results

- **All four findings are addressed.** For F2 the rule is unchanged, and **I documented a wider risk than your wording described** (below).
- **Final vault: 24,116 bytes, 460 free.** The base limit cost 0 bytes. `MoochWatcher`: 8,328 bytes.
- **Full suite, run once on the final tree: 534 passed, 0 failed, 0 skipped.** Invariants: 640 x 500, 320,000 calls, 0 reverts, 415 s (971 s wall with a fresh compile), `--fuzz-seed 1`. No RPC errors. `src`, `test`, `script`, `foundry.toml`, `README.md` and `.env.example` were unchanged during the run and equal the real tree (41 files). Compared with 522: 4 regression, 6 deploy guard and 2 fork gas tests more.
- **Focused mutation on the changed code lines: 18 of 18 killed.** Both unmutated copies passed first (7 and 20 tests), and the real files were unchanged. I ran it before the full suite. Two comment-only edits came between them, and the full run covers those.
- **No independent review of this pass.**

| Finding | Done |
|---|---|
| F1 | `MAX_BASES = 4`. It is the vault's only code change; the watcher's are comments only. |
| F2 | Drop rule kept. Both routes are in the vault comments, README, PLAN.md and the caveats in REPORT-fix-pass.md. |
| F3 | The script refuses a fee above 10,000 (1 percent). 10,000 is accepted; 10,001 and 30,000 are refused. |
| F4 | `check()` compares the whole `limits()` answer with the encoding of `defaultLimits()`, so no field can be left out, and requires `MAX_SLIPPAGE_BPS() == 500`. Its comment lists what is checked and what is not. |
| Callback gas | The script's default is 800,000. `.env.example` has it as a commented line. `.env` did not set `CALLBACK_GAS`, so the default applies. |
| False claims | Corrected in code comments, test comments, README, PLAN.md and the fix-pass caveats. The older reports keep their text and have a correction note at the top. |

### F1: tests of the real worst case

- **The old test is replaced.** It added empty bases. The new tests use the real vault with **4 bases, all holding the token,** the leader floor on, the low-ETH signal firing, the largest v4 protocol fee, and a first sale.
- **They check that this is the worst case:** the sale takes two attempts and reports all 4 bases.
- **Sweeps** (steps of 250, both token orderings, one and two attempts): no delivery reverts as a whole, and the smallest that trades is within 520,000.
- **They can fail:** in scratch copies, a retry reserve of 95,000 made both two-attempt sweeps fail, and so did a limit of 8 with all 8 holding. **The one-attempt sweeps passed under both plants,** so they do not detect this fault.
- **The limit's value is pinned by one test** (a fifth base is refused). It alone killed the mutants that set 5 or 8; the sweeps always add exactly 4.
- **Margin:** about 31,000 of the retry reserve, from the review's measurement below. I did not remeasure it.

Gas on a Base Sepolia fork with SBB and SBA, 4 bases all holding in the all-feature rows:

| Case | Gas the vault needs |
|---|---|
| Demo exit, no boundary, 1 base | 346,000 |
| Demo exit, one boundary, 1 base | 398,000 |
| **Contained, every exit feature, 4 bases** (heaviest found) | **403,000** (sweep from 300,000 to 520,000: no whole revert) |
| Two attempts (outside the depth rule), 1 base | 467,000 |
| Two attempts, every exit feature, 4 bases | 472,000 (sweep from 380,000 to 600,000: no whole revert) |

These are not upper bounds. At the new default, about 670,000 reaches the vault.

### F2: your wording was not accurate, so I changed it

You asked me to say the drop "only arises when a holding is too large for one sale, which the 40x depth rule prevents". **That holds for one route only.**

| Route | Needs a holding too large for one sale? |
|---|---|
| 1. Added liquidity forces a second attempt that does not fit the gas | **Yes.** The depth rule prevents it while it holds. |
| 2. One added dust position puts one initialized tick on the path (about 50,000 more gas) | **No. It works under the depth rule,** for a token whose exit has less than that to spare. |

- **Measured** (`script/review/final-review/verify/F2Claim.t.sol`, local): real vault, spacing 1,000, 0.3 percent fee, holding 1/40 of the reserve, **520,000 delivered,** a mock token with extra gas per transfer. A one-attempt exit fit without the dust position and not with it from 150,000 to 160,000 extra (token0) and from 115,000 to 165,000 (token1), in steps of 5,000.
- **The whole chain** (token1, 120,000 extra): with an amount carried, the exit without the dust position sold it with its share. With the position it reported `CapacityExceeded` and the carry became zero.
- **I did not repeat this at 670,000.** A larger budget should move the affected range to costlier tokens, not remove it.
- **Your test tokens:** the heaviest contained exit, boundary included, needs 403,000. That leaves 117,000 at 520,000 and 267,000 at 670,000.
- **What to do:** measure each token's exit **with a third-party boundary on its path** before allowing it. PLAN.md's gas probe now says so.
- This also makes three statements below wrong (see the table at the end of this section). The recommendation to keep the drop stands: the comparison below is about a standing position, whichever route it uses.

### F3 and F4: limits of the evidence

- **The 40 times rule now has its fee condition** wherever it is claimed. It lasts until the token rises from its buy price to about **3.9 times at a 0.3 percent fee, or 2.9 times at 1 percent** (computed).
- **Fork tests:** the contained pool they create moved from a 1.2 to a 1 percent fee, since the script now refuses 1.2. The live 1.2 percent pool is still used for its price, and the vault still refuses it for its spacing.
- **`check()` tests** run the script's own limits check against a real vault deployed locally, with the RPC call replaced: each of the 12 limit fields changed is refused, as are a cap of 499, 501 or 1,000 and an unreadable answer. **The RPC path and `vault()` / `check()` end to end have still not run.**
- **`check()` still does not check** other bases, tokens or pools, bands, the enabled and exit-only switches, ETH thresholds, pending owners, `VERSION` or the bytecode.
- **One new test calls the live environment reader** (`test_guard_theLiveStepsUseThatDefault`), the only way I tested that the live steps use the default. It reads `PRIVATE_KEY`, but **first overwrites it with the number 1** in the test process, so the real value is never read by it and nothing prints it. If you do not want any test to touch that name, delete the test; only the check on that one line is lost.

### Correction: what Forge loads from `.env`

**I told you, here and in earlier reports, that test runs loaded only the two public RPC addresses from `.env`. That was wrong.** Forge loads the whole `.env` from the project root by itself (I confirmed this with a dummy file in a scratch folder). **So every Forge build or test I ran from the repository root had your whole `.env`, the deployer key included, in its process.** I found no key in the output I checked, and the tests send no transactions. In this pass, every Forge run after that check was from a scratch copy **with no `.env`,** with only the two RPC addresses passed in for fork tests; the session log shows no Forge run in this pass before it. **Running `forge` in the repository yourself loads `.env` the same way.**

### Earlier statements below that are also wrong

| Statement below | Truth |
|---|---|
| "F1 and F2 both need a holding too large for one sale" | F2's second route does not |
| F2 "needs a holding far beyond the depth rule" and a costly token | A costly enough token and one dust position suffice |
| F2 "only matters once the depth rule has lapsed" | The same |
| The fork tests used only the two public RPC addresses from `.env` | The whole file was loaded |

### Before the redeploy

1. **Set `LOCAL_POOL_TICK_SPACING=1000` in `.env`** (it was 60 when last checked). Leave `CALLBACK_GAS` unset or set it to 800000.
2. **Create and seed the pool** at a fee of at most 1 percent, then run `vault()` and `check()` against it.
3. **Keep the depth rule true in operation,** and measure any new token's exit with a third-party boundary on its path.
4. **No one has independently reviewed this pass.** Its vault code change is one constant; the script changes are covered by the tests and mutants above.

---

## Verdict (before the fix pass)

- **Do not redeploy yet. Take one fix first:** lower `MAX_BASES` from 8 to 4. **It costs 0 bytes.** With 8 bases, a whole callback can revert (F1). My earlier statement that 8 is safe was wrong. A one-base deployment cannot reach this.
- **No Critical or High finding.** The reviewer found **no way to configure a pool or setting outside containment** after deployment, and no route for the test override into production.
- **One design choice for you (F2):** keep dropping the carried amount, or halve it.
- **Two Low findings are in the deploy script only (F3, F4).**
- **Final vault: 24,116 bytes, 460 free.**
- **Full suite: 522 passed, 0 failed, 0 skipped,** with the invariant campaign on the real vault and all fork tests. A passing suite does not contradict the findings: none of its tests covers them.

| ID | Severity | Finding | Source | New in these changes? |
|---|---|---|---|---|
| F1 | Medium | With 8 bases all holding a token, the whole callback can revert | Reviewer | The mechanism is older; the "8 is safe" cap is new |
| F2 | Medium | A third party can make the vault discard an earlier carried amount | Reviewer | Yes |
| F3 | Low | The script accepts high-fee pools where 40 times depth is not enough for one sale | Reviewer | Yes |
| F4 | Low | `check()` compares fewer limits than its comment says | Reviewer | The comment is new |

**F1 and F2 both need a holding too large for one sale,** which means the 40 times depth rule is not being met. Under that rule, third-party liquidity could not force a second swap attempt in my 3,000-run fuzz, even with the reviewer's heavier token. **The vault does not enforce the depth rule.** It can lapse if you raise caps, remove your liquidity, or the token price rises to about 3.9 times the buy price.

## Part 1: the two known fixes

| Fix | Result | Bytes added (free) |
|---|---|---|
| `MAX_SLIPPAGE_BPS` misstated the cap | It now **is** the cap: public value **500**, applied to exit, buy and per-token slippage. The old internal constant is gone. | getter alone, written the plain way: +24 (437) |
| A per-token tolerance over the cap did nothing | **Rejected** by the setter | +0 on top |
| **Both, as built** | | **+1 (460 free)**, 24,116 bytes |

- **How it got to 1 byte:** I removed the separate buy-tolerance comparison. The buy tolerance may not exceed the exit one, so an over-cap buy is still refused, with the same error. The comment gives that reasoning, and tests cover it.
- **One no-op remains.** A per-token value **between the base buy tolerance and 500** is accepted and does nothing, because the tighter value wins. It is now stated in the code comments and tested.
- **The test override** keeps the old 1,000 bound in a separate internal constant that the real vault never uses.
- **Deploy script:** it now also refuses a per-token value over 500, so it still agrees with the vault. This is the only script change.
- **Invariant suite:** its random per-token range went up to 519, which the real vault now refuses. It is now 20 to 500.
- **Tests:** on the real vault, the getter's value is accepted and one more is refused, for all three fields, on the constructor, `configureBase` and `setLimits`; per-token 501 and 1,000 are refused and 500 accepted on all three; the remaining no-op is shown. **Local run: 470 passed, 0 failed,** including the invariant campaign.

## Part 2: method

- **Reviewer:** a separate internal review pass with its own copy of the final code and the code the fix-pass reviewer saw. It had no notes, reports or plan. I also withheld the two test files named after earlier findings, and the fork tests could only be read.
- **Independence limits:** code comments and the remaining tests carry my claims. Staying inside its folder was an instruction, not a technical barrier.
- **Integrity:** afterwards the real repo and notes matched their hashes, and its source and script matched the real ones.
- **Confirmation:** its **14 tests passed on my own clean copy.** I read each one, then ran the checks below.
- **Saved:** `script/review/final-review/` (kept out of the suite). From those saved copies, **18 local and 3 real-stack fork tests pass** with the same figures; `README.txt` there explains how to rerun them and the prototypes.

---

## F1. Medium: with 8 bases, the whole callback can revert

**What happens.** After a second exit attempt succeeds, the work left (accounting, then one `ExitResidual` per holding base) does not fit in the 130,000 kept back for it. The whole callback reverts: nothing is sold or recorded, `processed` stays unset, and the leader position is not lowered.

**Reproduced** (`review/F1_EightBasesWholeRevert.t.sol`): reverts at exactly 520,000 with mock tokens plus a v4 protocol fee, or without the fee with a somewhat heavier token, in both token orderings. A control at 7 bases never reverts.

**My check on the real stack** (`verify/F1Fork.t.sol`: Base Sepolia fork, real PoolManager, your SBB and SBA, 8 bases **all holding** SBA):

| Case | Whole-callback reverts | Smallest delivery that sells |
|---|---|---|
| Two attempts, 8 bases | **at 471,750 to 476,000 delivered** | 476,250 |
| Two attempts, 6 bases | none (440,000 to 540,000) | 471,750 |
| Contained, one attempt, 8 bases | none (300,000 to 520,000) | **402,750** |

On the real tokens as they are, with no protocol fee, **520,000 itself trades.** The reverting range moves onto 520,000 with a protocol fee or a costlier token, as the reviewer showed.

**Margin of the 130,000 retry reserve** (my measurement: the reserve made adjustable in a scratch copy, protocol fee on, first sale, every holding base reported):

| Bases | Margin, both token orderings |
|---|---|
| 2 | about 49,000 or more |
| **4** | **about 31,000** |
| 6 | about 13,500 |
| 7 | about 4,500 |
| **8** | **short by about 4,500** |

About 9,000 per base. The work after the swap calls no token, so a costlier token moves where the reverting range falls but should not change this margin.

**Needs:** 8 bases configured (7 has little margin), the token held against them, a sale that takes two attempts and takes the position to zero, and the first sale against that base. Only the owner can add bases.

**Why I missed it.** My sweep of "8 bases, 4,966 deliveries, no whole revert", and the test `F3_fixed_eightBasesNeverRevertAsAWhole`, **added seven bases that held nothing,** so only one residual was reported. That test still passes while its name claims something false. My "heaviest" fork case had the same gap; its contained figure holds up (402,750 with all eight holding).

**Fix: `MAX_BASES = 4`.** **0 bytes** (24,116). In my scratch run, **exactly three tests fail,** the three that expect 8; update them to 4 and give every base a holding. The comments on `RETRY_GAS_RESERVE`, `MAX_BASES` and the gas cap, which say 8 fits, are false and need correcting too. **6 also passed, but leaves only about 13,500.** The alternative, raising the retry reserve, costs the one-base two-attempt case (the reviewer measured 489,500 needed, and no trade with a protocol fee).

## F2. Medium: a third party can make the vault discard a carried amount

**Reproduced** (`review/F2_...`, with a control): with about 11 of 15 TOK carried, a third party adds one out-of-range position. The next exit takes two attempts, runs out of gas, and the carry becomes zero. The third party then withdraws its deposit in full. Later sales ask only for their plain share, and no `ExitResidual` appears while the position is above zero.

**Needs:** a holding **far beyond the depth rule** (15 percent of the reserve; the rule keeps it at 2.5), **and** a token costly enough that one attempt fits and two do not (the reviewer used 30,000 extra per transfer).

**My check of the precondition** (`verify/F2Depth.t.sol`, 3,000 runs: that heavier token, 2.5 percent holding, up to 6 added ranges of up to 30 times the pool's liquidity, both orderings): **always one attempt, whole holding sold.**

**Is the drop still worth having?** The ordinary-pool problem it was added for can no longer be configured. So I reran the reviewer's setup with the **third party's position left in place**, over 8 later sales (`prototype/F2Tradeoff.t.sol`):

| Rule after a gas failure | Sales that traded | Holding sold |
|---|---|---|
| Always carry (before these changes) | **0 of 8** | 0 percent |
| Drop (current) | 7 of 8 | 30 percent |
| Halve the earlier carry | 7 of 8 | 55 percent |

**Yes: going back to "always carry" would let the same attacker block every exit** while the position stays.

**Options:**
- **Keep the drop and document it** (0 bytes). Already tested and mutation-tested.
- **Halve:** `outOfGas ? owed >> 1 : ...`. **14 bytes smaller** (24,102; 474 free). Better in this one setup. If half still does not fit, each further halving costs another leader sale. It breaks exactly the **four tests that require the drop** (expected). The invariant model would need the new rule, and **I have not run invariants or mutation on it.**

**My recommendation: keep the drop for this deployment** and document F2. It only matters once the depth rule has lapsed, and halving is another change to the exit path that needs its own verification. Take halving if you have time for that.

## F3. Low: the depth rule fails at high fees

**Reproduced** (`review/F3_...`, with a control): the script accepts a 3 percent pool at exactly 40 times depth, but a full exit sells only **89.5 percent** in one sale. At 0.3 percent it sells everything.

**Computed** (constant liquidity, price unchanged): 40 times is enough up to a fee of about **2.7 percent.** Your 0.3 percent is well inside.

**Fix:** script only, 0 vault bytes: refuse a fee above 1 percent (or work out the depth multiple from the fee). Not prototyped. **The README's "40 times lets your whole holding sell in one sale" needs that fee condition.**

## F4. Low: `check()` compares fewer limits than it says

**Confirmed by reading the code, not run** (the live script needs RPC and deployed contracts): `_checkLimits` does not compare **`perTokenMaxSlippageBps`, `rollingWindow` or `perTokenCap`.** So the comment at the containment call, that the vault's limits equal `defaultLimits()`, **is false; I wrote it.** It also never reads `VERSION` or `MAX_SLIPPAGE_BPS()`, so it does not prove the vault has the new rules. The reviewer found no containment gap through this: the vault enforces the slippage cap, and a tighter per-token cap only makes the depth requirement stricter.

**Fix:** script only, 0 vault bytes: compare all the limit fields, require `MAX_SLIPPAGE_BPS() == 500`, and correct the comment. Not prototyped.

---

## Gas notes

- **The watcher's "two attempts need 472,000" is not an upper bound.** With 8 holding bases on your real tokens it is 476,250. The reviewer measured **519,500 of 520,000** with mock tokens, one base and a protocol fee. All of these are two-attempt cases, outside the depth rule.
- **The contained figure holds:** about 403,000.
- **A configuration change worth taking** (reviewer's suggestion, 0 bytes): deploy the watcher with `CALLBACK_GAS=800000`, so the vault receives about 670,000. The watcher accepts 650,000 to 900,000, and `check()` requires it to match. **My check:** at 670,000 the 8-base reverting case trades, and the reviewer's F2 position no longer causes a drop. **It moves the problem rather than removing it,** so it does not replace the F1 fix. The watcher's comment says billing follows gas used; I did not verify that, or the current proxy deductions.

## Corrections to the reviewer

- It said **no project test pins the base cap or the drop rule.** That is wrong for the real repo: its copy lacked `MoochReviewRegression.t.sol`. Lowering the cap fails three tests; halving fails four.

## Checked and found sound (reviewer, mostly by reading and calculation)

- **At most one initialized tick per attempt:** at fee 1,190 and 500 bps the limit is 999.9966 ticks away (1,189 would give 1,000.017); rounding, the leader floor and a protocol fee all shorten it.
- **No configuration bypass:** pools are written only by `configureToken` and limits only by `_setLimits`; removing and re-adding keeps only validated pools; a hookless pool cannot have a dynamic fee.
- **Override:** internal and pure; the script deploys `MoochVault` from `src`; the subclass exists only under `test/utils`.
- **Base-cap counting and the backlog clamp** (F1 is about the cap's value). **Threshold:** token ordering and overflow; its false accepts and rejects are the documented ones. **Script tick reads.** **Watcher:** comments only.
- Apart from F1, no new way to block an exit or revert a callback was found. **This was not exhaustive;** hostile token revert data was not specifically tested.

## Not checked

- The reviewer did not run invariants or fork tests (I ran both below). The live script's RPC paths. Buy-side gas sweeps. Watcher code outside the changes.
- Real tokens other than SBB and SBA. A live protocol-fee state. No symbolic checks.

## My earlier statements this review shows to be wrong

| Statement | Truth |
|---|---|
| 8 bases never revert as a whole (4,966 deliveries); F3 "fixed" | Only with empty extra bases (F1) |
| `MAX_BASES` keeps the work within the retry reserve ("120k with eight") | Short by about 4,500 at 8 |
| Two attempts need at most 472,000 | Not a bound (F1, gas notes) |
| 40 times depth lets the whole holding sell in one sale | Only up to a fee of about 2.7 percent (F3) |
| `check()` makes the vault's limits equal the defaults | Three fields are not compared (F4) |

**The common cause: tests that could not fail.** The same pattern caused my two earlier "never sells less" claims. I have **not** edited the other reports, the plan, the README or the code comments, since you asked me to fix nothing beyond Part 1.

## Full suite

Run **once**, on the final tree (the same tree the reviewer saw): **522 passed, 0 failed, 0 skipped.** Invariants: 640 x 500, 320,000 calls, 0 reverts, 407 s (473 s wall), `--fuzz-seed 1`. No RPC errors. The source, test and script files, `foundry.toml`, `.env.example` and `README.md` were unchanged during the run. The fork tests used only the two public RPC addresses from `.env`. Compared with 520 before: two more rule tests.

**Final size: `MoochVault` 24,116 bytes, 460 free.** `MoochWatcher` 8,328 bytes.

## Before the redeploy (as written before the fix pass; superseded by the list at the top)

It is December 1; submission is December 5.
1. **`MAX_BASES = 4`**, its three tests with a holding on every base, and the false comments. Rerun the suite.
2. **Decide F2** (I would keep the drop).
3. **Script:** cap the fee (F3), complete `check()` (F4).
4. **Deploy settings:** `CALLBACK_GAS=800000`. `.env` still had `LOCAL_POOL_TICK_SPACING=60` when last checked; set it to 1000. I did not edit `.env`.
5. **Create and seed the pool,** then run `vault()` and `check()` against it; neither has run end to end.
6. **Keep the depth rule true in operation:** one base, no cap increase without more depth, your own liquidity covering the price.
