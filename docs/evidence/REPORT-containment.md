# Containment pass: option A for finding F1

> **Curated copy.** This is an internal record. **Nothing here is an audit, and the code is not audited.** Where a record says "independent" or "reviewer", it means a separate internal review pass; no outside person or firm took part. The text below is the dated record as written. Nothing was removed.
>
> **Read with care:** Its figures of 670,000 gas delivered at an 800,000 request, and 520,000 at 650,000, are **wrong**: the vault receives about 612,700 and 465,000. Its limit of 8 bases, and any statement that 8 is safe, is **superseded**: the limit is now 4. See also the correction block it carries.

2026-11-30. Built and tested locally and on forks. **Not deployed.** No git, deploys or live transactions.

> **Correction, added 2026-12-01 after REPORT-final-review.md.** The body is kept as written. These statements in it are wrong:
> - **"At 8 bases a sweep of deliveries never reverts as a whole"** (F3 "fixed") and that 8 bases are safe: the extra bases in those tests held nothing. With 8 all holding, a whole callback can revert. **The limit is now 4.**
> - The "8 bases" gas rows were measured with one holding base. The contained figure holds with 4 all holding (403,000). **Two attempts needing "472,000" is not an upper bound.**
> - **"40 times lets the whole holding sell in one sale"** holds only up to a fee of about 2.7 percent; the script now refuses fees above 1 percent.
> - **`check()` did not compare three limit fields** then, whatever this report implies about it. It compares all of them now.
> - **"The fork tests used only the two public RPC addresses from `.env`" is wrong.** Forge loads the project's whole `.env` by itself, so every Forge run from the repository root had all of it, the deployer key included, in its process. See REPORT-final-review.md.

## Verdict

- **I agreed with option A, and it is built.**
- **The vault is 24,073 bytes: 503 under the limit** (the pass added 210).
- **F4 fits: it costs 158 bytes.**
- **Exit gas with your deployed test tokens** at tick spacing 1,000: the heaviest contained exit found **needs 403,000 of 520,000**.
- **The containment is stronger than I told you before.** At the deployed exit tolerance, the gas bound holds whatever the liquidity or price.
- **F1 is not fixed.** It remains on ordinary pools.
- **No independent review of this pass.**
- **Mutation, completed in a follow-up: all 36 killed.** One survivor was closed with a new test.
- **On-chain enforcement (section 8): I recommend it.** It costs 42 bytes (461 would stay free). **It is not built;** `src/` is unchanged.

## 1. Evaluation (done before any change to `src/`)

### Option B does not fit

Prototypes on top of the F3 and F5 fixes (682 bytes free). Only compile and size were checked, with no tests, well inside the time box. Patch: `script/review/containment/protoB_patch.py`.

| Prototype | Bytes added | Margin |
|---|---|---|
| B: read the tick bitmap, limit short of the second boundary, using `TickMath` | +2,310 | **1,628 over** |
| B, leaner: linear price estimate instead of `TickMath` | +1,801 | **1,119 over** |
| Variant without the bitmap: each walk shorter than one tick spacing | +347 | 335 free |

Neither B was hand-optimised. I do not expect optimising to recover over 1,100 bytes (judgement, not tested). B would need its search in a separate linked contract or a restructured vault, which is a larger change.

**The variant fits, and I rejected it.** It bounds gas on any pool, but it costs every **clean** ordinary pool: at spacing 60, one sale falls from about 4.9 percent of the reserve to about 0.3 percent. A normal final exit would strand most of its holding, to protect against the attacked case. In your pool it changes nothing.

### Downsides of dropping the carried amount

