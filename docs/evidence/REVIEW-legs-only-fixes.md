# Review of the recommended fixes for the three gate findings

> **Curated copy.** This is an internal record. **Nothing here is an audit, and the code is not audited.** Where a record says "independent" or "reviewer", it means a separate internal review pass; no outside person or firm took part. The text below is the dated record as written. Removed from this copy: a local path.
>
> **Read with care:** It reviews the code as it stood on its date. Detection, exits and pool rules changed afterwards, and some findings were fixed later.

2026-11-20. Analysis only: nothing implemented, no source changed, no deploys, no git, no keys printed. To answer the width question I ran measurements (not fixes): five measurement tests added to `test/MoochLegsGate.t.sol` (`test_exitBand_A` to `E`, no policy assertions, 22 tests in the file now pass) on the real PoolManager, and a larger Unichain to Base divergence sample (scripts copied to `notes/script/coverage/`). The suite state is otherwise as in REVIEW-legs-only-gate.md.

## Verdicts

| # | Your fix | Verdict |
|---|---|---|
| 1 | Do not advance the tracked position on a band-rejected mirror, symmetric for buys and exits; re-check the token at confirmation | **Agree for buys, disagree for exits** (symmetry is the unsafe direction), and implement it as an undo, not a reorder. Not a full neutralisation: a near-market fake passes, bounded by the band. Re-check at confirmation: agree, low value |
| 2 | Make the R7 gate unconditional or reject unknown provenance | **Neither exactly.** Apply the band to every provenance except an explicit exemption list (today: the retired value 1), treat any unknown value as the weakest, and do not reject or revert |
| 3 | An exit band, sized from data, narrower than 25 percent, paired with exit-only mode | **Agree an exit band is the right backstop; disagree on the width (data supports about 20 percent, not near 5) and on the reasoning; exit-only mode does not close the trapped case, `withdraw` does** |

Two things you did not list that I think matter as much as the three: an exit band is a new way for someone to block the vault's exit (section 4a), and my own band sizing under-weighted the leader's price impact (section 6).

## 1. The hook mis-join and the tracked position

### What the proposed fix does

The gate showed the damage mechanism: `_recordLeaderFill` advances the tracked position before any check, so a rejected fake amount (1e27) still poisoned it, and a later real exit sold 0 bps. Your fix removes that for buys that the band rejects.

### Pressure test

| Case | With your fix |
|---|---|
| Absurd gift, band rejects the buy | Position not advanced: the lock-out is gone |
| Near-market gift (0.99e18 on a 1e18 swap), band passes | Still mirrored, and the position still advances by the fake amount. **Not neutralised**, but bounded: a payload inside the band is within 5 percent of fair for the real OUT amount, so the position is off by at most the band times the leader's own trade size. It does not accumulate into a lock-out |
| Band set to 0 by the owner | No protection. The README must say the position rule depends on the band |
| Gift of a third followed configured token Z | Pairs (OUT X, IN Z). If the gift amount is chosen to match Z's local market the band passes it, and the vault buys Z at the cap. The attacker pays the gift (about the swap's value), so it is uneconomic as theft, but it lets a hook author **choose which configured token the vault buys**. A residual, bounded by cap and exposure |
| Hook skim | Real flows, off-market, rejected by the band. Only a denial (a missed buy) |
| Hook makes real swaps ambiguous (extra legs) | Missed mirrors in that pool. A denial, bounded to the hostile pool |

### Can a hook craft a phantom exit?

**Not a harmful one.** An exit needs an OUT leg of the traded token Y from the leader, and a hook cannot cause the leader to send Y. What a hook can do is gift base X before the leader's real OUT of Y in a swap of Y for some third token: the pair (OUT Y, IN X) then confirms, with an attacker-chosen base amount. The leader really sold that Y, so the vault's proportional exit is the correct size; only the implied price is fake. That turns a token-to-token sale (today a visible `NotBasePair` skip) into an exit of the right size, which is benign. The exit band would reject it only if the fake price is far from market. So: no phantom exit by a hook can inflate the exit size; the exit fraction comes from the real OUT amount against the tracked position.

### Symmetry for exits is the wrong rule

You asked for "no band-rejected mirror changes tracked state" for buys and exits. I would make it asymmetric, with the direction chosen so that every error falls on the safe side:

