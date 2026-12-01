# Fix pass: findings from REPORT-batch-review.md

> **Curated copy.** This is an internal record. **Nothing here is an audit, and the code is not audited.** Where a record says "independent" or "reviewer", it means a separate internal review pass; no outside person or firm took part. The text below is the dated record as written. Nothing was removed.
>
> **Read with care:** Its figures of 670,000 gas delivered at an 800,000 request, and 520,000 at 650,000, are **wrong**: the vault receives about 612,700 and 465,000. Its limit of 8 bases, and any statement that 8 is safe, is **superseded**: the limit is now 4. Several other claims were corrected by REPORT-fix-review.md and REPORT-final-review.md.

2026-11-30. Built and tested locally and on forks. **Not deployed.** No git, deploys or live transactions.

> **Corrections, added after the independent review (REPORT-fix-review.md) and the containment pass (REPORT-containment.md), and updated on 2026-12-01 after REPORT-final-review.md.** Parts of this report are wrong. The body is kept as written; **only the README caveats section below has been rewritten.** Do not rely on these statements from the body:
> - **Gas:** "fits 520,000, worst 418,066" is not a worst case. Ticks along a sale's path add gas, and in an ordinary pool a large exit can fail to fit at all. "H-1 is fixed" holds only for price.
> - **Reset:** "never sells less" and "never holds more" are false.
> - **L-1:** the empty-pool check covered only exactly zero liquidity. It has since become a threshold, which is still not a guarantee.
> - **Retry:** a carried amount is retried only on a sale into the same base. Since the containment pass, nothing is carried after a capacity failure.
> - **Pool depth:** "21 times, 40 recommended" concerns price only. The containment now requires 40 times, tick spacing 1,000 and a fee of at most 1 percent (40 times is not enough at high fees).
> - **Bases:** any statement that 8 bases are safe, or that the retry reserve covers 8, is wrong: it was measured with empty bases. The limit is now 4. This includes the gas paragraph below ("120,000 with 8", "re-measure before more than 8 bases").
> - **"Used" gas figures** here include Foundry's per-call transaction cost, so they are higher than the gas used inside the vault.

## Verdict

- **H-1 is fixed.** An exit now sells what fits inside the exit slippage limit and carries the rest. M-1, L-1 and I-1 are fixed, and the listed comments are corrected.
- **Keep the position reset.**
- **Redeploy needs deep pools:** base-side active virtual reserve of **at least 21 times** the largest holding's cost; **use 40 times**.
- **Gas fits 520,000.** The worst partial exit needs 418,066 locally.
- **The vault is 713 bytes under the size limit** (23,863 of 24,576).
- **No independent review of this pass.** The independent read in the batch review predates these changes.

## What changed

| Item | Change |
|---|---|
| **H-1** partial exits | A sale carries a swap price limit derived from the exit floor. The vault accounts only the input the pool took; the rest never leaves the vault. A partial fill must meet the floor pro rata on what was sold. Buys are unchanged: all-or-nothing against an absolute minimum. |
| Catch-up | New `exitBacklog` (per base and token). Each exit asks for the backlog plus the leader's fraction of the rest. `withdraw` reduces the backlog first. |
| Residual | New `ExitResidual(leaderTx, token, base, amount)`: after a leader sale that leaves the tracked position at zero, one event per base still holding the token. |
| **M-1** | A token-for-token sale (or a sale into a removed base) lowers the position of the token sold, floored at zero. The token received is not tracked. Still `NotBasePair`. |
| **L-1** | With the buy band on, a pool with zero active liquidity cannot classify: `MarketUnfillable`, not tracked. |
| **I-1** | `coverDebt` on both contracts looks at `balance - msg.value` first: one low-balance alert per dip, and an earlier top-up still re-arms. |
| Comments (L-2 to L-5, I-2, I-3, I-5) | Corrected or narrowed. No redesign. |

Source changes: `MoochVault.sol`, `MoochWatcher.sol` (the `coverDebt` fix and comments) and `V4Swapper.sol` (takes a price limit). `executeSwap` gained a `priceLimit` argument. `VERSION` stays 2, since version 2 was never deployed.