You asked what you might be missing:
1. **It does nothing once the tracked position is zero** (after a full exit or a reset). The next sale asks for the whole holding anyway. On an ordinary pool that can stay stuck.
2. **It discards the carry after any capacity failure,** including a harmless one such as a delivery with too little gas. The vault then stays over its share until the leader is fully out.
3. **It clears amounts carried from earlier partial fills too.** That is needed to unblock, but one more sale is lost first.
4. **`exitBacklog` reads zero while the vault is still over-holding.** The `CapacityExceeded` skip is the only signal.
5. **In your own pool it helps with nothing.** There it can only ever remove catch-up. Its value is on ordinary pools, where it removes the lasting block that the fix pass added.
6. "Gas failure" is judged by a rule: the swap used at least 75 percent of its gas, or was not attempted. An out-of-gas that looked like a plain failure would still be carried. I did not see one.

I kept it, because of point 5's second half.

**A caution on F4 given with the evaluation:** it stops accidental dust, not a deliberate attacker (shown below).

## 2. What changed

| Item | Change | Bytes |
|---|---|---|
| F3 | A ninth base reverts with `TooManyBases`. Removed bases count; an existing base can still be reconfigured. | 23 |
| F5 | The backlog write cannot underflow. | 17 |
| Drop | After `CapacityExceeded`, `exitBacklog` for that base and token is set to zero. | 14 |
| F4 | A banded buy is judged only if the **base side of the pool's active virtual reserve is at least `perTradeCap`**. Replaces the empty-pool check. | **158** |

Bytes were measured by leaving each change out; they do not add exactly to 210. `MoochWatcher.sol` changed in comments only (checked by comparing its non-comment lines).

**F4 limits, both tested:**
- **A narrow range passes it with under 1 percent of the threshold in real capital**, because virtual reserve counts concentration.
- **A very large `perTradeCap`**, used to switch the cap off, leaves every banded buy untracked and skipped.

**False comments corrected:** "asking for more never sells less" (two places); the reset's "never holds more"; "an exit is never all-or-nothing"; the retry (same base only, dropped after a gas failure); `ExitResidual` (same base, not after `removeToken`); the base limit; the empty-pool rule; the gas notes in both contracts. One more that the review did not list: a full exit "sells everything that remains" now says it **asks** for everything.

### Deploy script

`vault()` refuses before deploying, and `check()` and `bind()` fail, unless:
- tick spacing is **exactly 1,000**;
- `maxOpenExposure` is set;
- the base-side virtual reserve is **at least 40 times** the largest holding (exposure cap, or a lower per-token cap), at the spot and past each boundary within about 10 percent below it;
- the exit tolerance clears the pool fee, and its price limit is **less than one tick spacing** away.

The 8-base limit is enforced by the vault itself. **The script checks the state at that moment only. The vault enforces none of these pool rules.**

- The check is a pure function with 12 tests on real v4 pools, including its storage slot, both token orderings and prices far from 1.
- The live script's reader over RPC was checked once, **read only**, against your existing spacing-60 pool. It matched a direct read at both initialized ticks, and the refusal fired.
- **`vault()` and `check()` were not run end to end.** The required pool does not exist yet.
- **The script does not create pools.**
- `.env.example` now says spacing 1,000. **I did not edit `.env`, which still says 60.**
- The existing spacing-60 pool also holds only about 20 times the cap. The new pool needs **at least 2 SBB of base-side virtual reserve** at the 0.05 cap.

## 3. The containment, tested

It is two separate protections.

| Protection | Rests on | What it gives |
|---|---|---|
| **Gas bound** | Spacing 1,000 and exit slippage at most about 5.1 percent at a 0.3 percent fee | The price limit is at most about 964 ticks away, so **one attempt cannot cross more than one initialized tick**, whatever the liquidity or price |
| **One-sale completion** | Own liquidity at least 40 times the cap | The whole holding walks about 500 ticks and sells in one attempt |

