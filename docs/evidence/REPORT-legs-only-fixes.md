# Build report: the gate fixes, the exit band and the resized buy band

> **Curated copy.** This is an internal record. **Nothing here is an audit, and the code is not audited.** Where a record says "independent" or "reviewer", it means a separate internal review pass; no outside person or firm took part. The text below is the dated record as written. Nothing was removed.
>
> **Read with care:** Its figures of 670,000 gas delivered at an 800,000 request, and 520,000 at 650,000, are **wrong**: the vault receives about 612,700 and 465,000.

2026-11-20. Build and test only: no deploys, no git, no live transactions, no keys printed, README untouched. Files changed: `src/MoochVault.sol`, `src/MoochWatcher.sol`, `test/MoochVault.t.sol`, `test/MoochWatcher.t.sol`, `test/MoochIntegration.t.sol` (unchanged this pass, still green), `test/MoochLegsGate.t.sol` (30 tests), the fork gate `test/fork/MoochLegsGateFork.t.sol` (the same 30 on the real Base Sepolia PoolManager). Full suite: **293 passed, 0 failed** (7 integration, 56 watcher, 30 crafted gate local, 165 vault, 30 crafted gate on the fork, 5 fork on the real pair). Mutation: **28 mutants run, 28 killed, 0 survivors**; the sources were restored byte for byte after each run.

## 1. What was built

| # | Change | Where |
|---|---|---|
| 1a | A buy rejected by the band is **undone** in the tracked leader position (restored to the stored prior value, with a corrective `LeaderPositionUpdated` event). An undo, not a reorder | `_undoLeaderBuy`, called from `_mirrorBuy` |
| 1b | An exit skipped by the band **still decrements** the position (no undo): the leader did sell, and under-counting is the safe direction | `_mirrorSell` (nothing is restored) |
| 1c | At confirmation the watcher re-checks that both tokens are still followed | `MoochWatcher._tryConfirm` |
| 2 | The bands apply to **every provenance except an explicit exemption list holding only the retired value 1**. Unknown values (0, 2, 3, 255, a future one) get the bands, and nothing reverts | `_bandsApply` |
| 3 | **Exit band**, the exit analog of R7: two-sided, per base, default **2,000 bps**, on by default, owner-tunable with `setExitBand`: 0 turns it off, otherwise 1,000 to 5,000 (a non-zero value below 1,000 is refused) | `exitBandBps`, `setExitBand`, `_mirrorSell` |
| 4 | **Buy band resized** from 500 to **2,000 bps** per base (section 2), still tunable 0 to 5,000 with `setRefBand` | `REF_BAND_DEFAULT_BPS` |

Skip reason: both bands report `RatioOutOfBand` (19, unchanged). A band skip never feeds the failure-streak breaker. The default is set when a base is first configured and is never reset by re-configuring an existing base (tested). The contract notes carry the full description, including the softened completion guarantee and the sizing data.

One reading to confirm: "not below 1,000" is implemented as "0 (off) or at least 1,000". If you want the exit band impossible to switch off, change the zero case; I kept it switchable because the review's guidance for thin local pools is to widen it or turn it off.

## 2. The buy band: the number and its data

**Number: 2,000 basis points (20 percent), the same as the exit band.**

### The data

Three sources, all measured on real v4 operations or mainnet swaps:

1. **Cross-chain divergence** (unchanged): 6,797 Unichain ETH/USDC swaps matched to the Base pool over 190 windows: p99.9 0.48 percent, p99.99 1.30, max 2.25.
2. **The leader's own price impact**, which the 5 percent band under-weighted. A leader buying Y with X in a pool of liquidity L printed these prices against the local spot (percent below spot): 0.1 percent of L, 0.31; 1 percent, 1.29; 2 percent, 2.25; 5 percent, 5.04; 10 percent, 9.34; 20 percent, 16.88; 30 percent, 23.26; 50 percent, 26.14. A leader trade of about s percent of the pool's liquidity prints about s percent worse (a little less above 10 percent).
3. **Phantom buys against candidate widths** (real operations, buy-shaped pairs: 96 from rebalances, 7 from collect-and-add, 105 from zaps, 15 from donations):

