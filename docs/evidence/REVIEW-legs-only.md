# Adversarial review: legs-only detection

> **Curated copy.** This is an internal record. **Nothing here is an audit, and the code is not audited.** Where a record says "independent" or "reviewer", it means a separate internal review pass; no outside person or firm took part. The text below is the dated record as written. Removed from this copy: a local path.
>
> **Read with care:** It reviews the code as it stood on its date. Detection, exits and pool rules changed afterwards, and some findings were fixed later.

Design and data only, 2026-11-20. No contract changes, no deploys, no git, no keys. Source re-read: `MoochWatcher.sol` (`_addToken`, `react`, `_load`, `_onTransfer`, `_tryConfirm`), `MoochVault.sol` (`mirror`), DESIGN-accumulation.md, the Reactive `LogRecord`. Data: Unichain mainnet receipts and logs collected for RESEARCH-leader-coverage.md, plus a new 40-window population scan of every PoolManager liquidity, donate and non-swap transfer flow (scripts in `notes/script/coverage/`).

## Verdict

**Legs-only is sound to build to the vault's bar if, and only if, the claim is narrowed and one specific hole is closed or accepted on the record.** I could not break it with any third party, with any gift, or with any real receipt. I can break it with the leader's own liquidity operations, and that break is craftable, so "never mirror a phantom" cannot be promised from the legs alone.

- **What holds.** No stranger can cause a false confirmation: a confirmation needs a leader-to-PoolManager leg and a PoolManager-to-leader leg in one transaction, and a stranger cannot place a transfer into the leader's transaction. In 1,404 transactions with leader PoolManager legs (42 wallets) every pair-shaped transaction contained swaps whose flows explained the legs (exactly, within 0.02 percent of router fees, or as the v4 slice of a multi-venue route), and zero were liquidity operations. In a chain-wide scan of 149 liquidity, donate and non-swap PoolManager transactions (40 windows), **zero** had a counterparty with the swap-shaped pair.
- **What breaks it.** The leader's own `modifyLiquidity` operations can net, inside one unlock, to exactly one token out and one different token in (a rebalance, a collect-and-recompound, a swap-plus-add zap with leftovers, a donate netted against a swap). Legs alone cannot tell that from a swap. Only the leader can produce it, nobody did in the data, and its worst result is a bounded mis-sized trade. It is real, and the old corroboration was immune to it.
- **My call:** build it, with the narrowed claim in section 5, and choose between two ways of handling that hole (section 6). Pure legs-only (no pool subscription) is the only variant that also removes the deliberate-drain vector; the exclusion subscription closes the hole for listed pools but brings back a smaller drain surface. Coverage does not fall: legs-only detects 39.5 percent of chain-wide swap transactions against 37.5 percent for the corroborated rule, and 29.7 percent against 26.1 percent for leader-like wallets, because netting catches multi-hop routes and fee-bearing swaps that the exact-amount join rejected.

## 1. What legs-only actually is

The watcher already subscribes the two pinned legs per watched token (`_addToken`, `MoochWatcher.sol:336-337`): `Transfer` with leader as `from` and PoolManager as `to` (OUT), and the reverse (IN). `_onTransfer` accumulates them per transaction in `_table[txHash % 1024]`: the first OUT sets `tokenOut` and `amountOut`, a second OUT of the same token **sums**, a second OUT of a different token marks the entry AMBIGUOUS; the same for IN. `_tryConfirm` then requires `HAS_OUT`, `HAS_IN`, `HAS_FLOW` (the Swap log flow), distinct tokens and exact equality of flow and legs, and requests the callback.

Legs-only deletes `HAS_FLOW`, the Swap subscription and `_onSwap`. The confirmation becomes: both legs present, distinct tokens, not ambiguous. Two properties of the existing code carry over and matter below:

1. **Confirmation fires at the first moment both legs are present.** The watcher cannot know a transaction has ended. Anything that arrives afterwards is ignored (`DONE`).
2. **The legs are netted by the PoolManager's flash accounting.** The settle and take amounts are the net deltas of everything the leader's router did in the unlock, not per-operation amounts.

## 2. Evidence base