- **Gas bound:** fuzzed for **5,000 runs** with holdings of 1 to 20 percent of the reserve, 0 to 100 percent of own liquidity left, added third-party ranges, any spot within 5,000 ticks and both orderings. **No exit ran out of gas** or walked a full spacing. In a recorded 1,000-run sample, 992 traded (268 the whole holding), 60 took two attempts, 706 ended across a boundary and 8 stopped at the price guard.
- **Completion:** fuzzed for **3,000 runs** with added third-party liquidity, the token price from 25 percent down to doubled, exit slippage 5 or 10 percent: the whole holding always sold in one attempt. A walk of **495 ticks** matches the arithmetic. A 0.05 percent fee pool was also tested.
- **Where completion ends:** the token at about **3.9 times** its buy price. That is computed; **tested only to double.** Beyond it an exit can fill in part, still within the gas bound.
- **Where the gas bound ends:** you widen the exit slippage beyond about 5.1 percent **and** the holding is no longer small against the pool. The vault allows up to 10 percent.

**Corrections to my review:** I said exit slippage "must stay at or below 5.1 percent" for spacing 1,000 to work, and quoted about 50,000 spare. The 40 times rule also bounds the walk by itself, and the 50,000 case (two attempts with a holding of 20 percent of the reserve) lies outside the one-sale rule.

## 4. Exit gas on a Base Sepolia fork, your deployed tokens

`test/fork/MoochContainmentGasFork.t.sol`. **Real contracts:** SBB (base, `0x5E0D…697d`) and SBA (token, `0x7c0b…da03`), the Base Sepolia PoolManager, and the callback proxy's address. **Created on the fork:** the spacing-1,000 pool, own liquidity at **exactly 40 times** the cap, the vault, and third-party dust on every boundary. The deploy check accepts this pool.

A forwarder at the proxy's address calls the vault with an exact allowance. "Used" is measured inside that call; "needs" is the smallest allowance that still sells, in steps of 1,000. Attempts are counted in separate single-delivery tests.

| Case | Attempts | Used at 520,000 | **Needs** | Spare |
|---|---|---|---|---|
| Contained: no boundary on the walk | 1 | 197,730 | 346,000 | 174,000 |
| Contained: crossing a boundary | 1 | 250,138 | 398,000 | 122,000 |
| **Contained, heaviest found:** 8 bases, leader floor, low-ETH signal, crossing | 1 | 303,040 | **403,000** | **117,000** |
| Holding too large for one sale: two attempts, 1 base | 2 | 411,126 | 467,000 | 53,000 |
| Same, 8 bases and every feature | 2 | 464,028 | **472,000** | **48,000** |

- All contained cases sold the whole holding. The two-attempt cases sold 25 percent.
- The last two rows are what remains if the holding outgrows one sale while the gas bound still holds. They are the largest figures measured here.
- **Only one token ordering exists** for the deployed pair. The other ordering was measured with mock tokens in the review.
- This is a fork, not the live chain. The figures depend on the proxy still delivering 520,000.

### A measurement correction

**Foundry 1.9.0 runs each call as its own transaction by default** ("isolation"). All my earlier gas figures were taken that way.
- Earlier **"needs" figures stand.** They match the forwarder method.
- Earlier **"used" figures were too high** where measured the same way, by about 33,000 in this test, because they included per-call transaction cost. That errs on the safe side.
- With isolation **off**, the buys and the exit share one transaction, and figures come out **20,000 to 53,000 too low**. The gas test pins isolation on, and I checked that the environment cannot override it.

## 5. Tests

**Final full suite, run once on the final tree: 502 passed, 0 failed, 0 skipped,** fork tests included. Vault invariants: 640 x 500, 320,000 calls, 0 reverts, 494 s (496 s wall for the suite), `--fuzz-seed 1`. The source, test and script files, `foundry.toml`, `.env.example` and `README.md` were unchanged during the run. Compared with 442 before: 31 review regression, 7 containment, 12 deploy guard and 10 fork gas tests added. The fork tests used only the two public RPC addresses from `.env`, on local forks.

