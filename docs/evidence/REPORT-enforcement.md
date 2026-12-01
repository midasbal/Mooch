# Enforcement pass: containment is now on-chain

> **Curated copy.** This is an internal record. **Nothing here is an audit, and the code is not audited.** Where a record says "independent" or "reviewer", it means a separate internal review pass; no outside person or firm took part. The text below is the dated record as written. Nothing was removed.
>
> **Read with care:** Its figures of 670,000 gas delivered at an 800,000 request, and 520,000 at 650,000, are **wrong**: the vault receives about 612,700 and 465,000. Its limit of 8 bases, and any statement that 8 is safe, is **superseded**: the limit is now 4. See also the correction block it carries.

2026-12-01. Built and tested locally and on forks. **Not deployed.** No git, deploys or live transactions.

> **Correction, added 2026-12-01 after REPORT-final-review.md.** The body is kept as written. These statements in it are wrong:
> - **"With at most 8 bases already enforced, this removes the route to F1"** and any claim that 8 bases are safe: with 8 all holding the token, a whole callback could revert. **The limit is now 4.**
> - **"Two attempts need up to 472,000"** is not an upper bound (519,500 with mock tokens and a protocol fee).
> - **"40 times lets the whole holding sell in one sale"** holds only up to a fee of about 2.7 percent; the script now refuses fees above 1 percent.
> - **`check()` did not compare three limit fields** then. It compares all of them now.
> - `MAX_SLIPPAGE_BPS` no longer reads 1,000: it is the enforced 500.
> - **"The fork tests used only the two public RPC addresses from `.env`" is wrong.** Forge loads the project's whole `.env` by itself, so every Forge run from the repository root had all of it, the deployer key included, in its process. See REPORT-final-review.md.

## Verdict

- **Built.** `MoochVault` now refuses pools and slippage settings outside the containment.
- **Vault: 24,115 bytes, 461 under the limit.** The change added 42 bytes, as measured beforehand.
- **Full suite: 520 passed, 0 failed, 0 skipped,** with invariants on the real vault and all fork tests. An earlier run on the same tree had one network failure (below).
- **Mutation on the new checks: 27 of 27 killed.**
- **No independent review** of this pass or the containment pass.

## What the vault enforces

| Rule | Where | Boundary (tested on the real vault) |
|---|---|---|
| Tick spacing at least 1,000 | `configureToken`, new error `OutsideContainment` | 999 refused, 1,000 accepted; standard tiers (1, 10, 60, 200) refused; 32,767 accepted |
| Pool fee at least 1,190 (0.119 percent) | `configureToken` | 0 and 1,189 refused, 1,190 accepted |
| Exit slippage at most 500 bps | the limits setter: constructor, `configureBase`, `setLimits` | 501 refused, 500 accepted, on all three |
| Buy slippage at most 500 bps | the same, through the existing rule that a buy tolerance may not exceed the exit one | 501 refused with an exit of 501 or 500; 500 accepted |

- **The constants are internal.** The buy cap is part of the measured design and needed no extra code.
- **After deployment too:** a pool added or replaced for an existing token, a token on a second base, and a new or reconfigured base are all refused outside the rules. A refusal leaves no partial state.
- **A wider per-token buy tolerance (up to 10 percent) is still accepted, and does nothing:** it only ever tightens. Tested: with 10 percent set, a buy 6 percent worse than the leader's is still refused.
- **The fee check holds for the life of a pool:** v4 gives a hookless pool no dynamic fee. The dynamic-fee flag passes the number check, but no such pool can exist (tested).
- **`MAX_SLIPPAGE_BPS` still reads 1,000.** It is the outer bound that the test override and the per-token tolerance use. **A script or frontend must not show it as the cap.** The 500 cap has no getter.

### What the rules give, and what they do not

- **Give:** one exit attempt crosses **at most one initialized tick,** whatever the liquidity, the price or the owner's later settings. At the worst permitted corner (fee 1,190, exit slippage 500, both orderings), the sale ran **at least 990 ticks and stayed under 1,000.** A fuzz over permitted settings never reached 1,000.
- **Not given:** that every exit fits 520,000 gas (that rests on measurement; a costlier token may not); completing in one sale (**the 40 times depth rule is not enforced by the vault**); anything about buys, which carry no price limit.