### How the price limit works

With `k = (floor share + 1 bp) / (1 - swap fee)`, where the fee includes any v4 protocol fee in the swap's direction:

1. **First attempt:** marginal price may reach `spot * k`. With constant liquidity, the **average** fill then lands on the floor.
2. **Fallback, only if uneven liquidity puts that average under the floor:** one retry to `spot * (1 + k) / 2`. Every unit sold before this point clears the floor, whatever the liquidity shape.

If not even the first unit can clear the floor, no swap is attempted (`GuardTripped`). The optional leader floor moves the limit when it is the tighter floor.

**Correction to my own proposal.** The batch review proposed a per-unit (marginal) limit only. That would have **halved what one sale can take** (about 2.4 percent of the reserve instead of 4.9), turning exits that complete today into partial ones. The average-price limit keeps the old capacity; the per-unit limit is only the fallback.

**A gas problem found and fixed during the pass.** The two-attempt exit used at most 397,597 gas but **needed 487,645** of 520,000, because the retry still held back 200,000 for bookkeeping. I measured the bookkeeping after the swap (79,000 with 2 bases, 120,000 with 8; 81,000 on the failed path with 8) and gave the retry its own reserve of 130,000. It now needs 418,066. **Re-measure before configuring more than 8 bases.**

### Choices I made where the request left room

- **What is carried:** any shortfall on an exit the vault **attempted** (partial fill, zero fill, `SwapFailed`, `CapacityExceeded`). **Refusals are not carried** (frozen, unsupported, exit band, token-for-token, `ZeroSize`, invalid payload), so L-3 still applies to them.
- **When `ExitResidual` fires:** after **any** leader sale that leaves position zero with holdings, including refused and token-for-token sales. It repeats on later sales until the holding is gone.
- **Empty-pool check:** applies only where the band applies. With the band off, nothing is judged and behaviour is unchanged.

## The position reset, re-evaluated in amounts sold: keep it

- **A single exit after a reset never sells less** than without it. From the same pool state, sold = the smaller of what is asked and what fits, and the reset only raises what is asked. Fuzzed (256 runs).
- **Over a sequence, the vault never holds more**, given the pool price is restored between exits, the same buys happen, and no cap binds. By induction on the two holdings (`I' = max(I - F, J')`, `J' = J(1 - f)`); fuzzed (256 runs).
- **Exception:** selling more frees exposure, per-token cap room and base balance, so a later buy the other vault would refuse can execute. That buy is a newly tracked lot (tested).
- **No claim without arbitrage:** the two vaults then trade against different pool states. The price walk is bounded by the exit band while the band is on.
- **Why keep it:** it is still the only recovery for an over-count (in-band phantoms, lost or invisible sales). With partial fills it can no longer strand the holding the way H-1 showed.
- **Cost, unchanged:** it forces a full liquidation, now possibly in several pieces, against every base. It trades nothing until the leader's next sale of the token.

My earlier "safe by construction" claim was about amounts **requested**. The statements above are about amounts **sold**, with their conditions.

## Minimum demo pool depth

For one sale to exit the **whole** holding at the default 5 percent exit slippage in a 0.3 percent pool (the local setting is `LOCAL_POOL_FEE=3000`):

- One sale takes at most about **4.95 percent of the pool's active virtual token reserve**.
- So the **base-side active virtual reserve at the buy price must be at least 20.2 times (state it as 21 times) the largest holding's cost.** The largest holding is the exposure cap, or the per-token cap if set. If a holding is built at several prices, use the lowest.
- **Liquidity must reach at least 10 percent below the price** (the first limit sits about 9.2 percent below).
- **Use 40 times.** It still holds after the token price rises about 3.9 times (a price rise shrinks the token reserve).
- **At the default 0.05 ETH cap: at least 1.05 ETH, preferably 2 ETH, of base-side active virtual reserve.** This is the virtual reserve at the current price, not the pool's token balance. Apply it to each base's pool against that base's cap.

| Pool fee | Minimum multiple (computed) |
|---|---|
| 0.05 percent | 19.2 |
| 0.3 percent | 20.2 |
| 1 percent | 23.6 |
| 1.2 percent (fork test pool) | about 24.8 |