- **Buys rejected by the band: do not advance the position.** The position is "what the leader holds, as far as the vault has been told". An error that over-counts (a fake amount) makes later exits too small, which is the unsafe direction. An under-count makes later exits larger than proportional, which is the safe direction. So when in doubt, do not count a buy.
- **Exits rejected by the band: still decrement the position.** If the exit was legitimate (a leader selling through a dislocation), the leader really sold; not decrementing leaves the position too high, so every later exit is undersized, and the error compounds. If it was a phantom, decrementing under-counts, which is the safe direction. A decrement on a blocked exit also leaves the vault with inventory and a tracked position of zero, which triggers the existing zero-position branch: the next leader sale of that token, however small, sells everything. That is the retry mechanism.
- **Consequence to document:** a buy rejected by the band never enters the tracked position, so a later real sale can be sized as a larger fraction of the vault's holding than the leader's true fraction. That over-exits, which is safe, and it should be stated.

### How to implement it (a design note, not code)

Reordering the position record to sit after the band check would touch every skip path, because the position is deliberately recorded before the disabled, wrong-leader, unsupported-token and size skips. A smaller change gets the same result: on a `RatioOutOfBand` skip of a buy, restore the position to the value already held in the fill (`leaderPosBefore`) and emit a corrective `LeaderPositionUpdated` so the event log stays truthful. One store, no reordering, every other skip path untouched.

### The re-check at confirmation

Agree, tiny, low value. Bounded already by the vault's own token allowlist.

### A residual I cannot remove at the watcher

The watcher streams logs and has no end-of-transaction signal, so it cannot see that a hook's gift IN leg is followed by the real IN. Waiting for the next event is not possible (it would need a periodic Reactive tick on every pending entry, billed per tick, and it would still not know the transaction ended). So the hook mis-join is bounded by the vault, not closed. The README should say the watcher cannot see hooks and a hostile hook in a pool the leader uses can distort one mirror within the band, the token chosen, or deny it.

## 2. The R7 provenance gate

Your two options: make it unconditional, or reject unknown provenance.

- **Rejecting unknown values is worse.** `IMoochVault.sol` says the callback carries a plain `uint8` precisely so that an older vault never reverts when a newer watcher sends a value it does not know. A reject turns every mirror of a newer watcher into a silent loss, a regression of that compatibility rule.
- **Fully unconditional is simplest and fails closed**, but it also applies the band to the retired value 1, which breaks about 150 existing vault unit tests that use odd leader ratios against provenance 1 (they would need the band set to 0 in the shared setup).
- **Better: a default of "apply the checks", with an explicit exemption.** In code terms: apply R7 and the exit band unless the provenance is in a short exemption list, which today holds only the retired value 1 (the strong, corroborated one, which no deployable watcher sends). Unknown values, 0, and any future value are treated as the weakest evidence, get every check, and do not revert. When you later add a second provenance, the decision to exempt it from a check is made by editing the list, which is a deliberate act, and the default for a forgotten value is the safe one. This also leaves the existing tests untouched.

Keep recording the provenance in events (unchanged) so a future stronger provenance can be audited.

## 3. The exit band

### Is an exit band the right instrument?

It is the only instrument available from on-chain evidence that discriminates at all, but **its discrimination on the exit side is weak**, and that changes the sizing. The data:

**Phantom exits, from real operations (239 exit-shaped pairs: 106 rebalance, 13 collect-and-add, 105 exit-direction zaps, 15 exit-direction donations).** Two populations:

- **Gross phantoms (rebalances and collect-and-add, 119 pairs; no swap in the transaction).** These are the 97 percent dumps. Their implied prices are wildly off market.
- **Swap-containing phantoms (zaps and donations, 120 pairs).** The leader really sold; the extra liquidity or donation only distorts the amounts. They are mostly near market (zaps, 105 of 105, sit below spot because the add consumes some of the output). They are mild, and mirroring them is nearly the right action.