| Corpus | Size | What it is |
|---|---|---|
| Leader-like wallets (D1) | 42 wallets, 1,404 transactions with leader PoolManager legs, 1,340 swap-like | 7 days, every outgoing transaction. Includes 258 transactions with ModifyLiquidity and no swap (liquidity managers) |
| Chain-wide swap sample (S1) | 2,400 of 39,844 swap transactions | uniform sample, 80 windows over 30 days |
| Population scan | 40 windows of 1,000 blocks: 14,130 swap transactions, 145 with ModifyLiquidity (356 logs, 1.9 percent of swap logs), 2 with Donate, 126 PoolManager-leg transactions with no swap log, 11 swap plus ModifyLiquidity | every non-swap PoolManager flow, 149 receipts read |

Order of the legs in leader transactions that trigger the pair rule (O = leader to PoolManager, I = the reverse): OI 246, **IO 229**, OIOI 10, OIO 1, OII 1. Take-before-settle is as common as settle-before-take, so the watcher must (and does) accept either order.

## 3. The vectors

### V1. The leader's own liquidity operations netting to a pair  **(the hole)**

How a pair can arise without a swap. In v4 all of a leader's actions inside one unlock are netted per currency, and only the net is settled or taken. A position rebalance (decrease the old position, mint a new one) with currency deltas of opposite sign produces `Transfer(leader to PM)` of one token and `Transfer(PM to leader)` of the other: exactly the pair, and no Swap log exists. The same holds for: collect fees then add liquidity; a zap that swaps and adds with a leftover returned (OUT of A for the swap and the add, IN of B for the leftover: the legs read as a swap of A for B with amounts that never occurred as a swap); and a donate netted against a swap.

- **Craftable by:** the leader only, in its own transaction, with a PositionManager batch that closes each currency separately. Not craftable by a stranger: positions need ownership or approval, and any transfer the stranger adds lands in the stranger's transaction, not the leader's. (A contract the leader has approved can emit `Transfer(leader to PM)` through `transferFrom`; that is theft of an approved balance, which the old rule did not stop either, since the attacker can produce a matching Swap log.)
- **Observed:** none. 258 leader transactions with ModifyLiquidity and no swap: none triggered the pair rule. In the population scan the leg shapes of ModifyLiquidity transactions were one-sided (0 out and 1 in, 1 out and 0 in, 0 out and 2 in) or two tokens each way, never one out and one in of distinct tokens. In the population scan, 145 ModifyLiquidity transactions including 15 with both an add and a remove: **0** pair-shaped counterparties. Five swap-plus-liquidity counterparties looked like one token each way, and all five were the same token on both sides. Rule of three: the true rate among these transactions is below about 2 percent at 95 percent confidence.
- **Why the data does not settle it.** A zero here is a frequency, not a proof, and the sample has no rebalancer that happened to net to a pair. The topology is constructible, so the design must handle it, not rely on its rarity.
- **Consequence if it happens:** a non-trade mirrored as a buy or an exit, sized by the netted amounts, with a ratio that is not a market price. Bounded by the per-trade cap, the exposure ceiling, the dual buy floor and the drawdown stop; recoverable by `withdraw`.
- **Guard:** only an independent signal can separate it (section 4, rule R5), or a documented precondition (the leader does not provide liquidity in the configured pairs).

### V2. Phantom joins in multi-operation transactions

| Shape of the transaction | What legs-only sees | Verdict |
|---|---|---|
| Swap A to B then B to C (multi-hop) | OUT A, IN C; B nets to zero | **Caught correctly.** 98 of 98 such transactions in D1 had legs exactly equal to the net of the swap flows. This is multi-hop detection for free and it is economically right |
| Two swaps of the same pair | sums of both | Correct totals; same as today's summing |
| Two independent swaps A to B and C to D | two tokens per side | AMBIGUOUS, skipped |
| Swap A to B then B to A | at most one token, one side | No pair, skipped |
| Swap A to B plus an LP add paying A and B | OUT A (swap plus add), IN B (swap minus add) | **Phantom amounts** (V1 family) |
| Partial fill with a refund of the input | A on both sides, plus B | Two tokens on a side, skipped. None in 475 clean-leg transactions |
| Aggregator that splits across v3 and v4 | the v4 slice only | Real swap, **partial notional**. The same happens today (the slice equals the v4 Swap flow). 34 of 2,400 chain-wide, 8 of 1,340 for leaders |
| Two pairs in sequence, OIOI | confirms on the first OI | Mirrors the first swap with its true amounts and misses the second. 10 of 469 pair triggers. Same as today |
| OUT, IN, then a second OUT | confirms on the first pair, ignores the late leg | **Understated amount** (the sum is incomplete at confirmation). 2 of 469 (OIO, OII). Same as today, where the partial sum also equals the partial flow |