| Band | All phantom buys rejected | Liquidity-only phantoms rejected (rebalance and collect, 103) | Largest notional overstatement among passing zaps / donations |
|---|---|---|---|
| 5 percent | 81.2 % (181 of 223) | 96.1 % | 2.7 % / 1.0 % |
| 10 percent | 73.1 % (163) | 96.1 % | 6.8 % / 10 % |
| 15 percent | 65.0 % (145) | 94.2 % | 13.6 % / 10 % |
| **20 percent** | **63.7 % (142)** | **92.2 %** | **13.6 % / 20 %** |
| 25 percent | 57.4 % (128) | 88.3 % | 27 % / 20 % |
| 30 percent | 52.9 % (118) | 84.5 % | 27 % / 20 % |

### What each width false-blocks, and what it lets through

| Band | A legitimate leader buy is false-blocked when it is about this share of the origin pool's liquidity | Phantom residual |
|---|---|---|
| 5 percent (old) | 5 % | rejects 81 % of phantom buys, but the vault misses every leader buy above 5 % of a pool |
| 10 percent | about 11 % | 73 % rejected |
| 15 percent | about 17 % | 65 % rejected |
| **20 percent (new)** | **about 25 %** | **64 % rejected; 92 % of liquidity-only phantoms; the rest are mild** |
| 25 percent | about 43 % | 57 % rejected |

**Why 20 percent.** The old 5 percent false-blocked any leader buy of more than about 5 percent of a pool's liquidity, so on thin pools the vault missed the leader's largest conviction buys. 20 percent moves that threshold to about a quarter of the pool, which is beyond any realistic leader trade, and the cost is on the phantom side only: the residual passers are almost all **swap-containing phantoms** (a real swap plus a liquidity add or a donation), market-priced, with a notional overstated by 2.8 percent on average and 14 to 20 percent at worst, and every buy is also clipped by the per-trade cap, the exposure ceiling and the window cap. The gross phantoms (no swap at all) stay caught at 92 percent by the band plus the existing leader-ratio floor (together 98 percent in the gate re-run, section 5). The curve is flat between 10 and 20 percent for those, which is why I did not stop at 15.

**The residual, stated plainly.** Doubling the width roughly doubles the share of phantom buys that pass (18 percent of buy-shaped phantoms at 5 percent, 34 percent at 20 percent on this grid, section 5), and they now include zaps and donations of about 14 to 20 percent. I accept that because those mirror a trade the leader really made at a plausible price, capped. If you want the opposite trade (more catch, more missed large buys), 1,500 is the alternative and the table above shows its cost. Per base the owner sets it between 0 and 5,000; the guidance in section 9 tells them how.

## 3. The exit band against the crafted phantoms

The gate's phantom exits, re-run on the fixed system (local PoolManager, with the real Base Sepolia PoolManager in brackets):

| Phantom exits | Exit-shaped pairs | **Blocked by the exit band** | Mirrored (was) |
|---|---|---|---|
| Rebalances (384 cases) | 106 [96] | **90 (84.9 %) [86, 89.6 %]** | **14 [8]** (was 104 [94]) |
| Collect-and-add (24 cases) | 13 [7] | **13 (100 %) [7, 100 %]** | **0 [0]** (was 13 [7]) |
| **All** | **119 [103]** | **103 (86.6 %) [93, 90.3 %]** | **14 [8]** (was **117** [101]) |

