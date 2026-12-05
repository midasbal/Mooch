# Independent review of the fix pass

> **Curated copy.** This is an internal record. **Nothing here is an audit, and the code is not audited.** Where a record says "independent" or "reviewer", it means a separate internal review pass; no outside person or firm took part. The text below is the dated record as written. Nothing was removed.
>
> **Read with care:** Its figures of 670,000 gas delivered at an 800,000 request, and 520,000 at 650,000, are **wrong**: the vault receives about 612,700 and 465,000. Its limit of 8 bases, and any statement that 8 is safe, is **superseded**: the limit is now 4. See also the correction block it carries.

2026-11-30. Findings only: **`src/`, `test/` and `script/` are unchanged.** No git, deploys or live transactions. Fixes were tried only in scratch copies.

> **Correction, added 2026-12-01 after REPORT-final-review.md.** The body is kept as written.
> - **"My sweep at 8 bases: no whole-callback revert" (F3) is wrong as evidence.** The extra bases held nothing. With 8 bases all holding the token, a whole callback can revert. The limit is now 4.
> - **"40 times lets the whole holding sell in one sale" holds only up to a fee of about 2.7 percent.** The deploy script now refuses fees above 1 percent.

## Verdict

- **Do not redeploy onto an ordinary pool as it stands.** With a few extra liquidity boundaries along a sale's price path, an exit can run out of gas, and the carried amount then blocks later exits too (F1, High).
- **A zero-byte mitigation worked in tests for a pool you choose:** tick spacing 1,000. It leaves about 50,000 gas spare with mock tokens.
- **No sale below the exit floor was found.**
- **Several claims in my REPORT-fix-pass.md are wrong** (see the corrections below). Do not copy its README caveats yet.

| ID | Severity | Finding | Found by | New in the fix pass? |
|---|---|---|---|---|
| F1 | **High** | Extra ticks run exits out of gas; the backlog then blocks later, smaller exits | Reviewer | The lasting block is new |
| F2 | Medium | Asking for more can sell much less; a small added range halves an oversized exit | Reviewer | Yes |
| F3 | Low | With 12 bases and a few ticks, the whole callback reverts | Reviewer | Yes |
| F4 | Low | 1,000 units of liquidity get past the empty-pool rule | Reviewer | No, only partly closed |
| F5 | Low | An unchecked subtraction can revert the callback (unusual token) | Reviewer | Yes |
| V1 | Low | A carried amount is retried only by a sale into the same base | Me, while checking | Yes |
| I1 to I3 | Info | Residual report after `removeToken`; two reasoned notes | Both | Mixed |

## Method

- **Reviewer:** a separate internal review pass with its own copy of the current code and the code before the fix pass. It had none of my notes, reports, plan or conclusions. I also withheld `MoochRegression.t.sol` (named after earlier findings) and the fork tests.
- **Limits on independence:** the code comments and remaining tests carry my claims; it was told to treat them as claims. Its copy held no `.env`. Staying inside its folder was an instruction, not a technical barrier; by its own account, the only outside files it read were its own command outputs.
- **Integrity:** afterwards, the real tree and notes matched their earlier hashes, and its copy of `src/` matched the real one.
- **Confirmation:** its **16 tests passed on my own clean copy** of the real source, normally and with `--isolate`. I read each one. I reran F1 and F3 on the **real Base Sepolia PoolManager** (fork), and added my own checks.
- **Saved reproductions:** `script/review/fix-review/` (kept out of the suite, since most pass when a problem is present). From those saved copies, **28 local tests and 15 real-PoolManager fork tests pass**; the prototype behaviour tests pass in their prototype copies. `prototype/README.txt` explains how to rerun them.

Line numbers are in `src/MoochVault.sol`.

---

## F1. High: ticks along the walk run the exit out of gas

**What happens** (`Finding1_TickCrossingGasBlocksExits.t.sol`; tick spacing 60, real 520,000 budget):
- **10 dust positions (30 wei in total)** in one token ordering, or **3 (9 wei)** in the other, are enough.
- With those positions **already in place**, and before any failed exit, a small sale (0.1 percent of the position) trades at 520,000. With 3,000,000 gas, a full exit sells over 20 percent of the holding, so price is not the problem.
- At 520,000, a 50 percent leader sale reports `CapacityExceeded`. So do the next five 0.1 percent sales, **the kind that traded before**, and a sale after `resetLeaderPosition`. Nothing sells.
- **No attacker needed:** 12 ordinary LP ranges with real liquidity do the same.