The 0.3 percent boundary is tested: a holding of 4.89 percent of the reserve exits in one sale and 5.10 percent takes two, in both token orderings. The other rows are arithmetic. **I did not check the demo pool's actual depth.** An exit slippage at or below the total swap fee means nothing ever fits.

## Tests

**Final full suite: 442 passed, 0 failed, 0 skipped** (378 before; plus 14 regression, 46 exit, 3 real-PoolManager exit gas and 1 fork integration). Vault invariants: 640 x 500, 320,000 calls, 0 reverts, 494 s (500 s wall for the suite), `--fuzz-seed 1`. The source and test tree was unchanged during the run.

**The 14 saved reproductions** are now regression tests (`test/MoochRegression.t.sol`), named by outcome:

| Finding | Tests | Asserts |
|---|---|---|
| H-1 | 7 (`H1_fixed`) | fixed behaviour |
| M-1 | 1 (`M1_fixed`) | fixed behaviour |
| L-1 | 1 (`L1_fixed`) | fixed behaviour |
| I-1 | 2 (`I1_fixed`, vault and watcher) | fixed behaviour |
| L-2, L-3, L-4 | 1 each (`L2_limit`, `L3_limit`, `L4_limit`) | the documented limit, which still holds |

**Shallow-pool exits** (`test/MoochExit.t.sol`, real PoolManager, both token orderings), with the holding as a share of the active reserve. After the first sale the test restores the price and sends dust-sized leader sales until the holding is gone.

| Holding | Sales needed |
|---|---|
| 0.5, 2, 4.89 percent | 1 |
| 5.10 percent | 2 |
| 10 percent | 3 |
| 25 percent | 6 |
| 60 percent | 13 |

Also covered: a depth fuzz, uneven liquidity (fallback), nothing within the floor, fee at or above the tolerance and later catch-up, protocol fee, leader floor, backlog and residual rules, token-for-token, zero liquidity, and the two reset fuzz tests.

**One earlier test asserted the old behaviour** (an exit that fails the tolerance sells nothing). It now asserts the partial fill, backlog and catch-up. The `coverDebt` tests that expected two alerts now expect one.

### Invariants

Added to the stateful suite:
- **An exit never sells nothing when a partial fill within the limit is possible** (a side-effect-free probe quotes the pool first).
- **Inventory and the token balance fall by exactly the amount sold**, the average meets the floor, and a partial fill stops at the boundary.
- Backlog and residual events match an independent model; the backlog never exceeds the inventory.
- The handler now sends token-for-token sales, and thins or empties pools.

**Planted bugs** (scratch copies, 128 runs): **9 of 9 caught**: the old all-or-nothing exit, no backlog, the sale booked as the whole holding, only the strict limit, no residual event, a loose limit with no floor, `withdraw` leaving the backlog, token-for-token ignored, an empty pool classifying.

**Reach** (one campaign, 640 sequences, measured before the retry-reserve change): 3,936 exits attempted; 2,505 where something had to sell; **118 partial** (in 75 sequences); 307 catch-ups; 106 boundary checks; 3,766 residual reports; 3,167 token-for-token sales; 3,547 unjudgeable buys. **Partial fills are a small share of the campaign.** The depth tests are the main coverage of them. The first version of the handler reached only 22; adding thinned pools raised it to 118.

## Mutation (exit path and the two classification changes)

**40 of 42 mutants killed.** The 2 survivors are equivalent in normal use.

The first run killed 36. Four survivors were **real test gaps**. I added or tightened tests (no source change) and reran those four; each is now killed.

| Survivor in the first run | Gap closed by |
|---|---|
| The other direction's protocol fee is used | The test set the same fee both ways. It now sets it only in the swap's direction. |
| The residual report checks only the first base | A two-base test expecting both events |
| Another leader's sale is reported | A test that another leader's sale reports nothing |
| A swap is attempted when nothing can fit | A test that no swap is called. The outcome was usually the same, at the cost of two wasted attempts. |