Interleaved legs cannot be fixed inside the log model: there is no end-of-transaction signal, so the guard "exactly one log per side" can only reject extra logs that arrive before the confirmation. A leader can craft a transaction whose second leg follows the first pair; the effect is a real but understated swap, never a different direction. Today's rule has the same property.

### V3. Base and token classification

Robust, because the vault already does it from addresses alone. `mirror` computes `soldIsBase = bases[tokenSold].active` and skips unless exactly one side is a configured base (`MoochVault.sol:607`), then looks up the token and its pool config. With no Swap log nothing about a pool is needed at the watcher. Direction is unambiguous (OUT token is the base means a buy). Both bases, or neither, or an unconfigured token, is a visible `Skipped`. One caveat: pool identity is lost, so hooked origin pools are no longer refused by the watcher (`_addPool` reverts `HookedPool` today). A hook cannot fake a leg, since legs are the real movements, and extra hook transfers add a token to a side (skipped), but it is a behaviour change to document. In the data legs-only newly detects 3 direct swaps in D1 and 2 in D5 that sit in hooked or native-currency pools.

### V4. Fill ratio

Exact, and better than today. The ratio is `legs IN / legs OUT`, what the leader actually paid and received. Swap-log amounts omit router fees: 14 transactions in D1 and 2 in the chain sample are rejected today as "amount mismatch" because the OUT leg is 0.01 to 0.02 percent above the pool's paid amount, and legs-only mirrors them with the true numbers. A refund of unused input (partial fill) puts the input token on both sides and is skipped, so it never reaches the ratio.

### V5. Accumulation table, dedup and what dangles

- **Still correct from legs alone:** the log-index dedup, the block-hash re-inclusion reset (it keys on any log of the transaction), the done flag and the paused-floor logic do not depend on Swap logs. Two logs per leader swap fill one entry.
- **A gain:** with no pool-wide subscription every log that reaches `react` is a leader leg, so a stranger can no longer aim logs at a table slot to evict or pollute an entry. The table could shrink.
- **To delete, or the code lies:** `SWAP_T`, `_onSwap`, the `pools` mapping and `PoolInfo`, `_addPool`, `_unsubscribePool`, `_poolIds`, `addPool`, `removePool`, `listedPools`, `PoolAdded`, `PoolRemoved`, `HookedPool`, `PoolNotListed`, `PoolAlreadyListed`; flags `HAS_FLOW` and `HAS_FLAGGED`; Entry fields `paid`, `got`, `pairKey`, `flaggedPool`; the reflexivity guard (it keyed on the Swap sender); `_maybeEmitSkip` and the `NativeLeg` and `UnwatchedToken` skip reasons, which only existed to explain a lone leg next to a pool; the constructor's pool list and the deploy script's pool handling and `check()`.
- **A regression to own:** "nothing is silent" in the README stops being true for the watcher. A native-ETH swap or a custody-forwarder swap leaves one leg or none and now produces no event at all, where today a native pool could produce `NativeLeg`.

### V6. Counterparty pin

Unchanged in what it catches and, I think, safer. A swap whose legs do not both run against the PoolManager leaves one pinned leg (a native leg, a router that took custody) or none, so no pair forms and nothing is mirrored: a clean silent skip. The one misread this could allow is a **cross-operation join**: a custody-routed swap leaves a lone IN leg, and an unrelated `settle` of the leader's elsewhere in the same transaction supplies an OUT leg, so two different operations pair. That needs the leader to do both in one transaction; it is the V1 family (a join across operations), and the exact-amount join used to catch it. Frequency in the data: 0.

### V7. Other things I tried

