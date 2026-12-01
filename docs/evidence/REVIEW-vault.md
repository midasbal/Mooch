# Adversarial review: MoochVault

> **Curated copy.** This is an internal record. **Nothing here is an audit, and the code is not audited.** Where a record says "independent" or "reviewer", it means a separate internal review pass; no outside person or firm took part. The text below is the dated record as written. Removed from this copy: a local path with a session id.
>
> **Read with care:** It reviews the code as it stood on its date. Detection, exits and pool rules changed afterwards, and some findings were fixed later.

Scope: `src/MoochVault.sol` (969 lines) read in full, plus `src/libs/V4Swapper.sol`, `src/libs/SafeTransfer.sol`, `src/interfaces/IMoochVault.sol`, and `AbstractCallback` and `AbstractPayer` from `lib/reactive-lib-omni`. Method as in `REVIEW-watcher.md`. No source or committed test was changed, no git, no deploy, no live transaction.

Evidence: a scratch Foundry project OUTSIDE the repo, `<scratch>/vreview/` (symlinks to `src`, `lib` and `test/utils`; a copy of the committed vault suite plus `proof/ProofVault.t.sol`). Against the real v4 PoolManager: 12 proof tests (all pass, each demonstrating the stated behavior) and the full 122-test copy of the committed suite still passes on the unchanged source. Quoted numbers below come from those runs.

Severity is judged against the live settings: per-trade cap 0.01, open exposure 0.05, drawdown stop 0.01, breaker 3, buy tolerance 300 bps, exit tolerance 500 bps. Real backstops: owner `withdraw` (always reachable, only the owner), the curated allowlist, per-trade and exposure caps (buys only), the drawdown stop and breaker (buys only), and ungated exits.

## Bottom line

No path was found for a non-owner to pull funds out directly, to forge or replay a mirror, to corrupt a ledger through reentrancy, or to lock funds. Custody, callback authentication, dedup and the arithmetic hold up (section "What is safe, and what blocks the attack"). The real weaknesses are economic, not mechanical: **the exit is priced off the pool's own spot, so a sandwich is not bounded by the 5 percent tolerance (Finding 1), and the buy floor is whatever the leader reports (Finding 2)**. A cheap non-owner way to latch the breaker exists on thin or narrow-range pools (Finding 3). The rest are owner footguns and low-severity accounting limits.

## Findings, by severity

### 1. The exit's reference price is the manipulable spot, so the 5% exit tolerance does not bound a sandwich. Verdict: exploitable (economic). Severity: Medium, High on thin pools. Crown jewel 1.

Vector. `_mirrorSell` reads slot0 in the same callback (`_sqrtPrice`), computes `expectedOut` at that price and sets `minOut = expectedOut * (1 - exitSlippageBps)`. If an attacker has already moved the pool, the reference moves with it, so the swap passes while delivering a price far worse than the true one. The contract header states this ("does not defend against a front-run or a pool left manipulated"); what the header does not say is that the 5% therefore bounds nothing against an attacker.

Scenario. The vault holds inventory bought at 1:1. An attacker watches the leader's sell on Unichain (or its Lasna reaction, a second or so earlier), pushes the Base pool's price down, lets the vault's exit run, then reverses. The vault sells its proportional inventory at the manipulated price.

Evidence (P01, pool depth L = 1e24, fee 0.3%):
- Small inventory (1.0): attacker pushes 1e23, the vault gets 0.822 for 1.0 sold (loss 17.8 percent, more than three times the stated 5 percent tolerance). The attacker LOSES 5.7e20 net on that trade, because the round-trip fee on the push dwarfs a 1.0 inventory. So this is not profitable against tiny positions.
- Inventory 0.5 percent of pool depth (5e21): attacker pushes 2e22, the vault loses 4.45 percent (2.2e20) and the attacker nets +7.4e19. Push 8e22: the vault loses 14.8 percent (7.4e20) and the attacker nets +2.4e20.
- Push 6e23 (beyond the liquid range): `expectedOut` rounds to nothing and the exit is skipped as `ZeroSize`. So at the extreme the vault does not dump, but between "a few percent" and "price floor" it does.

Economics (the realistic bound). Moving the price by x costs roughly 0.3 percent of the push in fees each way and leaves arbitrage risk; the gain is up to x times the exited value. The sandwich therefore pays when the exit is more than roughly the pool fee (0.3 percent for fee 3000) of the pool's in-range liquidity. Against a deep pool and the live 0.05 ceiling it is unprofitable; against a thin pool (every testnet pool, any small-cap token a leader might trade) it is practical. Not bounded by the per-trade cap or the exposure ceiling at exit time (exits are ungated by design).