**Cause.** A request above one sale's capacity walks to the price limit (about 964 ticks by default) and pays to cross every initialized tick. An out-of-gas attempt gets no second try. The whole request goes to `exitBacklog` (line 1167), so every later request is at least as large and walks the same ticks.

**Old code:** an oversized exit could already fail this way. But a later small sale then sold (controls on the old code, both orderings, dust case). **The lasting block is new.** The ordinary-LP case was not run on the old code.

**Confirmed:** locally and on the real PoolManager, controls included.

**Who and cost:** anyone, or normal LP activity. The attacker pays gas for a few liquidity additions (not measured) and can withdraw the dust. The block lasts while the ticks make the walk too expensive. The reviewer reasons, without testing, that ticks real trades have already crossed cost less, so a durable attack may need 10 to 16.

**Recovery today:** `withdraw`, which reduces the backlog first (from the code and an existing withdraw test; not rerun in this setup).

### Fix options

| Option | Bytes (margin left) | Tested result | What it does not do |
|---|---|---|---|
| **A. Tick spacing 1,000 on the demo pool** (configuration) | 0 (713) | See below | Protects only pools set up this way |
| **B. Shrinking retry** (reviewer): attempt less after each `CapacityExceeded` | +209 (504) | The whole holding sold over later leader sales: 10 sales (8 traded) and 15 (11 traded) with the price restored; 7 (6) without | **A leader's single full exit still sells nothing** |
| **C. Drop the carried amount on `CapacityExceeded`** (mine) | +12 (701) | A later small sale trades again. After an earlier partial fill, one more sale fails first | Discards the catch-up you asked for. A final full exit still sells nothing |
| **D. Swap in steps, check remaining gas, settle once** | Not prototyped | None | Size and behaviour unknown. Gas is tight: one ordinary partial exit already uses about 262,000, and the first attempt holds back 200,000 |

**B needs hardening before use.** It must cap the shift and never attempt zero (that would fail as `SwapFailed` and never recover), or an amount so small that the scaled floor rounds to zero. The prototype does neither, does not reset its state on `withdraw`, and its 209 bytes exclude that work. The invariant model would need changing too.

**A in detail** (`verify/WideSpacing.t.sol`, unchanged source). A walk of about 964 ticks can contain **at most one** initialized boundary when boundaries are 1,000 apart. With third-party positions on every boundary and the walk crossing one:

| Case | Gas used (local) | Smallest delivery that trades: local / real PoolManager |
|---|---|---|
| One attempt, token as currency0 / currency1 | 268,668 / 302,624 | not measured |
| Two attempts, currency0 | 374,853 | 402,000 / 398,000 |
| Two attempts, currency1 | 387,363 | **470,000 / 466,000** |

- All cases traded within 520,000, also on the real PoolManager fork. (Used gas is from `--isolate` runs; fork figures are within about 4,000.)
- **The worst case leaves only about 50,000 spare**, with mock tokens. A costlier real token could use it up.
- **Exit slippage must stay at or below 5.1 percent** with a 0.3 percent fee (computed: the walk reaches 1,000 ticks at about 5.17 percent). The 5 percent default fits. The 10 percent maximum would need spacing above about 2,100 (not tested).
- The deploy script reads `LOCAL_POOL_TICK_SPACING`. I did not run it with this value.

## F2. Medium: asking for more can sell much less

**Reproduced** (`Finding2_AskingForMoreSellsLess.t.sol`). One added range, 10 percent of pool liquidity, one spacing wide, near the end of the walk:
- Asking for 90 percent of one-sale capacity sells **4.456 TOK**. Asking for everything sells **2.416**, about 49 percent of capacity.
- The same leader sale leaves **17.58 TOK** held after a reset and **15.54** without one.
- The range held about 0.0286 WETH (price about 1). The sale never reached it, and it was withdrawn intact.