### The test-only switch

- `_contained()` is **`internal pure virtual`** and returns true. Only a subclass compiled from source can change it. The subclass, `test/utils/MoochVaultAnyPool.sol`, is referenced only under `test/`.
- **Not reachable from outside:** calls to it fail, and no function in the compiled interface names it (tested against the build artifact).
- **The deployed contract is the unmodified vault:** the deploy script's output has **the same runtime code hash** as `MoochVault` built from the same arguments, and differs from the subclass's (tested). Through the script's own steps, a spacing-60 pool is refused.

### Deploy script: kept as a second line

- It now has `MIN_POOL_FEE = 1_190` and `MAX_EXIT_SLIPPAGE_BPS = 500`, matching the vault. It still requires spacing of **exactly** 1,000, which is stricter than the vault.
- **One check was replaced.** The computed slippage-walk check, with its one-tick margin, would have **refused settings the vault accepts** (fees from 1,190 to about 1,240 at 500). The vault's two exact rules now stand in its place. The G07 margin test added last pass went with it.
- **Kept:** "an exit can fill at all", the 40 times depth rule down to 10 percent below the price, and a required exposure cap.
- **Agreement is tested by behaviour:** on fees 1,188 to 1,191 and six slippage pairs, the script refuses exactly what the real vault refuses.
- `check()` still reads only the pool and base named in `.env`. The vault now covers pool and slippage rules on every pool; **the depth of any other pool is still unchecked.**

## Tests

**Full suite: 520 passed, 0 failed, 0 skipped.** Invariants: 640 x 500, 320,000 calls, 0 reverts, 415 s (416 s wall), `--fuzz-seed 1`. The source, test and script files, `foundry.toml` and `.env.example` were unchanged during the run. The fork tests used only the two public RPC addresses from `.env`.

**It took two runs.** The first, on exactly the same files, gave **519 passed, 1 failed:** fork test F4 (the heavy MEME token) reverted at block 65755560.
- **Cause:** the public RPC endpoint **reset the connection** while the fork read one MEME storage slot. The log records it; it was the only RPC error in that run.
- **Check:** in a scratch copy pinned to that block, F4 passed.
- The second full run had no RPC errors. **Fork tests depend on a public endpoint and can fail this way.**

Compared with 503 before: 16 new rule tests, and the deploy guard went from 13 to 14 (two computed-walk tests replaced by three rule tests).

### Which vault each suite runs against

| Real `MoochVault` | Tests | Test-only override | Tests |
|---|---|---|---|
| New rule tests (`MoochEnforcement.t.sol`) | 16 | `MoochVault.t.sol` | 211 |
| **Invariant campaign** | 1 | Exit tests | 46 |
| **`MoochFork.t.sol`** | 9 | Review regressions | 31 |
| Containment gas on the fork | 10 | Local gate and fork gate | 30 and 30 |
| Containment tests | 6 | Earlier regressions, integration | 14 and 14 |
| Deploy guard | 2 | Deploy guard | 12 |
| | | Partial-exit gas on the fork | 3 |
| | | Containment test beyond the rules | 1 |
| **Total** | **44** | **Total** | **392** |

The other 84 tests are watcher tests and build no vault.

- **Most vault behaviour tests run on the override,** because their pools use spacing 60 or their settings exceed the caps. The override differs only in that one function.
- **The fork gate (30) and the older partial-exit gas tests (3) also still use the override.** Only `MoochFork.t.sol` was asked to move.
- **The F1 reproductions** now record what the exit logic does on pools the real vault refuses.
- **Containment tests:** moved to the real vault. The one that goes beyond the rules (10 percent slippage, a 0.05 percent fee) stays on the override and says so. One fuzz test lost its 10 percent branch, which the real vault refuses.

### Invariant campaign: on the real vault