Still surviving:
- **The backlog clamp to inventory is removed.** The backlog can never exceed the inventory: a sale leaves at least as much inventory as unsold request, and `withdraw` lowers both. The invariant also asserts it. The clamp is defensive.
- **A base-for-base sale also lowers a position.** A base only has a tracked position if the owner removes a followed token and re-adds **the same remote address as a base**. I did not pin that corner case. One test's name and assertions claimed to cover base-for-base but could not fail; I removed that claim.

Mutants run only in scratch copies, against the unit, integration, exit, regression and local gate tests (no fork, no invariants). Script and raw results: `script/mutate_fix_pass.py`, `mutation-fix-pass.jsonl` (the four reruns are appended at the end).

## Gas against the 520,000 callback budget

| Case | Gas used | Before |
|---|---|---|
| Real Base Sepolia PoolManager and real test pool (fork): first buy | 343,386 | 340,241 |
| Same: full proportional exit | 219,195 | 212,382 |
| Same: partial exit, delivered exactly 520,000 | 244,046 | new |
| Real PoolManager, mock tokens, 520,000: partial, one attempt, every exit feature | 260,459 | new |
| Same: two attempts, token as currency0 / currency1 | 361,171 / 394,622 | new |
| Local: partial, one attempt | 262,026 | new |
| Local: two attempts, currency0 / currency1 | 364,671 / 397,901 | new |
| Local integration: first buy / steady buy / sell | 311,257 / 208,657 / 237,246 | 308,108 / 205,508 / 230,312 |

**Gas used is not gas needed.** Smallest delivery that still trades (local): **352,147** with one attempt, **385,107 / 418,066** with two. That leaves at least **101,934** of margin. The tests assert that two-attempt exits still trade at 460,000.

- The two-attempt measurements on the real PoolManager use **mock tokens**. A real token with costlier transfers has less margin. If gas runs short the exit reports `CapacityExceeded` and is carried.
- The real two-attempt cost was measured only on a fork with an uneven pool built for the test.
- The watcher's worst real `react` measured 150,909 against 900,000.

## README-ready operating caveats

Rewritten on 2026-11-30 to match the review and the containment pass.