**One test was added after that run** (the mutation follow-up, section 6). I ran its file, `MoochDeployGuard.t.sol`: 13 of 13 pass. **I did not rerun the full suite.** No source or script file has changed since the run.

**The review's reproductions** are in `test/MoochReviewRegression.t.sol`:

| Finding | Asserts |
|---|---|
| F1 | **Limit:** dust ticks still stop a large exit; at a zero position it stays unsold until `withdraw`; a reset turns a fitting sale into a failing one. **Fixed part:** a later small sale sells exactly its share, with dust or ordinary LP ranges; an earlier carry is dropped after one failed sale |
| Drop | Both capacity paths drop the carry: a swap never attempted, and a failed second attempt (with a control) |
| F2 | **Limit:** asking for more sells less; a reset can leave more held |
| F3 | **Fixed:** the ninth base is refused; at 8 bases a sweep of deliveries never reverts as a whole |
| F4 | **Fixed:** dust no longer classifies; the threshold is exact at prices far from 1, both orderings. **Limit:** the narrow range; the very large cap |
| F5 | **Fixed** (simulated token) |
| V1, I1 | **Limit** |

I2 and I3 were only reasoned and have no tests. The old-code controls need the pre-change source, so they stay with the saved review files.

**Invariants:** the independent model now includes the thin-pool rule and the dropped carry.
- **Both old rules, planted back in scratch copies, were caught** (shrunk to 2 and 5 steps).
- **Reach** (a recorded campaign on the same vault and handler): 4,175 exits attempted, 127 partial, **120 out of gas (106 sequences), 35 of them with a carry to drop**, 3,694 buys too thin to judge.

## 6. Mutation (changed lines only): all 36 killed

It ran in two parts. The first was stopped on your instruction after 15 mutants. The follow-up ran the other 21.

### First part: 15 ran, all killed

Each ran against the local suite as it then was (no fork, no invariant).

| Mutant | What it breaks | Killed by (first test named) |
|---|---|---|
| C01 | The base cap is removed | `F3_fixed_aNinthBaseIsRefused` |
| C02 | The cap is one too high | `F3_fixed_aNinthBaseIsRefused` |
| C03 | The cap is one too low | `F3_fixed_aNinthBaseIsRefused` and others |
| C04 | The cap blocks reconfiguring an existing base | `F3_fixed_aNinthBaseIsRefused` |
| D01 | The carry is never dropped | `drop_aCapacityFailureOnTheRetryDropsTheCarry` and others |
| D02 | The F5 clamp is removed | `F5_fixed_aSurchargeOnTheSender...` |
| D03 | The carry is always dropped | `H1_fixed_control_aLargeTrim...` and others |
| D04 | The capacity flag is not passed up | `drop_aCapacityFailureOnTheRetryDropsTheCarry` and others |
| D05 | "Nothing fits" counts as out of gas | `depth_aLeaderFloorAboveTheSpot...` and others |
| D06 | A guard trip also drops the carry | `depth_nothingWithinTheFloor...` |
| T01 | No thin-pool threshold | `L1_fixed_aPhantomCannotEnter...` and others |
| T02 | Only an empty pool is refused (the old rule) | `F4_fixed_dustLiquidityNoLongerClassifies` and others |
| T03 | A pool exactly at the threshold is refused | `F4_threshold_token0_priceHigh` and others |
| T04 | The wrong side of the reserve | `F4_threshold_token0_priceHigh` and others |
| T05 | Raw liquidity instead of the reserve | `F4_threshold_token0_priceHigh` and others |

### Follow-up: the other 21

Each ran against only the tests that exercise its lines, in a scratch copy holding that one test file. Each unmutated copy passed first.

| Mutants | Tests run | Result |
|---|---|---|
| T06 to T08 (thin-pool threshold) | The 9 `F4` tests in `MoochReviewRegression.t.sol` | 3 of 3 killed |
| G01 to G18 (deploy-script pool check) | `MoochDeployGuard.t.sol` (12 tests) | 17 killed; **G07 survived** |