**Cause** (lines 1194 to 1230 and 1382 to 1388): the first limit leaves only 1 bp of margin on the average. A little more liquidity at the far end fails it, and the retry stops about halfway.

**False claims:** "asking for more never sells less from the same pool state" (line 153, and 736 to 737) and "the vault never holds more than it would have" (737). Compared with the old code, an oversized request is no worse off, since it sold nothing before.

**What still holds (my check).** **Added** liquidity cannot cut a sale that fits the pool's own liquidity. A fuzz of 3,000 runs (`verify/AddedLiquidity.t.sol`: both orderings, 1 to 6 random added ranges, holdings of 0.2 to 4.85 percent of the reserve, ample gas) always sold the whole holding on the first attempt. So F2 affects requests above what one sale takes, and **the 21 times depth rule still holds for price**. It says nothing about gas (F1), or about the pool's own liquidity being removed.

**Fix:** the reviewer found no cheap complete fix within two attempts, and I have none. Correct the claims (comments only, no bytecode) and keep the pool deep.

## F3. Low: with many bases, the whole callback reverts

**Reproduced** (`Finding3_OuterFrameOutOfGas.t.sol`), locally and on the real PoolManager: 12 bases, uneven liquidity and 3 dust positions. The call reverts, so no skip is reported, no backlog is written and the leader position is not lowered. Removed bases count too. Controls (2 bases with the ticks; 12 without) complete.

**Cause:** the retry keeps back 130,000, and the residual report walks every base ever configured (lines 223 to 227, 902 to 914). The comment says to re-measure above 8, and nothing enforces it.

**My sweep at 8 bases:** 4,966 deliveries (both orderings, uneven pool, 0 to 12 dust positions, 330,000 to 520,000 gas in steps of 1,000, local): **no whole-callback revert.** The reviewer's figures for 10, 14 and 16 bases come from sweeps it removed; I did not rerun them.

**Fix:** refuse a ninth base. **+23 bytes** (690 left). Without code: never configure more than 8 over the vault's life. The demo uses one.

## F4. Low: a little liquidity gets past the empty-pool rule

**Reproduced** (`Finding4_...`, with a control): in an otherwise empty pool, a third party deposits 2,000 wei, moves the price for 147,826 wei, and a phantom buy thousands of times the honest amount is tracked.

The rule works as worded, but only for exactly zero. The old code also classified a truly empty pool. An inflated position makes later exits too small. **Needs** no meaningful liquidity at the price or along the move, plus a phantom matching it.

**Fix:** require a base-side virtual reserve of at least `perTradeCap`. **+158 bytes** (555 left). It also leaves honest buys in very thin pools untracked, and raises the cost without ending the attack. **I would document it instead** and keep your own liquidity covering the price.

## F5. Low: an unchecked subtraction at line 1167

**Reproduced with a simulated token** (mocked balances; no real token was written): if more leaves the vault than was asked, `amountIn - sold` underflows and the whole callback reverts. **My check:** the old code records the same mocked sale, so this is new.

**Needs** an owner-approved token that takes extra from the sender, or rebases down during the swap.

**Fix:** `sold < amountIn ? amountIn - sold : 0`. **+8 bytes** (705 left).

## V1. Low: the catch-up only runs through the same base

**Mine, not the independent reviewer's** (`verify/Checks.t.sol`). With an amount owed against WETH, three later leader sales into a second base retried none of it. The leader then sold out completely through that base; the WETH holding stayed, reported only by `ExitResidual`.

The comment at line 110 says "into that base". The event comment (lines 434 to 435) and my fix-report caveat leave it out. This limits your requirement that a residual be caught up on later leader sales. **It needs two or more bases**, so the one-base demo is unaffected.

**Fix:** document it. I expect a second swap in the same callback would not fit the budget (reasoned).

## Info

- **I1 (confirmed by me).** After `removeToken`, no `ExitResidual` is emitted, although the vault still holds the token (line 908). "Whenever" is too strong.
- **I2 (reviewer, reasoned).** A leader liquidity rebalance that nets to one token out and another in lowers the first token's position, with no band check.
- **I3 (reviewer, reasoned).** An oversized exit can now fill on every later leader sale, which gives a repeatable sandwich target. Profit was not measured. The floor and band still apply.

---

## Prototype sizes and tests