> ### Pools, bases and depth
> - **The vault trades only pools with tick spacing at least 1,000 and fee at least 0.119 percent, with exit, buy and per-token slippage at most 5 percent.** It enforces this itself, and nothing can switch it off. One exit attempt then crosses at most one initialized tick. This does not promise that every exit fits the callback's gas (a costly token may not), and it says nothing about buys.
> - **At most 4 bases** over the vault's life; removed bases count. The vault enforces this.
> - **Completing in one sale:** your own liquidity giving a base-side virtual reserve of **at least 40 times the largest holding's cost** (the exposure cap, or a lower per-token cap), down to 10 percent below the price, in a pool with a **fee of at most 1 percent**. This ends if you raise the caps without deepening the pool, remove your liquidity, or the token rises from its buy price to about **3.9 times at a 0.3 percent fee, or 2.9 times at 1 percent** (computed; tested to double). An exit can then fill in part.
> - The deploy script refuses a pool or limits outside these, **at deploy and `check()` time only. The vault does not enforce the depth or the fee ceiling.**
> - **Roadmap, not built:** bound the number of initialized ticks one sale may cross, which would lift the pool restriction.
>
> ### Exits
> - **An exit can fill in pieces, or not at all.** What is not sold for a price reason, or because the swap failed, is asked for again **only when the leader next sells that token into the same base.** A sale into another base does not retry it. **After `CapacityExceeded` nothing is carried,** including amounts from earlier exits; `exitBacklog` then reads zero although you still hold more than your share, so **watch the `CapacityExceeded` skips.** If no later sale comes, the holding stays until you `withdraw`. `ExitResidual` reports a holding left after the leader is out (not after `removeToken`).
> - **Asking for more can sell less.** With uneven liquidity, a request too large for one sale can fall back to a stricter limit and sell about half of what a smaller request would have. While your pool meets the depth rule above, your holding fits one sale, and liquidity that others add cannot cause this.
> - **The slippage limit is measured against the pool price when the sale executes**, not against the leader's price. One partial sale at 5 percent slippage can move the pool price by about 9 percent. If nobody arbitrages it back, the next sale starts from the lower price. With the exit band on, this walk is stopped near the band; with the band off and no leader floor, it is not bounded.
> - **Someone adding liquidity can make a carried amount be dropped,** because nothing is carried after `CapacityExceeded`. Either by forcing a second swap attempt that does not fit, which needs a holding too large for one sale (the depth rule prevents that while it holds); or by putting one boundary on the exit's path, about 50,000 more gas, which matters only for a token so costly that the exit has less than that to spare, **even under the depth rule.** Measure each token's exit with such a position in place before allowing it. The third party gets its liquidity back.
> - **"As much as fits" is exact only when liquidity is even** along the price path. A sale never averages below the floor. An exit slippage at or below the total swap fee means no exit can fill.
>
> ### Positions can drift from the leader
> - **Moving the pool can get a real buy rejected.** Someone who pushes your pool outside the buy band just before a callback makes the vault reject a real leader buy and leave it untracked. Later leader sales then sell a larger share of your holding, up to all of it.
> - **A refused exit is not remembered once the leader buys again.** Exits refused because the vault is frozen, the pool or token is unsupported, the exit band blocks them, they are too small, or the leader swapped into another token are not carried. If the position is already zero, the next leader sale asks for everything, but only if no tracked buy comes first, including buys tracked while the vault is exit-only or frozen.
> - **A rejected fake exit still lowers the tracked position.** A later small sale can then ask for your whole holding.
> - **The tracked position can also be too high**, which makes your exits too small. Causes: fake buys inside the band, leader sales the watcher cannot see, and sales that are lost: a watcher pause (never replayed), either contract in debt (Reactive documents no delivery during debt; we have not verified it), a reverted or gas-starved callback, a token removed on the watcher, or a sale skipped as ambiguous. **After any outage, compare your holdings with the leader's.**
> - **`resetLeaderPosition` asks the next sales for everything, and it can leave you HOLDING MORE** than without it: the larger request can trip the stricter fallback, or run out of gas where a smaller sale would have fitted. **Do not use it while exits report `CapacityExceeded`; use `withdraw`.** It is still the only way to correct a position that is too high. It can also free cap room for a later buy.
> - **The thin-pool rule is a threshold, not a guarantee.** A buy is not judged by a pool whose base-side virtual reserve is below your per-trade cap. A narrow concentrated range passes it with well under 1 percent of that amount in real capital. **A very large per-trade cap** (as a way to switch the cap off) makes every banded buy untracked and skipped.
>
> ### Control and monitoring
> - **The vault owner and watcher owner are separate.** A watcher owner who is not you can pause or retire the watcher, drain its reserve or change the followed tokens. That cuts or changes your exit signals. Transfer both together.
> - The watcher's first owner is set in one step at deployment. Only later transfers are two-step.
> - **`health()` has blind spots.** The drawdown flag shows only after a buy has evaluated it, never in exit-only mode. An unconfigured base looks healthy with unlimited room.
> - **Alerts are not guaranteed.** Balances are checked only when a contract is called. A `coverDebt` that fails for lack of funds also rolls back its own alert. A contract already in debt may get no call that could warn you.

## Not done, and not verified

- **No independent or adversarial review of this pass.** It rewrites the exit path, the part that most needs one. PLAN.md step 5 includes it.
- **Scripts not updated:** the deploy script does not check pool depth; the soak driver does not know `ExitResidual`, `exitBacklog`, partial fills or the wider meaning of `GuardTripped` and `MarketUnfillable`.
- Demo pool depth not checked. Gas with real, heavier tokens on the two-attempt path not measured.
- **Gas exhaustion from very dense ticks** (for example tick spacing 1) is possible by reasoning and not tested.
- Debt blocking delivery is still only modelled by the tests, from Reactive's documentation.
- The crafted gate ran only as tests (local and fork, inside the suite), not live. No symbolic checks.

## Schedule

It is November 30 and the submission is December 5. Still to do: scripts, integration with an independent read of this pass, the redeploy with deep enough pools, live proofs, a short soak and the README. The soft freeze (about November 27) has passed, and PLAN.md's schedule table has not been re-planned.