**G07** removes the one-tick margin on the slippage walk check (`walk + 1 >= spacing` becomes `walk >= spacing`).
- **Not equivalent:** the two differ when the computed walk is exactly 999, and no test landed there. So I closed it with a test, not a proof.
- **The margin is caution, not need.** The computed walk is already rounded up, so by my reading 999 would still be under one spacing.
- **New test** `test_guard_theFloorWalkKeepsOneTickOfMargin` pins the rule as written: 999 refused, 998 accepted (the pool fee moves the walk finely enough to hit both). Rerun against G07: **killed.**

After both parts, the real `src/` and deploy script were unchanged. Raw results: `mutation-containment.jsonl` (first part) and `mutation-containment-focused.jsonl` (follow-up, with the G07 rerun appended). Scripts: `script/mutate_containment.py` and `script/mutate_containment_focused.py`.

## 7. Documents

- **REPORT-fix-pass.md:** README caveats rewritten, and a correction notice for the wrong statements elsewhere in it. The body is otherwise unchanged.
- **PLAN.md:** matches the review and this pass; bounded tick crossing is the first roadmap item.
- **README.md:** two edits. It claimed an exit "always completes and a price gap can never trap you", which is false; that is replaced. The F1 limit, both protections and the roadmap fix are added to the caveats. **The rest still describes the previous deployment** and has other stale text, left for the planned rewrite.

## 8. Should the vault enforce containment itself?

Evaluation only. **`src/` is unchanged;** every design was tried in scratch copies.

**Today only the deploy script enforces it.** After deployment the owner can raise exit slippage to 10 percent or register a pool at any spacing. **`check()` would not notice an added pool or base:** it reads only the one pool and base named in `.env`.

### What the two rules have to be

- There is no `configurePool`. `configureToken` is the only way to register a pool, so the spacing rule goes there.
- The limits setter covers the constructor, `configureBase` and `setLimits`. **It cannot bound the walk alone,** because it does not know a pool's fee. With the vault's rounding:

| Question | Answer |
|---|---|
| Largest exit-slippage cap safe at **any** fee | **488 bps**, below the default of 500 |
| Smallest pool fee that makes a **500** cap safe | **1,190** (0.119 percent) |
| Largest safe slippage at a 0.3 percent fee | 517 bps |

- A fee checked at registration stays true: v4 refuses a dynamic fee on a hookless pool.
- **The cap also limits the buy tolerance to the same value,** because the exit tolerance may not be tighter than the buy tolerance. Today buys can be set to 10 percent.

### Bytes (503 free today)

| Design | Internal constants: added (free) | Public getters: added (free) |
|---|---|---|
| Spacing at least 1,000, nothing else | +24 (479) | +60 (443) |
| Spacing + 488 cap | +24 (479) | +100 (403) |
| **Spacing + 500 cap + minimum fee** | **+42 (461)** | +158 (345) |
| Same, with the test override below | +42 (461) | +158 (345) |
| Alternative: spacing + hold each sale's limit within 1,000 ticks **inside the swap path** | +56 (447) | +92 (411) |

A cap without the spacing rule gives no gas bound: at spacing 60, a walk under 1,000 ticks still passes many boundaries.

### Tested in scratch

- **Recommended rules:** refused at spacing 999 and 60, fee 1,189, and slippage 501 on `setLimits`, `configureBase` and the constructor; accepted at 1,000, 1,190 and 500. At the worst corner (fee 1,190, slippage 500, both orderings) the sale ran **at least 990 ticks and stayed under 1,000.**
- **In-swap alternative:** at fee 100 and slippage 1,000 it ran at least 990 and stayed under 1,000; at the deployed setting it never acts (about 964 ticks).
- **2,000 fuzz runs each:** no permitted setting reached 1,000 ticks. Many fuzzed settings sell nothing (tolerance under the fee), so **the corner tests are the stronger evidence.**
- Not run against either: the invariant suite, the fork tests, mutation.