It was practical, so the override is **not** used. The pools are now spacing 1,000 at a 0.3 percent fee, and random limits stay at or below 500. Same 640 sequences of 500 calls.

**Reach did not shrink in any way that matters** (a campaign recorded in a scratch copy, against the previous pass, which had no rules yet and used spacing-60 pools and slippage up to 10 percent):

| | Previous pass | Now |
|---|---|---|
| Exits attempted | 4,175 | 3,933 |
| Partial fills (sequences) | 127 (76) | **195 (101)** |
| Out-of-gas exits | 120 | 133 |
| Of those, with a carry to drop | 35 | 38 |
| Buys too thin to judge | 3,694 | 3,825 |
| Exits where something had to sell | 2,514 | 2,312 |

I did not repeat the planted-bug runs this pass.

### Fork tests on the real vault

No spacing-1,000 pool exists on Base Sepolia for these pairs, so each test **creates one on the fork** between the same real tokens, at the live pool's current price, with about 20 WETH of base-side virtual reserve.
- TEST_V1 is funded directly. **MEME is bought from its live pool,** because a balance set directly would not transfer.
- F0 also confirms the deploy script accepts the new pool. F2 also confirms **the deployed vault refuses the live spacing-200 pool.**
- Gas (real PoolManager): first buy **344,018** (343,386 before), full proportional exit **219,256** (219,195), partial exit **244,145** (244,046).

### Exit gas with your deployed test tokens: unchanged

The new checks run only at setup, and the figures on the final tree equal the last pass's: **the heaviest contained exit needs 403,000 of 520,000** (398,000 for a demo exit crossing a boundary, 346,000 without). With a holding too large for one sale, two attempts need up to 472,000.

## Mutation (new checks only)

Run with the focused method: each unmutated copy passed first, and the real files were unchanged afterwards. **27 of 27 killed; no survivors.**

| Group | Mutants | Tests run |
|---|---|---|
| Vault pool rules (E01 to E09): each rule removed, `or` made `and`, off by one, each constant moved | 9 | the 16 rule tests |
| Vault slippage (E10 to E14): cap moved, removed, refused at the cap, buy allowed wider than exit | 5 | the same |
| Switch (E15, E16): rules turned off; switch readable from outside | 2 | the same |
| Script (S01 to S11): fee and cap rules, the buy rule, the can-fill check and its margin | 11 | the 14 guard tests |

Script `script/mutate_enforcement.py`, results `mutation-enforcement.jsonl`. This run covers only the new checks; it does not repeat earlier mutation runs against the changed test files.

## Documents

- **README.md:** states the v1 restriction in the scope section, and the old caveat is replaced: enforced on-chain, what it does not promise, the depth rule, and the roadmap fix that would lift it. The README says this code is not yet deployed; **the rest still describes the previous deployment.**
- **PLAN.md:** the v1 restriction is recorded as enforced; step 3d added; bounded tick crossing is the item that would lift it.
- **`.env.example`:** notes the vault's rules.
- **Comments:** corrected in the vault and, comment-only, in the watcher.
- **Not edited:** the README caveats in `REPORT-fix-pass.md` were written before enforcement. Their pool and gas bullets are now out of date; PLAN step 9 says to replace them before copying.

## Not done, and not verified

- **No independent review** of the containment or enforcement passes.
- **`.env` still has `LOCAL_POOL_TICK_SPACING=60`.** A deploy with it would now be refused by the script and by the vault. I did not edit it.
- **The spacing-1,000 pool does not exist on-chain,** and `vault()` and `check()` have not run end to end.
- The soak driver does not know `OutsideContainment` or the other newer behaviour.

## Next

Submission is December 5.
1. Create and seed the spacing-1,000 pool between SBB and SBA: at least 2 SBB of base-side virtual reserve at the 0.05 cap, more is better.
2. Set `LOCAL_POOL_TICK_SPACING=1000` in `.env`.
3. **An independent review of both passes before the redeploy.** The vault cannot be changed afterwards.
4. Soak driver, redeploy, live proofs, short soak, README rewrite and frontend.