**The sign matters and it works against a one-sided band.** 212 of 239 phantom exits (89 percent) print a price **below** the local spot (the leader "got less"): rebalances 80 of 106, collect-and-add 12 of 13, zaps 105 of 105, donations 15 of 15. Only 27 are above. And **every legitimate exit also prints below spot**, because a leader's own fee and price impact make its sale price worse than the spot. A band that only rejects "leader got more than the local spot" (the side where it would never block a legitimate exit) would catch only 27 of 239 phantoms (12.6 percent of the gross ones at 20 percent). So the band has to be two-sided, and on the low side it overlaps legitimate large exits.

### The legitimate exit divergence, measured

- **Cross-chain divergence:** 6,797 Unichain ETH/USDC swaps matched to the Base v3 pool over 190 windows across 12 days: p50 0.04 percent, p99 0.21, p99.9 0.48, p99.99 1.30, **max 2.25 percent** (one outlier above 2 percent; none above 5). The two directions are symmetric (selling ETH: p99 0.27, max 0.85; buying ETH: p99 0.22, max 0.65 in the first sample). A thin pair is worse: UNI/ETH p99 1.4, max 1.54.
- **The dominant legitimate source for exits is the leader's own price impact, not divergence.** On the real PoolManager a pool of 1e24 liquidity over ±6,000 ticks, a leader selling Y for X printed these prices against the (unmoved) local spot, as basis points of spot:

| Leader sells (as share of the pool's liquidity L) | Implied price vs local spot | Below spot by |
|---|---|---|
| up to 0.01 percent of L | 9,970 | 0.30 percent (the fee only) |
| 0.1 percent | 9,960 | 0.40 percent |
| 1 percent | 9,871 | 1.29 percent |
| 5 percent | 9,496 | 5.04 percent |
| 10 percent | 9,066 | 9.34 percent |
| 50 percent | 7,386 | 26.1 percent |

  A leader selling more than about 5 percent of a pool's liquidity prints more than 5 percent below spot **legitimately**. Real leader trades in the liquid pools are tiny against depth (the median ETH/USDC swap was 0.057 ETH), but leaders in thin long-tail pools are not, and a distressed exit is exactly when a leader dumps hard.

### The catch rate at candidate widths

Share of phantom exits beyond each width (either side). "Gross" is the 119 liquidity-only phantoms; "all" is the 239.

| Width | Gross phantoms caught | All exit-shaped pairs caught | A legitimate exit is blocked only if the leader sold about this share of the pool's liquidity or more |
|---|---|---|---|
| 2 percent | 98.3 % (117) | 88.3 % (211) | about 1.6 % |
| 3 percent | 96.6 % (115) | 84.9 % (203) | about 2.5 % |
| **5 percent** | **95.0 % (113)** | **81.6 % (195)** | **5 %** |
| 7.5 percent | 95.0 % (113) | 74.5 % (178) | about 7.5 % |
| 10 percent | 93.3 % (111) | 73.2 % (175) | 11 % |
| **15 percent** | **91.6 % (109)** | **65.7 % (157)** | **about 17 %** |
| **20 percent** | **88.2 % (105)** | **63.6 % (152)** | **about 28 %** |
| 25 percent | 84.9 % (101) | 57.7 % (138) | about 45 % |
| 40 percent | 81.5 % (97) | 53.6 % (128) | more than half the pool |

(The last column interpolates from the impact table; it assumes the local pool is not itself dislocated.)

**The curve is flat where it matters.** Going from 5 to 20 percent costs 6.8 points of gross-phantom catch (95.0 to 88.2) and moves the legitimate-block threshold from a 5 percent trade to roughly a 28 percent trade. Between 10 and 25 percent the catch only drifts from 93 to 85 percent. The remaining phantoms beyond that are the near-market ones, which no band catches and which mostly mirror a sale the leader really made.

### The number the data supports: 2,000 basis points (20 percent), configurable per base from 0 to 5,000

That is about 9 times the worst cross-chain divergence measured (2.25 percent) and several times the leader's impact on any trade smaller than a quarter of the pool, while still catching about 88 percent of the liquidity-only phantoms that cause the 97 percent dumps. I would not go below 1,000 (10 percent). My earlier lean of 25 percent is within the flat part of the curve; 20 percent is slightly better on both axes.

### Where I disagree with your reasoning, and why

You argued that a blocked exit is recoverable where a blocked buy is permanently missed, which argues for tighter. I think the asymmetry runs the other way:

- **The false block is concentrated in the worst moments.** A legitimate exit blocked by the band happens when the leader dumped hard or the markets dislocated. That is exactly when holding the asset costs the most. A missed buy costs an opportunity; a blocked exit in a crash costs real loss on a falling asset.
- **"Recoverable" means an operator.** The two recoveries are the next leader sale (which may never come, if the leader is fully out) or the owner calling `withdraw`. The second is a person watching, which is the thing the product claims not to need.
- **The cost of letting a phantom through is bounded and small.** A phantom exit leaves the vault flat at market, losing at most the 0.3 percent fee plus slippage inside the 5 percent exit tolerance, and it re-enters at the leader's next buy. A false block is unbounded in the other direction.
- **The data's own curve** says width costs little catch.

So the exit band should be wide enough that a legitimate block is very rare, which is the opposite of sizing it like the buy band.

### Exit-only mode does not close the trapped case

I want to correct this, because it matters for the design. The exit-only mode in the batch is a switch that **stops buys while exits are still mirrored**. It does not sell anything and cannot help a blocked exit. The owner's recourse for a blocked legitimate exit is `withdraw` (`MoochVault.sol:578`): it moves the vault's tokens to the owner at any time, whatever the price, and clamps the ledgers. That closes the "trapped forever" case in the sense that the owner is never locked out, but it requires the owner to act, and it hands them the tokens, not the base asset. The vault has no owner-callable sell. So:

- **A leader who fully exits during a genuine dislocation** leaves the vault holding, with the tracked position decremented to zero. There is no next sale to retry against, so the vault stays in the position until the owner withdraws. The wide band makes this rare; it does not make it impossible.
- **An optional closer, not for the batch:** an owner-only `unwind(token, minOut)` that sells the vault's inventory of a token on its own pool with the owner's floor, reusing the existing swap path. It would turn the manual recovery into a base-asset exit without leaving the non-custodial model, at the price of a new owner-triggered trading entry in a funds contract. I would defer it and say in the README that `withdraw` is the manual exit.

### The softened guarantee, stated honestly

Suggested README wording: *Exits follow the leader's sales and are priced against your own pool, so a price gap between chains does not stop them. One exception: when a swap is detected from the leader's transfers alone, an exit whose implied price differs from your pool's price by more than the exit band (20 percent by default, set per base, 0 turns it off) is skipped, because a liquidity operation that happens to move tokens the same way as a sale looks like a sale. The skip is visible as `RatioOutOfBand`. The tracked position still counts the leader's sale, so the next leader sale of that token (of any size) sells the vault's whole remaining inventory. If the leader has already left entirely, the vault keeps the position until you act: `withdraw` moves the tokens to you at any time. Set the band wider, or off, if you follow leaders in thin pools whose own trades move the price by more than that.*

## 4. Things I would add or change

### 4a. An exit band is a new way to block the vault's exit (new)

Today an exit always completes: it is priced off the vault's own pool, so no one can stop it by moving the price. A two-sided exit band compares the leader's price to the vault's **local spot**, which an attacker can move before the callback. Pushing the local pool 25 percent away (in either direction) blocks a legitimate exit. On a deep pool that costs real capital, but a thin local pool (and the vault's pool is the owner's choice) is cheap to move. The band makes the exit guarantee conditional on a manipulable number. The buy path already has this property (R7 can be forced to skip by moving the pool), which is harmless there. For exits it is not, and it is the strongest reason to keep the width generous and to tell owners with thin local pools to widen it or turn it off.

### 4b. My buy-band sizing under-weighted the leader's impact (correction to REPORT-legs-only.md)

The 5 percent R7 band was sized against cross-chain divergence and the leader's fee on liquid pairs, where trades are tiny against depth. The table in section 3 shows the leader's own impact is the dominant legitimate deviation: a leader buying more than about 5 percent of a pool's liquidity prints more than 5 percent worse and is skipped by R7. For liquid pools nothing changes. For the thin long-tail pools the leader sample actually traded, R7 at 5 percent will skip some legitimate large buys. The guidance should be: set each base's band to at least twice the largest leader trade as a share of the origin pool's liquidity, plus a few percent.

### 4c. The phantom direction is arbitrary

Which direction a liquidity phantom takes (a buy or an exit) depended on whether the base token sorted before or after the traded token: the local and fork runs split 94 and 106 against 104 and 96 for the same operations. So an LP-active leader can produce either, and both need a guard; the exit side is the more common outcome of the rebalances in these grids and also the unguarded one.

### 4d. Interactions with the existing risk controls

- **Drawdown stop.** A phantom exit realizes a loss (fee plus slippage) that counts toward the realized-loss stop (live limit 0.01 base), so an LP-active leader's rebalances can trip it and halt buys. Conversely a blocked exit keeps its loss unrealized, so the stop, which counts only realized loss, will not see a falling position that the band is holding. The exit band reduces the first and creates the second; the README should say the drawdown stop is realized-only and a blocked exit is outside it.
- **Exposure ceiling.** Inventory held by a blocked exit keeps its cost basis counted, so it occupies exposure room and can block new buys in other tokens up to the ceiling. Bounded, but visible.
- **Failure-streak breaker.** A band skip is not a swap failure and does not feed the breaker (tested for R7; the exit band must be built the same way).
- **The existing optional exit leader floor (`exitLeaderFloorBps`, off by default)** already refuses an exit whose leader price is far above what the vault can get. The new exit band's high-side half duplicates it, so the genuinely new protection is the low side.
- **Per-trade cap and window cap** do not apply to exits, which is why the phantom exit is the unbounded direction in size.

### 4e. Worth deciding explicitly: leader selection is the stronger control

Neither band stops a leader who actively manages liquidity in the followed pair. The coverage script that was planned can check a candidate leader's PositionManager mint, burn and modify history before the owner follows them, which removes the phantom source rather than filtering its output. I would put that in the README as the primary control and the bands as backstops.

## 5. Is there a better fix for phantom exits?

I looked for one and did not find an instrument with better discrimination from the evidence the contracts can see:

- **Exit size cap or "ungrounded exit" test.** The 97 percent dumps come from the sold amount exceeding the tracked position, which clamps to a full exit. But the same clamp fires for legitimate exits of holdings the vault was never told about (native-ETH buys are 16 percent of leader swaps in the leader sample), so size does not separate them.
- **A one-sided band (reject only a too-good leader price).** Catches 12.6 percent of gross phantoms. No.
- **Delaying or confirming.** The watcher has no end-of-transaction signal and the vault has no clock tick.
- **A pending-exit latch retried on later callbacks.** It would help only if the leader acts again, which is the case where the zero-position retry already works.
- **Pool-level exclusion of liquidity operations** (the review's option B). It closes the source for listed pools but brings back a pool subscription and the deliberate-drain vector, so it trades one problem for another.
- **Accept it.** The phantom exit is risk reducing and costs fees plus slippage, once per leader liquidity event. For a leader selected for not managing liquidity it may never happen. A wide band as backstop plus leader selection is a reasonable, honest position.

## 6. What I would build, and the decisions left to you

1. **Buys:** on a band skip, restore the tracked position to its prior value and emit the correction. (Agree with you for buys.)
2. **Exits:** never undo a decrement. (Disagree with symmetry.)
3. **Provenance:** apply the band and the exit band by default, with an explicit exemption list (today `{1}`); unknown values are the weakest; no revert. (Neither of your two options exactly.)
4. **Exit band:** default 2,000 basis points, per base, 0 to 5,000, legs-detected payloads only, two-sided, built so a band skip is not a failure and decrements the position. Document the softened guarantee and `withdraw` as the manual exit. (Agree on an exit band; the width is 20 percent, not near 5.)
5. **Confirmation re-check:** the one-line watched check. (Agree.)
6. **README:** the hook limitation, near-market phantoms pass, the real catch range, leader selection as the primary control, and the guidance for thin pools (widen R7 and the exit band, or turn the exit band off).
7. **Not now:** an owner `unwind`, a pool-level exclusion, a pending-exit latch.

**Decisions only you can make:** the exit band default (my number is 2,000; you may want 1,500 for less phantom exposure or 2,500 for less block risk, the curve is flat); whether the exit band is on by default or opt-in (I lean on, because the dump is the largest unguarded effect, but the manipulation risk in 4a is real for thin local pools); and whether you want the owner `unwind` for the batch.