What bounds it. Loss is limited to the inventory being exited (itself limited by the exposure ceiling at cost, 0.05 live), the attacker's cost, and base block ordering. It cannot reach the owner's other funds.

Hardening (owner-configurable, off by default so unwinds are never blocked by default): add a second, wide floor to exits, `minOut = max(localFloor, leaderRatioFloor * (1 - exitLeaderWideBps))` with something like 25 to 30 percent. A leader-ratio reference cannot be moved from this chain, so it caps manipulation at the wide tolerance, while a true price gap of less than that still never blocks an unwind. Alternative: refuse to exit (skip, retry on the next leader sale, which the zero-position branch already supports) when the pre-trade price deviates from the last price the vault itself traded at by more than a stated bound. Document the pool-depth condition in the README.

### 2. The buy floor is entirely leader-supplied, so a buy has no local price defense. Verdict: hardening-worthwhile (economic). Severity: Low to Medium. Crown jewel 2.

Vector. `_leaderMinOut` uses only the payload's `amountBought / amountSold`. The comment correctly says the ratio cannot be moved from this chain by a third party, which makes buys safe against outsiders: with an honest ratio the guard trips (P02: an honest 1:1 buy into a pumped pool is refused). But a leader who reports a bad ratio (a real swap at a terrible price on the origin pool, or a leader that is also the LP) sets the floor itself, and the vault then buys at whatever the local pool shows, within the per-trade cap.

Evidence (P02). Local price pumped by an attacker; honest-ratio buy: `GuardTripped`. Leader fill reported as 1e18 base for 1e12 tokens: the vault spends the full 1.0 and receives 0.59 tokens at the pumped price (fair 1.0).