- **88 percent fewer phantom exits are mirrored** (117 to 14; on the fork 101 to 8). The 2 exit-shaped rebalance pairs that were neither blocked nor mirrored were skipped for other reasons.
- **What still passes is market-priced:** all 14 remaining mirrored phantom exits printed within 25 percent of the local spot (none beyond), 8 of them more than 5 percent off, i.e. inside the 20 percent band by construction. They are the near-market phantoms no band can catch. Their size can still be large (mean 94.7 percent of inventory on the 14), so the residual is a market-priced exit, not an off-market dump.
- The sign analysis in the fixes review is why the band is two-sided: 89 percent of phantom exits print below spot.
- The mutation run confirms both directions of the band are enforced (mutant E9, a one-sided band, is killed).

## 4. Position tracking on blocked buys and exits

All tested at the vault level and, for the hook cases, end to end on the real PoolManager.

| Case | Result |
|---|---|
| A buy the band rejects (ratio 0.5, 0.2, 100 times) | Position **unchanged**; balances, inventory, exposure, window and the breaker streak untouched |
| The corrective event | Two `LeaderPositionUpdated` events for the transaction: the record (`before` to `before + amount`) then the correction (`before + amount` back to `before`), so the log shows both |
| An absurd rejected buy, then a real exit of half | The vault sold **half** of its inventory (within 1 percent), not 1 percent |
| **Hook huge gift (1e27)** on the real PoolManager | The band rejects the buy, the position is **restored**; a later real exit of half the position sold **4,999 bps** of the inventory. **Before the fix it sold 0 bps** |
| A near-market hook gift (0.99e18 on a 1e18 swap) | Still passes the band and the position moves by the fake 0.99e18. **Not closed, by design:** bounded by the band times the trade size (the residual stated in the review) |
| A blocked exit | The position still decrements to the leader's true remaining holding; the vault keeps its inventory |
| The next leader sale after a blocked full exit | The existing zero-position branch sells the **whole** inventory even for a dust sale (tested with a 1e12 sale): the retry mechanism |
| The leader fully exits during a dislocation (no later sale) | Nothing sells; the owner recovers with `withdraw`, which moves the tokens at any time (tested) |

## 5. The gate, re-run on the result

Crafted fork test on the real Base Sepolia PoolManager and on the vendored one: results agree where token order does not matter.

- **Exit band holds:** section 3.
- **Phantom buys (buy-shaped pairs reaching the band; local, fork in brackets), at the new 20 percent band:**

| Phantom | Buy-shaped | R7 rejects | Leader floor | **Passed** |
|---|---|---|---|---|
| Rebalance | 94 [104] | 86 [90] | 6 [12] | 2 [2] |
| Zap | 105 | 45 | 0 | 60 (notional overstated mean 2.8 %, max 13.6 %) |
| Collect-and-add | 7 [13] | 7 [13] | 0 | 0 |
| Donation | 15 | 2 | 0 | 13 (mean 2.8 %, max 20 %) |
| **All** | **221 [237]** | **140 (63.3 %) [150]** | **6 (2.7 %) [12]** | **75 (33.9 %) [75]** |

  The liquidity-only phantoms (rebalance and collect-and-add, 101 buy-shaped) are stopped 98 percent of the time (R7 plus the leader floor), with 2 passing. The tuned rebalance still passes at L_new = 51 percent of L_old (4 of 50 in the scan now, because the band is wider); a deliberate leader can always do that, as before. The cross-operation join of two symmetric liquidity operations still passes at a ratio of 1.0000.
- **Provenance:** the default closes the bypass (section 6).
- **Hook cases:** section 4. The third-token gift still pairs and, if that token were configured, would be a phantom buy of it at the cap; the skim is still rejected.
- **Interleaved legs** (first pair only, in both log orders; two different pairs; one unlock with two OUT tokens ambiguous): unchanged and passing.
- **Positive cases, buys and exits:** a normal buy (clipped to the per-trade cap) and a normal sell (an exit), a real two-pool multi-hop and a fee-bearing swap all mirror the leader's **exact legs** on both PoolManagers. The normal sell passes the exit band by construction (its price is within 0.3 percent of spot).
- **Gas** (fork, real PoolManager): first buy 333,866, proportional exit 209,851 (3.7k more than before for the exit band), worst `react()` 148,682; all inside the 520k callback budget.