- **A gift to the leader** (anyone swapping with the leader as output recipient): produces only an IN leg in the stranger's transaction, no pair, no confirmation. Not an attack on legs-only.
- **Hooks:** extra hook transfers add a token to a side (skipped); hook-altered amounts are the real amounts.
- **Reorg re-inclusion** and **redelivery:** handled by the existing reset and dedup; nothing about them depends on the Swap subscription. A re-inclusion that yields a different pair would be a new transaction state restarting the entry.
- **Delivery order across subscriptions:** the OUT and IN subscriptions are already separate and arrived in order in the earlier live test. A cross-contract ordering (Transfer logs against PoolManager logs) is untested; it matters only for the exclusion rule below.

## 4. The guard ruleset

Confirm a leader swap only if every rule holds at the moment both legs are first present. Anything else marks the entry AMBIGUOUS and mirrors nothing.

| # | Rule | Closes |
|---|---|---|
| R1 | Pinned legs only: OUT is leader to PoolManager, IN is PoolManager to leader, tokens in the watched set (unchanged) | strangers, dust, custody routes |
| R2 | Exactly one distinct OUT token and one distinct IN token, different from each other; a second token or the same token on both sides is AMBIGUOUS forever | independent multi-swaps, partial fills with refunds, token round trips |
| R3 | Exactly one OUT log and one IN log seen before confirmation; a second log on a side seen before confirmation is AMBIGUOUS | split legs; late legs are ignored and remain a residual (V2) |
| R4 | Both amounts nonzero and at most `uint128` max (unchanged) | zero and overflow |
| R5 | **No `ModifyLiquidity` or `Donate` log on a guarded pool in the same transaction, seen before confirmation, else AMBIGUOUS** (optional, section 6, option B) | V1 on listed pools |
| R6 | New provenance value (for example 2 = legs) in the payload, so events show how a mirror was detected | auditability; lets the vault treat it separately |
| R7 | Vault-side, defense in depth: skip a legs-detected payload whose fill ratio is outside an owner-set band of the vault's own spot (off by default; the "reference-deviation cap" of ROADMAP-expansion.md) | arbitrary-ratio phantoms from V1 that slip through |

Rules R2 and R3 are cheap and cost 2.3 to 3.8 percent of the pair triggers (section 7). R5 costs a second subscription type and is the only complete answer to V1. R7 is not a proof (a netted rebalance can have a market-like ratio) but it removes the wildly wrong ones.

**R5 ordering argument.** A phantom pair can only come from netted operations, and a net must be settled after every operation that contributes to it, so the `ModifyLiquidity` log precedes the legs it created. If a liquidity operation comes after the legs are settled, those legs were genuine and its own legs are separate. So R5 closes V1 provided logs from the PoolManager address are delivered to `react` before the later transfer logs of the same transaction. Within one chain Reactive delivers in log order for a single stream; across subscriptions that is not documented and not yet measured here. It is the gate for option B.

## 5. The detection claim, for the README

> Mooch mirrors a leader's **net exchange of one allowlisted token for another against the Uniswap v4 PoolManager within a single transaction**: the leader's wallet sent exactly one token directly to the PoolManager and received exactly one different token directly from it, nothing else of the leader's moved against the PoolManager in that transaction, and the amounts are what the leader actually paid and received after fees. Anything else is not mirrored. Multi-hop routes through v4 pools are included because their intermediate tokens net to zero.

What that guarantees: no stranger, gift or dust can cause a mirror; a mirror never goes in the wrong direction; the amounts are the leader's actual net flows; a transaction with more than one token on either side is never mirrored.

What it does not guarantee (each stated, none hidden):
- It does not independently verify that the exchange was a swap. A leader's own liquidity operations that net to exactly two legs are indistinguishable at the leg level, unless the exclusion rule (R5) covers the pool; liquidity operations in pools the owner has not listed are never excluded.
- Aggregator routes that mix venues are seen only through their v4 slice, so the notional can be understated.
- If more legs follow the first complete pair in the same transaction, only the first pair is mirrored (understated size).
- It assumes logs of one transaction are delivered in order, and that the leader is not an adversary who crafts its own transactions.
- A swap whose legs do not both run directly against the PoolManager, a native-ETH swap, and any swap on another venue are silent skips, with no event.

## 6. The decision to make: pure legs-only or legs-only plus exclusion

