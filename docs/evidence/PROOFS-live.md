# Live proofs on the new pair

> **Curated copy.** This is an internal record. **Nothing here is an audit, and the code is not audited.** Where a record says "independent" or "reviewer", it means a separate internal review pass; no outside person or firm took part. The text below is the dated record as written. Nothing was removed.
>
> **Read with care:** Its statements that no soak was run and that neither warning had been seen in normal operation were true when written. The soak ran later and both warnings fired (soak-report.md). Its section headed "Audit" is the project's own checking program, not an audit.

2026-12-01. Watcher `0x688565A4B5ED88b1999305Bdd3B47a290767575c` (Lasna), vault `0xABa540C39e2F78eA4CA2c7dBa5A475099FDb4dc8` (Base Sepolia), leader `0x17a8DC98599cE1f18183EE40215BA8927b7218Cb` on Unichain Sepolia (DEPLOY-record.md).

**How to read this.** Each proof's **Expected** section was written to this file before that proof's first transaction. **Observed** was written after it. Under Observed, the sentences are checks the program made against the chains, mixed with a few recorded notes (callback fees, price ratios, the helper's address, reaction counts, system events); a failed check would be marked and would have stopped the run. Two pass rules were changed during the run: see "Criteria changed during the run" near the end.

- **Latency** is the Base block time of the vault's event minus the Unichain block time of the leader's swap (whole seconds).
- **Watcher reserve** is the watcher's lREACT balance. It is read after it has stayed unchanged for 20 s.
- **Reactions** are the Lasna `r` transactions that carry both the watcher's address and the leader's transaction hash.
- **Every send** passed a dry run, then the redeploy driver's strict nonce check (`settle_nonce`) before the step, just before sending, and after, for the sending account (deployer or leader). All readings are in `script/proofs/state.json`.

## Proof 1: Enable the vault

**Expected** (written 10:47:07 UTC, before the first transaction of this proof):

- One transaction, `setEnabled(true)`: `enabled` becomes true and the vault emits `EnabledChanged`.
- Nothing else changes: still flat, funded with 1 SBB and 0.003 ETH, no debt, not exit-only.
- No watcher reaction and an unchanged watcher reserve.

**Observed** (written 10:47:19 UTC):

- before: disabled and flat
- enabled is true; the only vault event is EnabledChanged
- nothing else changed: flat, 1 SBB, 0.003 ETH, no debt
- watcher reserve unchanged (4.000000 lREACT)

| Evidence | Chain | Transaction |
|---|---|---|
| setEnabled(true) | Base | `0x5cf0d304208b06490a6c0d8e096bbee7f11559cdf1ffd58a20d8f86e18532ae3` |

**Watcher reserve over the proof:** 4.000000 before, 4.000000 after (lREACT).

**Result: PASS**

## Proof 2: Buy: the leader buys and the vault mirrors it

**Expected** (written 10:47:32 UTC, before the first transaction of this proof):

- The leader swaps exactly 0.004 SUB for SUA. The watcher reports it (`SwapDetected` with the leader's exact amounts) after two reactions, one per leg.
- The vault emits one `Mirrored` buy: spends exactly 0.004 SBB, not clipped, and receives the same amount of SBA as the leader's SUA within 0.1 percent (both pools have the same price and liquidity).
- Tracked leader position: 0 to exactly what the leader received. Inventory and balances move by exactly the traded amounts. No streak, latch or debt.
- The callback fee comes out of the vault's ETH. The ETH warning flag, set during setup, clears at this first delivery (now true, expected false after); no `EthLow` or `ReserveLow` event.
- **Measure:** the watcher reserve falls by the cost of the two reactions. This is the legs-only cost per leader swap.

**Observed** (written 10:48:28 UTC):

- before: enabled and flat
- Buy 0.004: the watcher reported SwapDetected with the leader's exact amounts (paid 4000000000000000, received 3909289343933394)
- Buy 0.004: exactly one outcome event (1 found)
- Buy 0.004: outcome Mirrored buy
- Buy 0.004: the vault spent exactly 4000000000000000 SBB wei, not clipped
- Buy 0.004: the vault received 3909289343933394 SBA wei, the leader 3909289343933394 SUA wei (difference 0.0000 percent)
- Buy 0.004: tracked position 0 to 3909289343933394 (plus what the leader received)
- Buy 0.004: inventory and token balances moved by exactly those amounts
- Buy 0.004: no failure streak, latch, exit backlog or debt on either side
- Buy 0.004: vault ETH 0.003000000 to 0.002997240 (callback fee 2.760 µETH)
- two reactions billed for the swap, one of them reporting it
- ETH warning flag cleared by this delivery
- no ReserveLow and no EthLow event
- MEASURED legs-only cost per leader swap: 0.038874 lREACT, for reactions using 309,835 gas (190,520 and 119,315); at 100 gwei that is 388,745 gas billed, 78,910 above the gas used

| Leader swap | Outcome | Leader swap to vault event (block times) | Seen by this program after send | Watcher reserve before to after (cost) | Reactions billed (gas used) |
|---|---|---|---|---|---|
| Buy 0.004 | Mirrored buy | 1 s | 1 s | 4.000000 to 3.961126 (0.038874) | 190,520, 119,315 |

| Evidence | Chain | Transaction |
|---|---|---|
| Buy 0.004: leader swap | Unichain | `0x598b58191b66fd57cd2050994708e764127c708f43da32c4b08e75a3d4dd0c7c` |
| Buy 0.004: vault delivery | Base | `0x3a95d1451a6e60924bf14854e647a8d25fbfe2bb49519e471bf2de7a5e49783b` |
| Buy 0.004: watcher reaction 1 | Lasna | `0xd23435fa66108b3dc36c9733a29846d8238c58112b8df2116c66f390a1ddab48` |
| Buy 0.004: watcher reaction 2 (SwapDetected) | Lasna | `0x19701674884f5e09ff68bf7b789b778202417aa3498a9a01753073c6b247b7b7` |

**Watcher reserve over the proof:** 4.000000 before, 3.961126 after (lREACT).

**Result: PASS**

## Proof 3: Partial exit: the leader sells part, the vault sells the same proportion

**Expected** (written 10:48:41 UTC, before the first transaction of this proof):

- The leader sells 40 percent of the tracked position (1563715737573357 SUA wei of 3909289343933394).
- One `Mirrored` sell of exactly 1563715737573356 SBA wei, the same fraction of the vault's 3909289343933394 (computed with the contract's rounding).
- The position falls by exactly what the leader sold; cost basis is released in proportion; exit backlog stays 0; no `ExitResidual`.

**Observed** (written 10:49:38 UTC):

- before: the vault holds a position
- Sell 40 percent: the watcher reported SwapDetected with the leader's exact amounts (paid 1563715737573357, received 1591358328493573)
- Sell 40 percent: exactly one outcome event (1 found)
- Sell 40 percent: outcome Mirrored sell
- Sell 40 percent: the vault sold 1563715737573356 SBA wei, exactly the leader's fraction 0.400000 of its inventory
- Sell 40 percent: cost released 1599999999999998, realized PnL -8641671506426 wei
- Sell 40 percent: tracked position 3909289343933394 to 2345573606360037; inventory 3909289343933394 to 2345573606360038; SBB up by 1591358328493572
- Sell 40 percent: no ExitResidual
- Sell 40 percent: no failure streak, latch, exit backlog or debt on either side
- Sell 40 percent: vault ETH 0.002997240 to 0.002995319 (callback fee 1.920 µETH)

| Leader swap | Outcome | Leader swap to vault event (block times) | Seen by this program after send | Watcher reserve before to after (cost) | Reactions billed (gas used) |
|---|---|---|---|---|---|
| Sell 40 percent | Mirrored sell | 1 s | 2 s | 3.961126 to 3.922251 (0.038874) | 190,532, 119,303 |

| Evidence | Chain | Transaction |
|---|---|---|
| Sell 40 percent: leader swap | Unichain | `0x2e3dd55ba520da943d8400f6f9ece141ee24349d5ad60ec4616f141aca3ddef6` |
| Sell 40 percent: vault delivery | Base | `0xaff5c3e9f41cf7b6a1aa4e8febf00f95b92c283522c846de7b4498e7c2caf760` |
| Sell 40 percent: watcher reaction 1 | Lasna | `0xaf7988e5895b18795503f00a327ad23c281c2787ee83dda41c66597c373c1348` |
| Sell 40 percent: watcher reaction 2 (SwapDetected) | Lasna | `0xccf10e67ad1948d7edc7caa6c8deb7e04b527376193edf883ebe0e43682c7262` |

**Watcher reserve over the proof:** 3.961126 before, 3.922251 after (lREACT).

**Result: PASS**

## Proof 4: Full exit: the leader sells the rest and the vault ends flat

**Expected** (written 10:49:40 UTC, before the first transaction of this proof):

- The leader sells exactly the remaining tracked position, 2345573606360037 SUA wei.
- One `Mirrored` sell of the whole inventory, 2345573606360038 SBA wei. Position, inventory, cost basis and backlog all end at exactly 0; no `ExitResidual`.

**Observed** (written 10:50:37 UTC):

- before: the vault holds the rest
- Sell the rest: the watcher reported SwapDetected with the leader's exact amounts (paid 2345573606360037, received 2384689440111540)
- Sell the rest: exactly one outcome event (1 found)
- Sell the rest: outcome Mirrored sell
- Sell the rest: the vault sold 2345573606360038 SBA wei, exactly the leader's fraction 1.000000 of its inventory
- Sell the rest: cost released 2400000000000002, realized PnL -15310559888461 wei
- Sell the rest: tracked position 2345573606360037 to 0; inventory 2345573606360038 to 0; SBB up by 2384689440111541
- Sell the rest: no ExitResidual
- Sell the rest: no failure streak, latch, exit backlog or debt on either side
- Sell the rest: vault ETH 0.002995319 to 0.002993593 (callback fee 1.726 µETH)
- flat: position, inventory, cost basis, backlog and SBA balance all 0

| Leader swap | Outcome | Leader swap to vault event (block times) | Seen by this program after send | Watcher reserve before to after (cost) | Reactions billed (gas used) |
|---|---|---|---|---|---|
| Sell the rest | Mirrored sell | 1 s | 2 s | 3.922251 to 3.883376 (0.038874) | 190,544, 119,315 |

| Evidence | Chain | Transaction |
|---|---|---|
| Sell the rest: leader swap | Unichain | `0x1b6aa8f44955830b6bf7e538fd9951fe21490a4d27e0bbe414d73d3a0bce6145` |
| Sell the rest: vault delivery | Base | `0x089250c9a0dfc15f979991b4c722a65e47220c8fbe6598fea3ccbe235fb58dcc` |
| Sell the rest: watcher reaction 1 | Lasna | `0xed2e7847cc0ea657782f581769b5b8fcf80e5c747d67635cac231a84311213fb` |
| Sell the rest: watcher reaction 2 (SwapDetected) | Lasna | `0xf9cc1c848371b5eb0f66a8d31bad451e561e73c7cfc3cf0941197fceb112ade7` |

**Watcher reserve over the proof:** 3.922251 before, 3.883376 after (lREACT).

**Result: PASS**

## Proof 5: Foreign swap: someone else trades on the leader pool

**Expected** (written 10:50:44 UTC, before the first transaction of this proof):

- The deployer, not the leader, swaps 0.002 SUB for SUA on the leader pool through the same router.
- **The watcher reserve does not change at all** over 150 s: no reaction transaction for it, no watcher event, and the watcher's table has nothing for it.
- No vault event; vault state unchanged. Only the leader pool price moves.

**Observed** (written 10:53:44 UTC):

- watcher reserve unchanged to the wei: 3.883376499999999787 lREACT before and after
- no reaction transaction carries it, and the watcher holds nothing for it
- no watcher event and no vault event in the window
- vault state unchanged
- the swap did happen: the leader pool price moved (gap to the Base pool now 9.88 bps)

| Evidence | Chain | Transaction |
|---|---|---|
| foreign swap by the deployer | Unichain | `0x4d169861aa1968ca64c2048c5a3ae74f70f75f17baa8838af770d2b5ae51063f` |

**Watcher reserve over the proof:** 3.883376 before, 3.883376 after (lREACT).

**Result: PASS**

## Proof 6: Classify first: a buy outside the 20 percent band is skipped and not tracked

**Expected** (written 10:53:56 UTC, before the first transaction of this proof):

- **Added setup, not in the instruction:** first one normal mirrored buy of 0.004, so that the position to be left untouched is not zero (proof 7 also needs the vault to hold something to sell).
- A price helper is deployed on Base, allowed 5 SBB and 5 SBA of the deployer's, and moves the Base pool to exactly 1.35 times the leader pool's price (token per base).
- The leader then buys 0.004. Its rate is about 0.74 of the Base pool's quote, outside the band (0.80 to 1.20), so the vault emits one `Skipped` `RatioOutOfBand`.
- **The tracked position does not change** and there is no `LeaderPositionUpdated` for that swap. Inventory and SBB unchanged. The watcher detects and bills it as usual.
- Then the Base pool is moved back to exactly the leader pool's current price (gap 0).

**Observed** (written 10:57:09 UTC):

- Setup buy 0.004: the watcher reported SwapDetected with the leader's exact amounts (paid 4000000000000000, received 3905410195159711)
- Setup buy 0.004: exactly one outcome event (1 found)
- Setup buy 0.004: outcome Mirrored buy
- Setup buy 0.004: the vault spent exactly 4000000000000000 SBB wei, not clipped
- Setup buy 0.004: the vault received 3909266213366798 SBA wei, the leader 3905410195159711 SUA wei (difference 0.0987 percent)
- Setup buy 0.004: tracked position 0 to 3905410195159711 (plus what the leader received)
- Setup buy 0.004: inventory and token balances moved by exactly those amounts
- Setup buy 0.004: no failure streak, latch, exit backlog or debt on either side
- Setup buy 0.004: vault ETH 0.002993593 to 0.002991211 (callback fee 2.382 µETH)
- price helper deployed at `0x49904ba05fc0a69689683f2d9c7b504b21c89e9a`
- push the Base pool to 1.35 times: the Base pool is at exactly the target price
- after the push: Base price / leader price = 1.3500 (gap 3500 bps)
- Buy 0.004 out of band: the watcher reported SwapDetected with the leader's exact amounts (paid 4000000000000000, received 3897715254800715)
- Buy 0.004 out of band: exactly one outcome event (1 found)
- Buy 0.004 out of band: outcome RatioOutOfBand
- the leader's rate over the Base pool's quote at that moment: 0.7378 (band 0.80 to 1.20)
- tracked position untouched at 3905410195159711; no LeaderPositionUpdated
- inventory and balances unchanged; the delivery was processed
- after the skip: no failure streak, latch, exit backlog or debt on either side
- realign the Base pool to the leader pool's price: the Base pool is at exactly the target price
- pools realigned: identical price, gap 0.00 bps

| Leader swap | Outcome | Leader swap to vault event (block times) | Seen by this program after send | Watcher reserve before to after (cost) | Reactions billed (gas used) |
|---|---|---|---|---|---|
| Setup buy 0.004 | Mirrored buy | 1 s | 1 s | 3.883376 to 3.844502 (0.038874) | 190,520, 119,315 |
| Buy 0.004 out of band | Skipped RatioOutOfBand | 1 s | 1 s | 3.844502 to 3.805627 (0.038874) | 190,520, 119,315 |

| Evidence | Chain | Transaction |
|---|---|---|
| Setup buy 0.004: leader swap | Unichain | `0x675b42ec757b5a532f57487c20f09c3d49e395fa285d88b2e9fa0f0d5e38ae2e` |
| Setup buy 0.004: vault delivery | Base | `0xa78d028d41be646100db658758cf7ef8d9ee143d3458d009dea4dbb3a7162433` |
| Setup buy 0.004: watcher reaction 1 | Lasna | `0x798fdf8140a16a4026818be917c18d38a5aa847669ab138716a07e52564ebfe9` |
| Setup buy 0.004: watcher reaction 2 (SwapDetected) | Lasna | `0x6b13048ffc970d236f7e18d1e9c297f2bf27e3913d841e7d4c502ea00acfea18` |
| deploy the price helper | Base | `0xef81092d551073e13ab12b9ecd4570fbd666d74c07d9fb0ec5b9d5e64f82eef0` |
| helper allowance, SBB | Base | `0x42980adb51cf50958f391a531e78f1d7b2325156b7a7c244eae0786fef8d5ac8` |
| helper allowance, SBA | Base | `0x7aaa910d2c23915bee6e4c431c332599d468d13f113d26c2bd17e860fc59c850` |
| push the Base pool to 1.35 times | Base | `0xf212a1af0c8c09ace9b3f6e77848e794f420c2e38df6c75f7aebaa872168c4dd` |
| Buy 0.004 out of band: leader swap | Unichain | `0xb932c1e6fc68aa286017197a5a46ba4fcddf429788b7018f75fb108b619044c6` |
| Buy 0.004 out of band: vault delivery | Base | `0x684c692912d7ca9bbfa2e8dd811e55e038bf0797fd0f8c7070b3a16921f6ebed` |
| Buy 0.004 out of band: watcher reaction 1 | Lasna | `0x075c5e2fe2a4024927e630c15e2f41648ae6ad73255ee8e61155aca4ec97a011` |
| Buy 0.004 out of band: watcher reaction 2 (SwapDetected) | Lasna | `0xd0d641341938674a545e86207512f226903945bf9438ec30493dd879ecea8a15` |
| realign the Base pool to the leader pool's price | Base | `0xb73e6c13243265794441d18f2e58f6baff9ce47dc95186a2d28204e3290bbb3b` |

**Watcher reserve over the proof:** 3.883376 before, 3.805627 after (lREACT).

**Result: PASS**

## Proof 7: Exit-only: buys are skipped but tracked, sells still exit

**Expected** (written 10:57:49 UTC, before the first transaction of this proof):

- `setExitOnly(true)`. The leader buys 0.003: one `Skipped` `ExitOnly`; **the tracked position advances** by exactly what the leader received (from 3905410195159711); inventory and SBB unchanged.
- The leader then sells half of the new tracked position: one `Mirrored` sell of the same fraction of the vault's inventory, while exit-only is still on.
- `setExitOnly(false)`: the mode is off again. No debt or latch.

**Observed** (written 11:00:24 UTC):

- before: holding a position, exit-only off
- Buy 0.003 in exit-only: the watcher reported SwapDetected with the leader's exact amounts (paid 3000000000000000, received 2918250307326942)
- Buy 0.003 in exit-only: exactly one outcome event (1 found)
- Buy 0.003 in exit-only: outcome ExitOnly
- position advanced from 3905410195159711 to 6823660502486653, by exactly what the leader received
- inventory and balances unchanged
- after the exit-only buy: no failure streak, latch, exit backlog or debt on either side
- Sell half in exit-only: the watcher reported SwapDetected with the leader's exact amounts (paid 3411830251243326, received 3485967560039482)
- Sell half in exit-only: exactly one outcome event (1 found)
- Sell half in exit-only: outcome Mirrored sell
- Sell half in exit-only: the vault sold 1954633106683398 SBA wei, exactly the leader's fraction 0.500000 of its inventory
- Sell half in exit-only: cost released 1999999999999998, realized PnL -5107775404225 wei
- Sell half in exit-only: tracked position 6823660502486653 to 3411830251243327; inventory 3909266213366798 to 1954633106683400; SBB up by 1994892224595773
- Sell half in exit-only: no ExitResidual
- Sell half in exit-only: no failure streak, latch, exit backlog or debt on either side
- Sell half in exit-only: vault ETH 0.002989279 to 0.002987584 (callback fee 1.695 µETH)
- the sell went through while exit-only was on
- exit-only is off

| Leader swap | Outcome | Leader swap to vault event (block times) | Seen by this program after send | Watcher reserve before to after (cost) | Reactions billed (gas used) |
|---|---|---|---|---|---|
| Buy 0.003 in exit-only | Skipped ExitOnly | 1 s | 1 s | 3.805627 to 3.766753 (0.038874) | 190,532, 119,315 |
| Sell half in exit-only | Mirrored sell | 1 s | 1 s | 3.766753 to 3.727879 (0.038874) | 190,544, 119,315 |

| Evidence | Chain | Transaction |
|---|---|---|
| setExitOnly(true) | Base | `0x426bb7fc1df3f6bdf8696aa66f77181ba658c126fa69050141e24afc188e5427` |
| Buy 0.003 in exit-only: leader swap | Unichain | `0xdf25b041b448d01807be73d4a47fa7416564e517e0ebb0d3f06ea15aa9085a97` |
| Buy 0.003 in exit-only: vault delivery | Base | `0x2399f6fb2b5bd13dee96ad227e4522881fcc93099e8c81d337884ed0148eaef6` |
| Buy 0.003 in exit-only: watcher reaction 1 | Lasna | `0xda3165bd96c9dfb385ca8ea139f5dde47e77b6e63d537919a0e7b2231f76422e` |
| Buy 0.003 in exit-only: watcher reaction 2 (SwapDetected) | Lasna | `0x69f805becc20f0a4f439588725a6a0f60c22a5d55d24f1e6e9ff3a863fda0efa` |
| Sell half in exit-only: leader swap | Unichain | `0xa7a77a1ab7dbb27468dc04e23d27fb704280ca0fe64c7cf3f34fbf786ed441bc` |
| Sell half in exit-only: vault delivery | Base | `0xbe22a00f489f396234675d6ea549281e73e40a7138129e11a8c6314787943222` |
| Sell half in exit-only: watcher reaction 1 | Lasna | `0x0b6aa9a66d2ce36d47fdd64fb078cf559f9d3b26bda08f58864c1bd29cf4c623` |
| Sell half in exit-only: watcher reaction 2 (SwapDetected) | Lasna | `0x8a7c62ecabf214674ec528eaad62b3d061bb7615da0c257a83d9041e6f8457da` |
| setExitOnly(false) | Base | `0x806766000281d86f93f55c11ad3f81246f395a90a40f1bbf9caaf513b0b9844b` |

**Watcher reserve over the proof:** 3.805627 before, 3.727879 after (lREACT).

**Result: PASS**

## Proof 8: Reserve signal: ReserveLow fires once and re-arms

**Expected** (written 11:00:38 UTC, before the first transaction of this proof):

- The low threshold is raised to 4.727879 lREACT, one above the balance (critical stays 0.2). **Setting thresholds checks the balance at once, so by design `ReserveLow` (level 1, Low) fires in that transaction itself,** not at the next swap; the signalled tier becomes 1.
- One leader swap then follows (the sale of the whole remaining position, mirrored as usual, leaving the vault flat). Both its reactions see a balance still below the threshold: **no second `ReserveLow`.**
- **Exactly one `ReserveLow` from the raising transaction to the restoring one.**
- Restoring low to 0.5: no event; the signalled tier returns to 0 (re-armed). Proof 9 then tests that it can fire again.

**Observed** (written 11:02:08 UTC):

- before: signalled tier 0
- the raising transaction emitted ReserveThresholdsSet, then ReserveLow level 1 (balance 3.727879, threshold 4.727879)
- signalled tier 1
- Sell the rest (signal raised): the watcher reported SwapDetected with the leader's exact amounts (paid 3411830251243327, received 3479973296799014)
- Sell the rest (signal raised): exactly one outcome event (1 found)
- Sell the rest (signal raised): outcome Mirrored sell
- Sell the rest (signal raised): the vault sold 1954633106683400 SBA wei, exactly the leader's fraction 1.000000 of its inventory
- Sell the rest (signal raised): cost released 2000000000000002, realized PnL -7072982661772 wei
- Sell the rest (signal raised): tracked position 3411830251243327 to 0; inventory 1954633106683400 to 0; SBB up by 1992927017338230
- Sell the rest (signal raised): no ExitResidual
- Sell the rest (signal raised): no failure streak, latch, exit backlog or debt on either side
- Sell the rest (signal raised): vault ETH 0.002987584 to 0.002985858 (callback fee 1.726 µETH)
- flat
- signalled tier still 1 after the swap
- the restoring transaction emitted no ReserveLow; signalled tier back to 0
- exactly one ReserveLow from the raising to the restoring transaction (1 found)

| Leader swap | Outcome | Leader swap to vault event (block times) | Seen by this program after send | Watcher reserve before to after (cost) | Reactions billed (gas used) |
|---|---|---|---|---|---|
| Sell the rest (signal raised) | Mirrored sell | 1 s | 2 s | 3.727879 to 3.689006 (0.038872) | 190,533, 119,304 |

| Evidence | Chain | Transaction |
|---|---|---|
| raise the low threshold above the balance | Lasna | `0x4b13623a6e04e21d7485ae2fdf083f410c28d7798c06c525ab955cd2159bf28e` |
| Sell the rest (signal raised): leader swap | Unichain | `0xf5eaeb0ac1b01d1abc6527637ad0937949cf528f3a77bf75112538cea52d30b4` |
| Sell the rest (signal raised): vault delivery | Base | `0x80fdd73b51dc355b4b9e366bd3d553c83855b777dd6cd063007ca05b20ad9e06` |
| Sell the rest (signal raised): watcher reaction 1 | Lasna | `0xa57c1d0dee03acbcbd2996b94f969ca0b912265d92b2d14d0b1eb055ee289fdc` |
| Sell the rest (signal raised): watcher reaction 2 (SwapDetected) | Lasna | `0x22036b4d6b142eaff4de715ffb92bf6d3c76612a3ce039e74a0170c46577c761` |
| restore the thresholds to 0.5 and 0.2 | Lasna | `0x7991d152199878212c478be6180fca1ffc11e5a47ce0532f86a873ab740ddd3a` |

**Watcher reserve over the proof:** 3.727879 before, 3.689006 after (lREACT).

**Result: PASS**

## Proof 9: Watcher debt and coverDebt

**Expected** (written 11:02:19 UTC, before the first transaction of this proof):

- The reserve is withdrawn down to 0.001 lREACT, far below the cost of one reaction. `withdrawReserve` checks the balance, so **`ReserveLow` level 2 (Critical) fires exactly once** in that transaction, which also shows the signal re-armed after proof 8. No debt yet.
- **Swap A** (leader buy 0.003): by the documented rules, the first leg's reaction runs, its charge cannot be paid, and **the watcher is left in debt**, its 0.001 untouched (payment is all or nothing). While in debt nothing runs, so the second leg is not processed: the watcher holds exactly one leg of A, reports nothing, and A is **missed.** *Also accepted, and recorded if it happens: both legs run before the debt takes effect, and A is mirrored.*
- **Swap B** (leader buy 0.002), while in debt: **reactions have stopped:** the watcher's code does not run for it (nothing in its table, nothing reported), debt and balance unchanged, no vault event in 180 s. B is **missed.** (Whether the network still posts a transaction that the system contract declines is not documented; any found are recorded.)
- `coverDebt`, sending exactly the debt: debt 0, balance still 0.001. Then the watcher is topped up to 4 lREACT by direct transfer.
- Still no sign of B (or a missed A) 120 s later. **Swap C** (leader buy 0.003) is detected and mirrored normally; the signal re-arms silently (tier 0). Missed buys move only the leader pool, so the pools will be apart: the vault should receive the leader's amount times the pools' price ratio just before, within 0.1 percent. (This rule replaces "within 0.1 percent of the leader's amount", used up to proof 6, which only holds when the pools agree; proof 6's setup buy met the old rule narrowly, at 0.099 percent, because proof 5 had left them 9.9 bps apart.)
- **180 s after C, B and a missed A are still not delivered: dropped, not queued.** (Reactive does not document this; it is only implied.) A missed buy does not enter the tracked position.

**Observed** (written 11:17:18 UTC):

- before: tier 0, no debt, vault flat
- one ReserveLow, level 2 (Critical), in the withdrawal
- reserve exactly 0.001 lREACT, no debt
- the watcher is in debt: 0.022994 lREACT
- the balance is untouched at 0.001
- A is missed: no SwapDetected, no vault event, never processed
- the watcher's table holds exactly one leg of A (OUT true, IN false), not completed
- reaction transactions on Lasna carrying A: 1 (gas used 204,345)
- Swap B (buy 0.002, while in debt): no vault event in 180 s, and the vault never processed it
- reactions stopped: the watcher's code never ran for B (its table holds nothing for it, and it reported nothing)
- reaction transactions on Lasna carrying B: 0 (gas used none)
- debt and balance unchanged by B
- system contract event for the watcher: PaymentFailure (block 9690242)
- system contract event for the watcher: BlacklistContract (block 9690242)
- debt 0 after coverDebt; balance still 0.001
- reserve 4 lREACT
- Swap B (buy 0.002, while in debt): still never delivered 120 s after coverDebt and the top-up (dropped, not queued)
- Swap A (buy 0.003): still never delivered 120 s after coverDebt and the top-up (dropped, not queued)
- nothing was billed in that quiet period: the reserve is still exactly 4
- Swap C (buy 0.003, after coverDebt): the watcher reported SwapDetected with the leader's exact amounts (paid 3000000000000000, received 2916795082888722)
- Swap C (buy 0.003, after coverDebt): exactly one outcome event (1 found)
- Swap C (buy 0.003, after coverDebt): outcome Mirrored buy
- Swap C (buy 0.003, after coverDebt): the vault spent exactly 3000000000000000 SBB wei, not clipped
- Swap C (buy 0.003, after coverDebt): the vault received 2924006336438624 SBA wei; the leader's 2916795082888722 SUA wei times the pools' price ratio just before (1.002473) is within 0.0001 percent of that
- Swap C (buy 0.003, after coverDebt): tracked position 0 to 2916795082888722 (plus what the leader received)
- Swap C (buy 0.003, after coverDebt): inventory and token balances moved by exactly those amounts
- Swap C (buy 0.003, after coverDebt): no failure streak, latch, exit backlog or debt on either side
- Swap C (buy 0.003, after coverDebt): vault ETH 0.002985858 to 0.002983476 (callback fee 2.382 µETH)
- service resumed: two reactions ran for C
- signal re-armed silently: tier 0
- no further ReserveLow
- Swap B (buy 0.002, while in debt): still never delivered another 180 s after C was mirrored (dropped, not queued)
- Swap A (buy 0.003): still never delivered another 180 s after C was mirrored (dropped, not queued)
- B never reached the watcher at all
- system contract event for the watcher: WhitelistContract (block 9690667)

| Leader swap | Outcome | Leader swap to vault event (block times) | Seen by this program after send | Watcher reserve before to after (cost) | Reactions billed (gas used) |
|---|---|---|---|---|---|
| Swap A (buy 0.003) | none | no vault event | - | 0.001000 to 0.001000 (0.000000) | 204,345 |
| Swap B (buy 0.002, while in debt) | none | no vault event | - | 0.001000 to 0.001000 (0.000000) | none |
| Swap C (buy 0.003, after coverDebt) | Mirrored buy | 1 s | 1 s | 4.000000 to 3.960819 (0.039181) | 193,600, 119,315 |

| Evidence | Chain | Transaction |
|---|---|---|
| withdraw the reserve down to 0.001 | Lasna | `0x8359449ae5b674a81c8accb436ec87e964b741e7a0ef44d18db81efc4453e075` |
| Swap A (buy 0.003): leader swap | Unichain | `0xd147518aaa1a472beed888ff1d2f6e95ba32d022f7f2200f3858239aeb7a1cb8` |
| Swap A (buy 0.003): watcher reaction 1 | Lasna | `0x535eea57e569770703245c006558f5535b9a339e48a1d83f39ec56b2aae1abd9` |
| Swap B (buy 0.002, while in debt): leader swap | Unichain | `0xa7ef92f59cde224d6604d54447af56464e76eda60c7a5c5c0a169bde7641244b` |
| system event PaymentFailure | Lasna | `0x535eea57e569770703245c006558f5535b9a339e48a1d83f39ec56b2aae1abd9` |
| system event BlacklistContract | Lasna | `0x535eea57e569770703245c006558f5535b9a339e48a1d83f39ec56b2aae1abd9` |
| coverDebt, sending the debt | Lasna | `0xa544ecde3fc6487c6fb851f8cf33c9b5f0ebc3ed3e9b475a1f24ac0495a1ed12` |
| top up to 4 lREACT by direct transfer | Lasna | `0x9b64d0d3dce477dd7b069ed67632de2e6dc3f5bddbb09c1216b22323590834b0` |
| Swap C (buy 0.003, after coverDebt): leader swap | Unichain | `0x938c3846f8d2507e53522b56d07ed3cc8d5b85d5196b0c244f3a3b44c9223aec` |
| Swap C (buy 0.003, after coverDebt): vault delivery | Base | `0xf322b5a310bcb35806644f6fa6a3a913f0017b284fe2ea52d4b52e317dda6540` |
| Swap C (buy 0.003, after coverDebt): watcher reaction 1 | Lasna | `0xc78d8ace5195286761825ad2ff26757a88304dddcb11d4473842403a0b14dc4f` |
| Swap C (buy 0.003, after coverDebt): watcher reaction 2 (SwapDetected) | Lasna | `0xe466c6ded4d73944bdfb56a412e9f0595001c47e79726ed3d9fe1be69991891b` |
| system event WhitelistContract | Lasna | `0xa544ecde3fc6487c6fb851f8cf33c9b5f0ebc3ed3e9b475a1f24ac0495a1ed12` |

**Watcher reserve over the proof:** 3.689006 before, 3.960819 after (lREACT).

**Result: PASS**

## Proof 10: Vault debt and coverDebt

**Expected** (written 11:17:35 UTC, before the first transaction of this proof):

- All of the vault's ETH (0.002983476) is withdrawn. `withdraw` checks the balance, so **`EthLow` fires exactly once** in that transaction (the flag, cleared since proof 2, sets again). No debt yet.
- **Swap D** (leader buy 0.002): by the documented rules the callback proxy delivers it and the vault mirrors it; the fee then cannot be paid, and **the vault is left in debt** to the proxy. No second `EthLow`. (If the proxy instead refused to deliver to an empty vault, that is not as expected and stops the run.)
- **Swap E** (leader buy 0.002), while in debt: the watcher detects and bills it as usual, but **the proxy does not deliver it:** no vault event in 180 s, never processed, debt unchanged, tracked position unchanged. E is **missed.**
- `coverDebt`, sending exactly the debt: debt 0. Then 0.003 ETH is sent to the vault. E is still not delivered 120 s later.
- **Swap F:** the leader sells exactly the tracked position (which includes D, not E). One `Mirrored` sell of the whole inventory: flat. The ETH flag clears at this delivery.
- **180 s after F, E is still not delivered: dropped, not queued.**

**Observed** (written 11:29:13 UTC):

- before: no debt, holding a position, ETH flag clear
- one EthLow (balance 0) in the withdrawal; vault ETH 0; no debt
- Swap D (buy 0.002, vault has no ETH): the watcher reported SwapDetected with the leader's exact amounts (paid 2000000000000000, received 1942138994689821)
- Swap D (buy 0.002, vault has no ETH): exactly one outcome event (1 found)
- Swap D (buy 0.002, vault has no ETH): outcome Mirrored buy
- D was delivered and mirrored; the position and inventory rose
- the vault is in debt to the proxy: 1818557400000 wei (1.819 µETH)
- Swap E (buy 0.002, vault in debt): no vault event in 180 s, and the vault never processed it
- Swap E (buy 0.002, vault in debt): the watcher reported SwapDetected with the leader's exact amounts (paid 2000000000000000, received 1940229437560817)
- the watcher reacted to E as usual and requested the callback
- debt, tracked position and inventory unchanged by E: it is missed
- debt 0 after coverDebt
- still only the one EthLow since the withdrawal
- Swap E (buy 0.002, vault in debt): still never delivered 120 s after coverDebt and the funding (dropped, not queued)
- Swap F (sell the tracked position): the watcher reported SwapDetected with the leader's exact amounts (paid 4858934077578543, received 4974950624300053)
- Swap F (sell the tracked position): exactly one outcome event (1 found)
- Swap F (sell the tracked position): outcome Mirrored sell
- Swap F (sell the tracked position): the vault sold 4870943963365397 SBA wei, exactly the leader's fraction 1.000000 of its inventory
- Swap F (sell the tracked position): cost released 5000000000000000, realized PnL -29936643290700 wei
- Swap F (sell the tracked position): tracked position 4858934077578543 to 0; inventory 4870943963365397 to 0; SBB up by 4970063356709300
- Swap F (sell the tracked position): no ExitResidual
- Swap F (sell the tracked position): no failure streak, latch, exit backlog or debt on either side
- Swap F (sell the tracked position): vault ETH 0.003000000 to 0.002998255 (callback fee 1.745 µETH)
- service resumed and the vault is flat
- the ETH flag cleared at this delivery
- Swap E (buy 0.002, vault in debt): still never delivered another 180 s after F was mirrored (dropped, not queued)

| Leader swap | Outcome | Leader swap to vault event (block times) | Seen by this program after send | Watcher reserve before to after (cost) | Reactions billed (gas used) |
|---|---|---|---|---|---|
| Swap D (buy 0.002, vault has no ETH) | Mirrored buy | 1 s | 1 s | 3.960819 to 3.921944 (0.038874) | 190,520, 119,315 |
| Swap E (buy 0.002, vault in debt) | none | no vault event | - | 3.921944 to 3.883070 (0.038874) | 190,520, 119,315 |
| Swap F (sell the tracked position) | Mirrored sell | 1 s | 1 s | 3.883070 to 3.844195 (0.038874) | 190,544, 119,315 |

| Evidence | Chain | Transaction |
|---|---|---|
| withdraw all of the vault ETH | Base | `0xcc2eb52a5c100d9398dc700a38f50c8ef170d4cbdb4beb523bc5046baf1c0f2f` |
| Swap D (buy 0.002, vault has no ETH): leader swap | Unichain | `0x09e41f4a1eb208eb11abc5b2d363c49147f6b31cc5cca35567fd5be82acb19da` |
| Swap D (buy 0.002, vault has no ETH): vault delivery | Base | `0xa0932b502a1e693a56cac42d337d8f997a8faed45221c9d8a50e8e036fc7faea` |
| Swap D (buy 0.002, vault has no ETH): watcher reaction 1 | Lasna | `0xdf582328cc795662ce50e61cfa44b5af1636a650b6432a56393561ada4d66b14` |
| Swap D (buy 0.002, vault has no ETH): watcher reaction 2 (SwapDetected) | Lasna | `0x5c02fb4120a6534533b2d635182091600d46a88d8c954b863d18eb0726cbd445` |
| Swap E (buy 0.002, vault in debt): leader swap | Unichain | `0x12c4e116e1884ee22c246c082211252ded2c1f51f7cc678dfdf2b0c989c0c127` |
| Swap E (buy 0.002, vault in debt): watcher reaction 1 | Lasna | `0xb2602408d7e8cd4e1d4d1baae469f1bc8c5bcf337568fc4b30de69e53782274d` |
| Swap E (buy 0.002, vault in debt): watcher reaction 2 (SwapDetected) | Lasna | `0x55cbe8f63e95188a0e50ea66137553aa200bf067ad6ff34fbd13d759ce7a08e7` |
| coverDebt, sending the debt | Base | `0xd7c47ad5cf1a52cbbfa6c4351c8c3ae3009c8ab0de9254f5ae5c504add6dd135` |
| send the vault 0.003 ETH | Base | `0x097fe6fcacd8a30f5e48c3dd26f340d5dba4e9858eecdc2b3d4ea1436c85bd02` |
| Swap F (sell the tracked position): leader swap | Unichain | `0xc3598cf27f71305e27a573d181798ea77194bf624412f69af4459eb7bfa865e3` |
| Swap F (sell the tracked position): vault delivery | Base | `0xf14a82502edaf6377f0a674709b193725a811781d28146fa8a756345783cb10b` |
| Swap F (sell the tracked position): watcher reaction 1 | Lasna | `0x0309ab0b0cef74f9bb551d9e4b3e29fcc82f1228270ddd7a15e8f0f3cc771e1f` |
| Swap F (sell the tracked position): watcher reaction 2 (SwapDetected) | Lasna | `0x633906f86b7818067e0ccbc19abedddc2fbf272d415dbe097254ba6e4dec19ec` |

**Watcher reserve over the proof:** 3.960819 before, 3.844195 after (lREACT).

**Result: PASS**

## Proof Finish: Leave the pair as planned

**Expected** (written 11:29:28 UTC, before the first transaction of this proof):

- Base pool at exactly the leader pool's price; vault holding exactly 1 SBB and 0.003 ETH; watcher reserve exactly 4 lREACT; thresholds 0.5 and 0.2 with tier 0.
- Vault flat (position, inventory, cost basis, backlog 0), enabled, exit-only off; no debt on either side.
- `check()` reports `GO: bound and consistent across all three chains`.

**Observed** (written 11:30:45 UTC):

- realign the Base pool to the leader pool's price: the Base pool is at exactly the target price
- pools at the identical price
- vault 1 SBB and 0.003 ETH; watcher 4 lREACT
- vault flat
- enabled, exit-only off
- final: no failure streak, latch, exit backlog or debt on either side
- thresholds 0.5 and 0.2, tier 0
- `check()` live: GO: bound and consistent across all three chains

| Evidence | Chain | Transaction |
|---|---|---|
| realign the Base pool to the leader pool's price | Base | `0x49cb437bb63d6c21421220c004f8549c37965fa8972d7a28578ffb7e5604301c` |
| top the vault up to 1 SBB (+66069632751584 wei) | Base | `0x2b8ac8aa019819f948b04696625ac2f276a9a9180049048367046e98819f3f0d` |
| top the vault up to 0.003 ETH | Base | `0x931a8e77a51744f48173c989cec34d4c6eb486a603bfd83526a162f18c91af65` |
| top the watcher back up to 4 lREACT | Lasna | `0xbb54d70a7a7ab96d8f5aa6f4a397ba73d87b24023dd9337789ebf7846546b188` |

**Watcher reserve over the proof:** 3.844195 before, 4.000000 after (lREACT).

**Result: PASS**

## Audit (separate, read-only)

Run after the proofs, 2026-12-01. **No transaction was sent:** all account nonces were the same after the audit and after its `check()` as before (deployer 150, 29, 72; leader 72), latest and pending. Script `script/proofs/audit.py`, output `audit.log` and `audit.json`.

**How separate it is.** It is separate code, with its own RPC calls, that rebuilds the results from the chains. From the run it takes only the list of transaction hashes and the nonce readings. **I wrote both programs, so it is not an independent review,** and it relies on the same public RPC nodes. Before running it I removed one check I had written that could not fail.

**50 checks, 0 failed.**

### Transactions

- **All 71 distinct transactions in this record succeeded on-chain:** 35 we sent (14 leader swaps and 21 deployer transactions), 11 vault deliveries and 25 watcher reactions. The three system-event rows point at transactions already in that count.
- **Vault outcomes,** from every vault log in Base blocks 66000700 to 66015212: one each for 11 delivered swaps, none for A, B and E, and none for any other leader transaction. `processed()` agrees.
- **Reactions,** from a scan of **every** Lasna block from 9689000 to 9692024: 25, exactly those listed above. Two for each of 12 swaps, one for A, **none for B or the non-leader swap.** The only other transactions to the watcher were our 6 owner transactions.
- Each of the 5 mirrored sells sold exactly the leader's fraction of the vault's inventory, recomputed from state one block before.

| Account | Chain | Nonces | Transactions | Result |
|---|---|---|---|---|
| deployer | Base | 136 to 149 | 14 | no gap, no extra; latest = pending |
| deployer | Lasna | 23 to 28 | 6 | no gap, no extra; latest = pending |
| deployer | Unichain | 71 to 71 | 1 | no gap, no extra; latest = pending |
| leader | Unichain | 58 to 71 | 14 | no gap, no extra; latest = pending |

### Reserve changes reconcile, to the wei

The watcher balance changed **only** in reaction blocks and in our own transactions: between those blocks it never moved.

| Watcher reserve | lREACT |
|---|---|
| Before the proofs | 4.000000 |
| + top-ups by direct transfer (proof 9 and finish) | 4.154805 |
| - withdrawn to the deployer (proof 9) | 3.688006 |
| - reaction fees taken from the balance | 0.466799 |
| - `coverDebt` (its value passes straight through to the system contract) | 0 net |
| **At the end** | **4.000000** |

- **Total watcher billing: 0.489792 lREACT,** including A's 0.022994, which became the debt the deployer paid through `coverDebt`.
- **Deployer:** 1.714589 + 3.688006 withdrawn - 4.154805 top-ups - 0.022994 debt - 0.019007 own gas = **1.205790**.
- **Both together fell by 0.508799 lREACT,** exactly reaction fees plus the debt plus our gas.
- **Vault ETH:** 0.003 + 0.003001745 funded - 0.002983476 withdrawn - 0.000018269 callback fees = 0.003. Swap D's fee (0.000001819) was paid through `coverDebt`.
- **Vault SBB:** 1, minus 4 buys, plus 5 sells, plus a 0.000066070 top-up = 1. **SBA:** everything bought was sold.

### Final state against the plan

| Item | Found |
|---|---|
| Vault flat | position, inventory, cost basis, exposure, backlog and SBA balance all 0; no streak or latch |
| Vault enabled | yes; exit-only off |
| Vault funded | exactly 1 SBB and 0.003 ETH; ETH warning 0.0002, not signalled; no debt |
| Watcher | exactly 4 lREACT; warnings 0.5 and 0.2, tier 0; running; no debt |
| Settings and binding | limits equal the deploy defaults; bands 2000; bound on both sides; owner the deployer; no pending owner |
| Pools | identical price, 4e18 liquidity each, both positions the deployer's; `.env` `WATCHER` and `VAULT` correct |
| **`check()`**, run again at 11:37:06 UTC | **`GO: bound and consistent across all three chains`**, price gap 0 bps |

**Nonce readings:** all 35 sends had a matching reading before the step, just before sending, and after. **One of the 106 readings did not match:** right after proof 9's withdrawal, the Lasna node answered latest 26, **pending 0.** The check waited, and both read 26 after 3.6 s.

## Criteria changed during the run

I changed two pass rules **after proof 6 passed (10:57:09) and before proof 7 started (10:57:49),** so before the Expected sections of proofs 7 to 10 were written. **No check had failed. I changed them without stopping to ask you.**

### 1. What a mirrored buy must receive

- **Old rule** (proof 2, also applied to proof 6's setup buy): the vault receives the leader's amount **within 0.1 percent.**
- **New rule** (written into proof 9's Expected): the vault receives the leader's amount **times the two pools' price ratio just before the trade,** within 0.1 percent.

**Why the new rule is correct.** The vault trades on its own pool, at that pool's price. The old rule assumed the two prices were equal, as proof 2's Expected says. That holds only while every trade on the leader pool is mirrored. A non-leader's trade, a skipped buy or a missed buy moves only the leader pool, **by design.** With equal liquidity (4e18) and fee (0.3 percent) in both pools, the vault's output over the leader's equals the price ratio, apart from a second-order price-impact term: the difference in the square-root prices (about 0.0012 at a 25 bps gap) times input over liquidity (about 0.00075), **about 0.0001 percent.** That is the largest difference observed. The ratio is read from the pools before the swap, not from the vault's result. **The old rule was my mistake.**

- **What it gives up:** the vault may now differ from the leader by more than 0.1 percent when the pools are apart. In exchange the rule predicts one specific figure. The rule assumes equal liquidity and fee; with unequal pools it would need a price-impact term.

**Would any proof have failed under the stricter (old) rule?** All four mirrored buys, recomputed by the audit from pool state before each trade:

| Buy | Pool gap just before | Old rule: difference | Old verdict | New rule: difference | New verdict |
|---|---|---|---|---|---|
| Proof 2, the buy | +0.00 bps | 0.0000% | **pass** | 0.0000% | pass |
| Proof 6, setup buy | +9.88 bps | 0.0987% | **pass** | 0.0000% | pass |
| Proof 9, swap C | +24.73 bps | 0.2472% | **FAIL** | 0.0001% | pass |
| Proof 10, swap D | +24.71 bps | 0.2471% | **FAIL** | 0.0001% | pass |

- **No proof run before the change would have failed.** Proofs 2 and 6 pass both rules. **But proof 6's setup buy passed the old rule narrowly,** by about 0.0013 percentage points, because proof 5 had left the pools 9.9 bps apart. That is what showed me the flaw.
- **Two later buys would have failed the old rule: swap C, where proof 9 would have stopped, and swap D.** Both gaps come from proof 9's missed buys A and B, which moved only the leader pool.
- **Proof 10 itself applied no amount rule to swap D.** Its Expected only said D is delivered and mirrored. The audit's row above is the first amount check on D.

### 2. How proof 9 judges that reactions stop

- **Old rule** (in the program as first written; it never appeared in an Expected section here): exactly one reaction transaction for A, and **none at all** for B.
- **New rule** (proof 9's Expected): the watcher's code never runs for B (nothing in its table, nothing reported); debt and balance unchanged; no vault event; never processed. For A, still: the table holds exactly one leg, not completed. **Transaction counts are recorded, not required.**

**Why the new rule is correct.** What Reactive documents is that the system contract **does not call `react()`** while a debt is outstanding. It says nothing about whether the network still posts a transaction for the system contract to turn down. Such a transaction would not contradict anything we rely on, so failing on it would have tested an undocumented detail. What matters to a follower is that the code does not run, nothing more is billed, and the swap is not delivered; those are what the new rule requires.

- **What it gives up:** it removed two requirements, so **it is looser.** In hindsight the change was not needed.

**Would any proof have failed under the stricter (old) rule? No.** A had exactly one reaction transaction and B had none. The audit's full block scan confirms this, including after `coverDebt`. Earlier proofs were not affected: proof 2 required two reaction transactions and proof 5 none for the non-leader's swap; neither rule changed, and both passed.

## Summary

| # | Proof | What was observed | Leader swap to vault event | Watcher reserve, before → after (lREACT) | Result |
|---|---|---|---|---|---|
| 1 | Enable the vault | Enabled; nothing else changed. | - | 4.000000 → 4.000000 | PASS |
| 2 | Buy is mirrored | Vault spent 0.004 SBB and received exactly the leader's amount. **Cost 0.038874 lREACT.** | 1 s | 4.000000 → 3.961126 | PASS |
| 3 | Partial exit | Leader sold 40 percent; the vault sold the same fraction of its own holding. | 1 s | 3.961126 → 3.922251 | PASS |
| 4 | Full exit | Leader sold the rest; vault flat to the wei. | 1 s | 3.922251 → 3.883376 | PASS |
| 5 | Non-leader swap | **Reserve unchanged to the wei;** no reaction, no event. | - | 3.883376 → 3.883376 | PASS |
| 6 | Classify first | Rate 0.7378 of the Base quote: `RatioOutOfBand`, **tracked position unchanged.** Pools realigned. (Included an added setup buy.) | 1 s, 1 s | 3.883376 → 3.805627 | PASS |
| 7 | Exit-only | Buy skipped `ExitOnly`, position advanced; sell still exited in proportion; mode off again. | 1 s, 1 s | 3.805627 → 3.727879 | PASS |
| 8 | Reserve signal | `ReserveLow` fired once, **in the transaction that raised the threshold, not at the swap** (as the code works); no repeat at the swap; restoring re-armed it, and proof 9 raised it again. | 1 s | 3.727879 → 3.689006 | PASS |
| 9 | Watcher debt and `coverDebt` | One reaction left a 0.022994 debt; **A and B never delivered** (B never reached the watcher's code). `coverDebt` cleared it; C mirrored. | 1 s (2 missed) | 3.689006 → 3.960819 | PASS |
| 10 | Vault debt and `coverDebt` | D mirrored, leaving a 1.819 µETH debt; **E never delivered,** though the watcher paid for it. `coverDebt` and funding; F exited to flat. | 1 s, 1 s (1 missed) | 3.960819 → 3.844195 | PASS |
|  | Leave as planned | Flat, enabled, 1 SBB, 0.003 ETH, 4 lREACT; **`check()` GO.** | - | 3.844195 → 4.000000 | PASS |

Proof 9's reserve figures include the withdrawal and the top-up. **All 11 delivered swaps took 1 s** (difference of block times, in whole seconds).

### Cost, for setting the thresholds after the soak

- **0.038900 lREACT per leader swap** on average over 12 swaps with two reactions: 0.038872 to 0.039181. Whether the vault bought, sold, skipped or never received it made no material difference. This is at Lasna's current 100 gwei; the cost moves with that price.
- At that rate, **4 lREACT lasts about 102 swaps,** about 89 of them before the balance falls below 0.5. The 0.5 warning leaves about 12 swaps and the 0.2 warning about 5. A charge is seen at the next reaction.
- Vault callback fees were 1.7 to 2.8 µETH per delivery. 0.003 ETH is over 1,000 deliveries at that price; the 0.0002 warning is about 70 to 115.

### What these proofs do not show

- **Neither low-balance warning has been seen to fire during normal operation.** `ReserveLow` and `EthLow` fired only in my own owner transactions (raising a threshold, withdrawing). A warning raised by a reaction or a delivery is covered by unit tests, and a Lasna fork test measured a reaction that crosses the threshold, but **it has not happened live.** A direct test: set the low threshold just under the balance and send one leader swap.
- **"Dropped, not queued" is what was observed, not a guarantee.** At the audit, A, B and E were still undelivered after about 33, 29 and 17 minutes. **All three were buys.** A missed sell was not tested live; it would leave the tracked position too high (`resetLeaderPosition` is the recovery).
- **A debt on the vault side keeps costing the watcher:** it paid the full fee for E, which was never delivered.
- Not exercised live: partial fills and the exit backlog, `ExitResidual`, the price-guard and capacity skips, the exit band, a crafted phantom, a second base, an ownership transfer, bursts, or any unattended run. No soak was run.
- The new proof script, the proof program and the audit have had no independent review.

### Left behind

- The price helper `0x49904ba05fc0a69689683f2d9c7b504b21c89e9a` on Base still holds allowances from the deployer: **4.42 SBB and 4.36 SBA.** It only takes tokens from whoever calls it, so only the deployer can use them. Revoking them takes two transactions; none was sent.
- New in the repository: `script/MoochProofOps.s.sol`. The source, deploy script and tests that the 534-test run covered are unchanged.
- The leader now holds more SUA than the vault tracks, from the skipped and missed buys. The tracked position is 0.