## 6. Provenance result

Every callback the watcher requests carries provenance 2 (decoded from two real runs). The vault's behaviour for an off-market buy (ratio 0.05):

| Provenance | Before | Now |
|---|---|---|
| 2 (legs) | rejected | rejected |
| 1 (retired) | executed | executed (the explicit exemption) |
| 0, 3, 255 (unknown) | **executed (the bypass)** | **rejected, no revert** |

The same holds for exits (tested for 0, 3, 255). The bypass is closed; the exemption list is one line to extend when a stronger provenance is added.

## 7. Mutation result

28 mutants scoped to the changed code, relevant tests only (vault mutants rerun the R7, exit band, provenance, limits and construction tests; watcher mutants the watcher suite). **All killed; the sources were restored byte for byte after each run.**

- **Provenance:** the old equality gate (killed by the unknown-provenance tests); no exemption at all (killed).
- **Position tracking:** no undo on a rejected buy; the undo restoring the wrong value; no corrective event; and **the symmetric rule on exits** (an undo of a blocked exit), all killed.
- **Exit band:** never applied; reading the buy band; comparing the leader's whole notional instead of the amount sold; no floor; an off-by-one maximum; accepting unknown bases; no default on a new base; one-sided; skip reason wrong. All killed.
- **Buy band default** back at 5 percent (killed); the shared band arithmetic (upper edge, lower edge, band off, both signs, the per-unit spend, the base check, the missing default): all killed again against the updated tests.
- **Watcher re-check:** removed entirely, OUT token only, IN token only: all killed by the new test, which covers both orders.
- Logs: `mutation-legs-fixes.run1.jsonl` (the 18 new mutants), `run2-arith.jsonl` (8 reruns of the band arithmetic), `run3-reasons.jsonl` (the two skip-reason mutants); runner `script/mutate_legs_fixes.py`.

## 8. What changed in behaviour that you should know about

- **A band skip on a buy is now invisible to the leader position,** so a later real sale can be sized as a larger fraction of the vault's holding than the leader's true fraction. It over-exits, which is the safe direction. Documented in the contract notes.
- **The exit guarantee is softened,** as agreed: with the exit band on, a legs-detected exit more than 20 percent from the local spot is skipped. The rare trapped case (leader fully out during a dislocation) is recovered with `withdraw`.
- **The exit band makes the exit depend on the vault's local spot,** which can be moved. On a thin local pool it can be cheaply blocked. Owners with thin pools should widen it or turn it off (section 9).
- **Buy-band widening roughly doubled the share of phantom buys that pass** (zaps and donations), in exchange for not missing the leader's large buys. The residual is capped and mild.

## 9. README changes this now requires (README not edited)