| | A. Pure legs-only | B. Legs-only plus a ModifyLiquidity and Donate exclusion subscription |
|---|---|---|
| Organic reserve burn | none beyond the leader's own (about 0.2 to 0.4 lREACT a day for the busiest leader) | adds 1.9 percent of swap-subscription traffic: measured 0 to 3.6 lREACT a day on the busiest pools (USDC/HYPE 1.4, ETH/USDC 3.6, USDC/SOL 0) |
| Deliberate drain by a stranger | **removed**: nothing a stranger does reaches `react` | **remains**: anyone can emit ModifyLiquidity on a listed pool (a zero-delta poke from any position costs gas only); same per-reaction cost, so 4.5 lREACT is about 177 pokes |
| V1 (leader's own liquidity netting to a pair) | open; mitigated by R7 and by choosing a leader who does not provide liquidity in the configured pairs | closed for listed pools if cross-subscription ordering holds; open for unlisted pools |
| Code added or removed | removes about 150 lines and a subscription type | removes the Swap path, adds a smaller pool list and a flag |

I recommend **A**, because the point of the change is to remove the drain and because V1 needs the leader's own cooperation, whereas the drain needs nobody's. State the precondition plainly, and let the coverage script (ROADMAP-expansion.md A7) check a candidate leader's liquidity history (PositionManager mints and burns by the leader are visible on-chain) before the owner chooses it. Option B is the right answer only if you want the invariant "never a phantom from a listed pool" more than you want the drain gone; it can be added later without touching the legs logic.

## 7. Coverage cost against the corroborated rule

All figures use the same classification as RESEARCH-leader-coverage.md (base assets WETH, USDC, USDT0; exactly one side a base). "Today" is the corroborated rule as classified there.

| Corpus | Today | Pair rule without R3 | Legs-only with R1 to R4 | Legs-only with R5 too |
|---|---|---|---|---|
| Leaders D1 (1,340 swap-like) | 344 (25.7 percent) | 469 (35.0 percent) | **458 (34.2 percent)** | 458 |
| Leaders D5 (518) | 135 (26.1 percent) | 160 (30.9 percent) | **154 (29.7 percent)** | 154 |
| Chain-wide S1 (2,400) | 899 (37.5 percent) | | **947 (39.5 percent)** | not measured |

- **Cost of the conservative rules.** R3 (one log per side) removes 11 of 469 triggers in D1 and 6 of 160 in D5, 2.3 to 3.8 percent. R5 removed none, because no leader transaction had a ModifyLiquidity or Donate log together with a pair.
- **Gains over today (D1):** 84 multi-hop routes (62 from one high-frequency wallet that is excluded from D5), 14 fee-bearing swaps, 8 netted routes, 8 mixed-venue slices, 3 hooked or native-pool swaps. Chain-wide: 12 multi-hop, 2 fee-bearing, 34 mixed-venue slices.
- **Loses (D1):** 3 transactions with multi-log legs.
- **Caveat on the mixed-venue gain:** the real watcher would also confirm those v4 slices today; my classification excluded them, so the true gain over the deployed behaviour is the multi-hop and fee-bearing swaps, not the slices.

## 8. Remaining gates (all still stand)

1. **A larger replay of two-sided flows without Swap logs.** Done once at 40 windows (149 liquidity, donate and non-swap transactions, 0 pair-shaped). Extend to at least 200 windows and every leader-like wallet's history, and keep the rule-of-three bound in the README only as a frequency.
2. **A crafted fork test** (this is where V1 is proven or disproved, because frequency cannot): on a Unichain fork build a PositionManager rebalance, a collect-and-add, a zap with leftover, a donate plus swap, a partial fill with refund, an OIO ordering, and a multi-hop, run each through the legs rule, and record which yield a confirmation. The expected result is that the first four do and the rest do not.
3. **Cross-subscription ordering** (for option B only): measure on Unichain whether PoolManager logs and token Transfer logs of one transaction reach `react` in log order.
4. **Mutation and an adversarial read of the reduced watcher**, with the deletions in section 3 V5 verified (nothing from the Swap path reachable).
5. **The live proof** on the redeployed pair: a buy, a proportional exit, dust, a native-currency swap (silent), and a liquidity operation that should not confirm.
6. **README**: replace the corroboration paragraph with the claim in section 5, replace "nothing is silent", and state the leader precondition.