All sizes are my own builds. Suites ran in scratch copies **without the invariant and fork tests**.

| Prototype set | Margin left (of 713) | Suite |
|---|---|---|
| F5 alone / F3 alone / F4 alone / shrink alone / drop alone | 705 / 690 / 555 / 504 / 701 | single sizes; B and C behaviour tested above |
| **F5 + F3** | **682** | 411 pass, 4 fail |
| Shrink + F5 + F3 | 477 | 408 pass, 7 fail |
| Shrink + F5 + F3 + F4 | 319 | 407 pass, 8 fail |

In every set, the only failures are the matching problem tests, which no longer reproduce, plus the 12-base control that the cap now blocks during setup. **No prototype ran the invariant suite or mutation.** F2 is not addressed by any of them.

## Checked and found sound

- **Exit floor:** the reviewer's fuzz, rerun by me at **3,000 runs**, passed (wide price range, four fee tiers, protocol fees, 3 to 10 percent tolerance, optional leader floor, gappy liquidity, both orderings). No sale averaged below the spot or leader floor, within a small rounding allowance. Inventory fell by exactly the amount sold, never more than asked, and the backlog matched.
- From reading the code (reviewer): protocol-fee direction and rounding; at most one retry; buys never retry; exits do not feed the buy breaker; the `withdraw` reduction of the backlog.
- Token-for-token: lowers the position, floored at zero. The empty-pool rule holds as literally worded.

## Not covered

- **Freeze, exit-only and band interactions:** no finding was reported, but the reviewer's sound list does not name them. They rest on the existing tests.
- Gas with real tokens, for every figure here. Ticks at the ends of the price range. Mixed decimals. Fuzzing with several bases.
- The attacker's gas cost for adding positions. Sandwich profit.

## Corrections to my REPORT-fix-pass.md and PLAN.md

I have not edited either file.

| I wrote | What is true |
|---|---|
| "Gas fits 520,000. The worst partial exit needs 418,066", with at least 101,934 spare | **Wrong as a worst case.** My pools had few or no initialized ticks along the walk. I called dense ticks a theoretical risk at spacing 1; **3 positions at spacing 60** are enough. |
| "H-1 is fixed" | Only where the walk meets few initialized ticks. |
| A single exit after a reset never sells less; over several, the vault never holds more | **False** (F2, and F1 through gas). |
| "L-1 fixed" | Only for exactly zero liquidity (F4). |
| Caveat: the remainder is retried "when the leader next sells that token" | Only on a sale **into the same base** (V1). |
| PLAN: an exit "never skips because the full size does not" fit | It can skip for gas (F1). |

**This is the second time I claimed a "can never sell less" rule from a fuzz test on a pool with one even range.** The batch review corrected the first. That pool shape cannot disprove it. The same gap hid F1: the invariant pools hold one wide range each and usually get 3,000,000 gas, and my exit gas tests never put several boundaries along a walk.

## The position reset: keep it, on narrower grounds

- **Keep:** it is still the only recovery for an over-counted position.
- **What it does not do:** it is not "never worse". While the whole holding fits one sale from the pool's own liquidity **and gas suffices**, a smaller and a larger request both fill in full.
- **New rule:** **do not reset while exits report `CapacityExceeded`**, or where third-party ranges lie along the walk. It makes every request the whole holding. Use `withdraw`.

## What I recommend (your decision)

With five days left:

1. **Set up the demo pool** with tick spacing 1,000 and your own deep liquidity (21 times the cap at least, 40 times preferred). Keep exit slippage at 5 percent and use at most 8 bases. **Before relying on it,** run the deploy script with that spacing and measure a two-attempt exit with the real demo tokens.
2. **If `src/` changes anyway,** take the F5 and F3 fixes (31 bytes together, 682 left) and correct the false comments. Rerun the suite with invariants.
3. **Do not add the shrinking retry before December 5.** It adds state to the exit path, needs hardening and another review, and still misses the leader's final full exit.
4. **State F1 plainly in the README** as a limit of the contract on ordinary pools, with `withdraw` as the recovery. Also document F2, F4 and V1.

If the product claim must hold on **ordinary** pools, **F1 remains High and unfixed.** None of the measured code options sells anything on a leader's single full exit under it.