Bound. perTradeCap per buy, exposure ceiling in total, the drawdown stop on realized loss. Requires a leader that is adversarial or compromised AND a pool the attacker can move, so the realistic loss is a share of cap per trade. Hardening: a local sanity ceiling on buys too (reject a buy whose pool price is more than a wide band away from the leader's, in either direction, or from the last trade), which restores a local reference where the leader's is untrusted.

### 3. A pool left at its price limit wedges the vault and latches the breaker on a healthy vault. Verdict: exploitable on thin or narrow-range pools; hardening-worthwhile. Severity: Low to Medium (liveness only). Crown jewel 3.

Vector. `V4Swapper` swaps with a price limit of `MIN_SQRT_PRICE + 1` or `MAX_SQRT_PRICE - 1`. If the pool's price is already at that limit in the vault's direction, `PoolManager.swap` reverts `PriceLimitAlreadyExceeded`, which is a hard failure (not `BelowMinimumOut`, not out of gas). Hard buy failures grow the streak and latch the breaker; the owner must `resumeBuys`.

Evidence (P04). One attacker swap of 1e33 pushes the price to the limit through a ±6000-tick range; then three leader buys each report `SwapFailed` (reason 10), streak 3, `breakerTripped = true`. Exits (hard failures do not feed the streak on the sell path) report `SwapFailed` while the pool stays at the limit, then work again when it moves.

Cost to the attacker. Everything beyond the liquid range is free to cross, so the price of the attack is crossing the liquid range once and holding the position until the callbacks land, repeated per buy until the threshold. On a full-range pool with real depth this is prohibitive; on narrow-range or thin pools, cheap. Funds are never at risk: exits are ungated and withdraw is owner-only. It does require the owner to notice and resume.

Hardening. Pass the swap a tighter, relative limit than the absolute extreme (for example the pre-swap price moved by a bounded factor) so an extreme-price pool produces a guard skip rather than a revert; or classify `PriceLimitAlreadyExceeded` like a guard trip (not a streak increment).

### 4. A leader that is also the LP of the local pool can bleed fees through wash cycles, bounded only by the drawdown stop. Verdict: exploitable by the leader if `maxDrawdown` is 0; bounded when set. Severity: Low to Medium.

Vector. Each leader buy then sell makes the vault pay the pool fee twice (about 0.6 percent of the trade) plus impact; an LP that is the leader collects it. The leader pays only origin-chain fees, which it also earns back if it LPs there. Exits are ungated and buys are limited only by cap and exposure.

Evidence (P10). With the cap at 1.0 and `maxDrawdown` 1e16, two cycles realize a loss of 1.198e16 and the halt latches. At live settings (cap 0.01, drawdown 0.01, fee 0.3 percent) the bound is about 0.01 realized plus whatever sits unrealized, after roughly 160 cycles.

Bound. `maxDrawdown` (live: set); the check runs on the buy path and counts realized loss since the last resume. With `maxDrawdown = 0` (the documented "disabled") there is no bound. Recommend keeping it non-zero in any deployment and saying so in the README.

### 5. `maxDrawdown` above `type(uint256).max / 2` makes every buy revert the callback. Verdict: hardening-worthwhile (owner footgun). Severity: Low.

`_mirrorBuy` computes `-SafeCast.toInt256(maxDrawdown)`, which reverts for values above `int256.max`. `_setLimits` does not validate it. Evidence (P03): `setLimits` accepts `maxDrawdown = type(uint256).max`, then `mirror` reverts for a buy (and, because the whole callback reverts, nothing is recorded: the leader position is not advanced either). The header promise "never reverts for a business reason" fails here. Fix: validate `maxDrawdown <= uint256(type(int256).max)` in `_setLimits`.

### 6. Owner switches that silently block EXITS. Verdict: hardening-worthwhile. Severity: Low.

`setEnabled(false)`, `removeToken`, `removePool` and `removeBase` all stop exits as well as buys (P09: after `setEnabled(false)` a leader sale reports `Disabled`; after `removeToken` it reports `UnsupportedToken`; inventory stays). Meanwhile `_recordLeaderFill` keeps advancing `leaderPosition` (when the base is active), so the position drifts away from the vault's inventory while the switch is off, and the first sale after re-enabling is oversized (the clamp then sells everything). Funds are never stuck (owner `withdraw`), but "exits are never gated" holds only for the risk controls. Hardening: separate "pause buys" from "disable", and let removal stop buys only (an exits-allowed flag on the pool and token entries).

### 7. Position tracking limits that let the leader steer exit size. Verdict: safe against outsiders; hardening-worthwhile. Severity: Low.

- A second swap in the same leader transaction is a `Duplicate`, and its position change is never recorded (P07): `processed` is keyed by transaction hash alone, so the tracked position under-counts the leader after any multi-swap transaction.
- Leader holdings acquired outside tracked swaps (transfers, other venues, trades before the vault existed) are invisible, so a small real sale can be a full exit (P08: a sale of 1 percent of a 100x true holding sells 100 percent of the vault's inventory).
- A guard-tripped or failed exit still lowers the position (a documented v1 choice), so later fractions are oversized until a full exit realigns it.
None of these moves value to anyone but the market (exits are at the local price, subject to Finding 1). They make exit sizing leader-steerable, which is inherent in following a leader. Worth saying plainly in the README. A cheap improvement: key `processed` by (tx hash, log or pair index) if the watcher can supply it.

### 8. Non-standard allowlisted tokens. Verdict: safe against funds loss; behavior documented here. Severity: Low.

- Fee-on-transfer, small tax (P05, 0.5 percent): buys are measured by balance delta (inventory 0.992014 equals the vault's balance exactly, so the ledger is correct), but the sell cannot settle (the pool receives less than it is owed, the unlock reverts) and reports `SwapFailed` every time. Sells never feed the breaker, so nothing latches; inventory is stuck until the owner withdraws, and the clamp keeps ledgers consistent (P05 shows inventory and cost basis go to zero after withdraw). A tax above the 3 percent buy tolerance (tested at 10 percent) is refused at the buy by the guard.
- Rebasing down (P05): inventory above balance makes every exit a hard `SwapFailed`; `withdraw` re-clamps the ledgers.
- Return-false and revert-on-transfer: `SafeTransfer` reverts on false return and on an empty return from a non-contract; the swap fails as a hard failure (buys only latch the breaker).
- Reentrancy (P06): a hostile token whose `transfer` calls `mirror`, `withdraw`, `executeSwap`, `setEnabled` and `unlockCallback` during `take` and `settle`: 10 attempts, 0 succeeded (`NotAuthorized`, `NotOwner`, `NotSelf`, `NotPoolManager`). The swap itself then completes normally.
- Unusual decimals: refused at configure time (`DecimalsMismatch`, `DecimalsUnavailable`); the exit quote works in raw units and needs no decimals.
Backstop: a token must be allowlisted by the owner, and the gas-probe is the documented pre-listing check.

### 9. `_quote` can revert rather than skip at an extreme price with a very large inventory. Verdict: hardening-worthwhile, unproven. Severity: Low.

`FullMath.mulDiv(amountIn, 2^128 or 2^192, ratio)` reverts if the result exceeds 2^256: `amountIn` above about 3.4e38 at the price extremes. Only an attacker-set extreme price plus an enormous inventory reaches it, and the consequence is a reverted callback (no value moved, no event) rather than a skip. Wrap in a check that skips. Not reproduced.

### 10. Two small owner-surface items. Verdict: hardening-worthwhile. Severity: Info.

`transferOwnership` has no cancel (`ZeroAddress` rejects zero, so cancelling means pointing it at the current owner). `maxOpenExposure` counts cost, not value, so a rugged token's cost stays in exposure until its tokens are withdrawn (the owner can).

## What is safe, and what blocks the attack

- Access control on `mirror`. Two independent checks: `onlyServiceProvider` (`msg.sender` must be the callback proxy, immutable) and `onlyCallbackSender(reactive)` (the first argument must equal the bound watcher, immutable `_CALLBACK_SENDER`). Existing tests cover a wrong caller and a wrong watcher. The first argument is a placeholder the Reactive system overwrites with the sending contract's address, so a different reactive contract cannot present the watcher's address; this rests on the Reactive network's behavior (confirmed in the live runs, not provable here) and is the trust the README already names.
- Replay and double-mirror. `processed[leaderTx] = true` is set before any external call and before the enabled check, so a duplicate is a `Duplicate` skip even after a failure; a failed swap is not retried (a recorded v1 choice). The key is chosen by the watcher, not by a caller. A transaction with several swaps is the gap in Finding 7.
- Reentrancy. There is no reentrant surface: `executeSwap` and `unlockCallback` are gated to the vault and the PoolManager, `mirror` to the proxy, every state-changing owner function to the owner, and ledgers are only written after the swap returns (P06). A token reentering an owner function would need to be the owner.
- Custody. `withdraw` is `onlyOwner` and pays `owner`; the only other outflows are swaps into the PoolManager and the proxy's `pay`, which is `onlyServiceProvider` and bounded by the vault's native balance. The clamp loop shrinks cost basis in proportion with `mulDiv` and cannot divide by zero (it only runs when `inv > kept >= 0`); it is covered by the existing fuzz test. A reverting owner address blocks only native withdrawals and is fixed by transferring ownership.
- Accounting. All subtractions are floored or proven non-negative (`sold <= invBefore`, `released <= cb`, `total > released ? ... : 0`); PnL uses checked `SafeCast`; a partial fill uses the actual input measured by balance delta; donations to the vault only grow `room` (still capped) and are never sold, so they corrupt nothing.
- Exposure and window caps are enforced as minimums over the room, so a buy cannot exceed them; the tumbling-window double-spend is documented. The drawdown and breaker latches are evaluated before sizing.
- Gas. The 200k reserve plus the 75 percent classification keep the bookkeeping from being starved (committed capacity tests), and a deliberate gas hog produces a `CapacityExceeded` skip that does not feed the breaker.
- Arithmetic. The exit fraction saturates before `mulDiv`; `uint64(block.timestamp)`, the `uint128(-owed)` cast in the swapper (guarded by `owed < 0`) and `SafeCast` uses are safe; the only reachable overflow found is Finding 9.

## Recommended order

1. Decide on the exit reference (Finding 1): the one finding where a non-owner can extract value. A wide leader-ratio floor on exits, off by default, would cap it. Until then, state in the README that a pool shallow relative to the exit size is exposed to a sandwich beyond the tolerance, and list the pool-depth condition in the pre-listing checklist next to the gas probe.
2. Add the `maxDrawdown` bound in `_setLimits` (Finding 5, one line) and keep `maxDrawdown` non-zero in deployments (Finding 4).
3. Classify `PriceLimitAlreadyExceeded` as a guard trip or use a relative price limit (Finding 3).
4. Separate "pause buys" from "disable" and keep exits live on removal (Finding 6); consider a local ceiling on buys (Finding 2).
5. The rest are documentation and info items.

Items 2 to 4 change the vault ABI or behavior, so they belong in the single freeze-and-redeploy decision recorded in `ROADMAP-review.md`; only items 1 (documentation) and the monitoring need no redeploy.