### What the guarantee is, and is not

- **It is:** every exit attempt crosses **at most one initialized tick,** whatever the owner configures later and whatever the liquidity or price. With at most 8 bases already enforced, this removes the route to F1.
- **It is not "every exit fits in 520,000."** That rests on measurement: the heaviest case needed 472,000 with your test tokens. A costlier token could still not fit.
- **It does not cover** completing in one sale (the 40 times depth rule changes with price and liquidity; I did not try enforcing it), F2, or buys, which carry no price limit.

### The restriction

- **This deployment could never trade a standard-tier pool** (spacing 1, 10, 60 or 200). That includes deep ones where a small holding would walk only a few ticks and be safe.
- Buy tolerance would be capped at 5 percent.
- It blocks no roadmap work: the vault is immutable, so bounded tick crossing needs a new deployment anyway.

### The test cost, which matters more than the bytes

- **Unchanged tests against the rules: only 86 of 450 local tests pass** (the 84 watcher tests and 2 others). The spacing rule alone gives the same result, because the shared fixtures use spacing 60.
- **With one overridable function that a test-only subclass switches off: 450 of 450 pass.** It took 16 changed construction lines in 5 files and no extra bytes. The invariant and fork tests were not run.
- **The trade:** most tests would then exercise the subclass, so the real vault's rules need their own tests. The scratch tests are a start.
- `MoochFork.t.sol` (9 tests) builds the **real** vault through the deploy script on pools at spacing 200 and 60. Those would be refused, so it needs new pools or its own override (from reading the code; not run).

### Recommendation: enforce it on-chain

**Spacing at least 1,000 and fee at least 1,190 in `configureToken`, exit slippage at most 500 in the limits setter, internal constants, with the test override.**

1. **The bytes are small:** 42, leaving 461.
2. **No later setting can bring F1 back.** As a written rule it depends on the owner remembering it, and `check()` cannot see an added pool or base.
3. **Nothing supported is lost.** The contained pool is already the only supported setup. Your demo setting (spacing 1,000, fee 0.3 percent, slippage 5) behaves the same.
4. **The checks sit in setup functions; the exit path is untouched.** That is why I prefer them to the in-swap alternative, which costs more, changes the exit path, and lets a wider slippage setting be accepted but silently do nothing past about 5.1 percent.
5. **It has to go into this deployment:** the vault is immutable and you plan one redeploy.

**The case against:** third parties cannot change any of these settings, so enforcement protects you only from your own later change. If you want this version usable on deep ordinary pools at your own risk, keep the written rule.

**Condition:** do it only if there is time, before the redeploy, to rerun the full suite with invariants, mutate the new lines, update the fork tests and include the change in the independent review. **If not, keep the written rule** and add to the owner checklist: register no other token or base, and never raise exit slippage above 5 percent.

## Not done, and not verified

- **No independent or adversarial review of this pass.** The vault changes are small; the deploy check is new code.
- The full suite has not been rerun since the G07 test was added.
- On-chain enforcement is not built. It was tried only in scratch copies.
- The spacing-1,000 pool does not exist on-chain. The deploy and check steps have not run against it.
- The soak driver does not know the new behaviour.
- Debt blocking delivery is still only modelled. No symbolic checks.

## Next

It is November 30, with submission on December 5.
0. **Decide on on-chain enforcement** (section 8). It has to come before the review and the redeploy.
1. **Create and seed the pool** between SBB and SBA at spacing 1,000, with at least 2 SBB of base-side virtual reserve (more is better), covering well beyond 10 percent below the price.
2. Set `LOCAL_POOL_TICK_SPACING=1000` in `.env`.
3. A review of this pass, then the soak driver, the redeploy, live proofs, a short soak, the README and the frontend.

**Do not widen the exit slippage above 5 percent** on this deployment.