1. **The narrowed detection claim.** Replace the corroboration paragraph (How it works step 2 and the Swap-log language) with: Mooch mirrors a leader's net exchange of one followed token for another against the Uniswap v4 PoolManager within one transaction: exactly one OUT log and one IN log, directly against the PoolManager, amounts as actually paid and received after fees. It is not independently verified as a swap. State what it guarantees (no stranger can trigger it; direction and amounts are the leader's net flows; more than one token on a side is never mirrored) and what it does not (a leader's own liquidity operations that net to two legs; a hook's injected leg; legs that arrive after the first pair are ignored; aggregator routes seen only through their v4 slice; followed tokens only).
2. **Drop "Nothing is silent."** Native-ETH swaps, custody-forwarder swaps and other venues are silent skips with no event. What is reported: an ambiguous topology (`Skipped(Ambiguous)` on Lasna), a paused drop, and every vault skip. List `RatioOutOfBand` (19). Remove the `NativeLeg` and `UnwatchedToken` mentions.
3. **The two bands and their defaults.** Buy band 20 percent, exit band 20 percent (minimum 10 percent when on), both per base, both on by default, both tunable (`setRefBand`, `setExitBand`; 0 turns off). Explain that they compare the leader's implied price with the vault's own pool, that they are backstops and not proofs, and that a phantom inside the band passes. Give the measured catch: liquidity-only phantoms 98 percent (buys, with the leader floor) and about 88 percent of exits blocked, swap-containing phantoms pass more often and are mild and capped.
4. **The softened completion guarantee,** in the words from REVIEW-legs-only-fixes.md: exits otherwise always complete; a legs-detected exit more than the band from the local spot is skipped and visible; the leader's sale still counts in the tracked position, so the next leader sale of the token (any size) sells the whole inventory.
5. **The rare trapped-exit edge,** recovered with `withdraw`: if the leader has already left entirely there is no later sale to retry, the vault keeps the position, and `withdraw` moves the tokens to the owner at any time at any price. There is no owner sell (an `unwind` is deferred and should be listed on the roadmap).
6. **Leader selection as the primary control.** The bands are backstops. Before following a leader, check their liquidity-provider history (position mints, burns and modifications in the configured pairs) with the coverage script; a leader who manages liquidity in the followed pair is the source of phantoms. Note that which direction a phantom takes depends on token address order, so both are possible.
7. **Owner guidance for thin local pools and thin origin pools.** The exit band compares to the vault's own pool spot, which an attacker can move cheaply on a thin pool, so widen the exit band or turn it off there. For both bands, size to at least twice the leader's largest trade as a share of the origin pool's liquidity plus a few percent (a leader trade of s percent of the pool's liquidity prints about s percent worse), and measure the divergence on the chain pair.
8. **The hook limitation.** The watcher cannot see hooks; a hostile hook in a pool the leader swaps in can pair a gifted leg with the leader's own, choose which configured token the vault buys, deny a mirror, or move the tracked position within the band; the band and the position undo bound it, they do not remove it.
9. **Position tracking semantics.** The tracked position is "what the leader holds, as far as the vault has been told": a buy rejected by the band is not counted (so later exits can be larger than proportional); a blocked exit is counted. Update the Operating caveats and the exit description.
10. **Origin finality caveat** is unchanged. **The reserve-economics paragraph:** the watcher subscribes only to the leader's pinned legs; there is no pool-wide subscription, so a stranger's swaps cost the watcher nothing, and the deliberate-drain vector and the busy-pool burn are gone.
11. **v1 scope:** multi-hop leader swaps are mirrored (as net legs) when the endpoints are a base and an allowlisted token; the hookless statement applies to the vault's own pools only; the origin pool can be hooked.
12. **Live evidence and addresses:** the whole "Live testnet evidence" section describes the old watcher and vault and is stale until the pair is redeployed (the watcher constructor and ABI changed; the vault gained `setRefBand` and `setExitBand`). Update the deploy and verify commands (no pool setup).
13. **Coverage section:** replace the leader coverage figures with the legs-only ones (29.7 percent against 26.1 percent for leader-like wallets, 39.5 against 37.5 percent chain-wide) and keep the median-leader line.
14. **Roadmap:** list the owner `unwind` (deferred), per-pool exclusion of liquidity operations (rejected for now, with the reason), and native-ETH exit-follow.

## 10. Gates status

| Gate | Status |
|---|---|
| Crafted fork test on the fixed system | Done: exit band, position undo, provenance default and the positive cases all hold |
| Mutation over the changed money-path functions | Done: 28 of 28 killed |
| Larger replay of two-sided flows without Swap logs | Still open (the first pass of 149 transactions stands) |
| Live proof on a redeployed pair | Not started |
| README | Not edited, per instruction; the list above is the work |
