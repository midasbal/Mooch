---
title: Measured figures
summary: Latency, cost and what the chains did when we watched. Every number comes with its method, because a number without a method is a mood.
group: dev
order: 13
mark: figures
github: README.md
related: verification-and-evidence,testing,funding-and-costs
---

## The table

| What | Result |
|---|---|
| Leader swap to vault event | 1 s in 35 of 36 delivered callbacks, 2 s in one (11 in the proofs, all 1 s; 25 in the soak) |
| Watcher cost per leader swap | **0.0389 lREACT** (soak, 25 swaps: mean 0.038894, median 0.038874, range 0.038872 to 0.039354; proofs, 12 swaps: mean 0.038900) |
| Cost of a swap by someone else on the leader's pool | **0.** Reserve unchanged to the wei, 4 of 4 |
| Callback fee paid by the vault | 0.93 to 2.38 µETH in the soak (mean 1.69; skips are the cheaper ones), 1.7 to 2.8 µETH in the proofs |

[[Measured figures, README|README.md#measured-figures]]

## Methods

- **Latency** is the difference of block timestamps between the leader's Unichain block and the vault's Base block. Timestamps have one-second resolution, so these are 1 s differences, not a measurement of a second. Testnet, light load.
- **Watcher cost** is two reactions per swap, about 190,000 and 119,000 gas, at Lasna's gas price of about 100 gwei. The cost moves with that price. The highest figure is the reaction that also emitted a warning. Whether the vault bought, sold or skipped made no material difference. The watcher is charged the same when the vault never receives the callback.
- **Callback fee** is what the vault paid for delivery, at testnet prices. Mainnet costs were not measured.
- **Gas the vault receives** is about 612,700 of an 800,000 request, from replays of live deliveries. The gas probe reproduced the gas a live delivery gave the vault exactly. On 2026-12-01 the demo token needed at most 424,511 (the first buy) and 405,785 for the worst exit.

## The soak

One scripted run of about 80 minutes, 40 of them spent waiting for the hourly buy window to end. It stops at the first result that is not as declared.

- **25 of 25 leader swaps met every rule.** They included buys, proportional sells and a full exit, buys cut down by the per-trade cap and by the room left under the exposure cap, and the skips `BelowMinBuy`, `ExposureExceeded`, `WindowCapExceeded` and `InsufficientInventory`.
- **3 of 3 swaps by someone else** left the watcher's reserve unchanged to the wei.
- **Both warnings fired once during operation:** `ReserveLow` from a reaction, and `EthLow` from a delivery.
- The vault ended flat.

## Reorg observations

About ten minutes after each soak swap, the leader's transaction was read again on Unichain Sepolia. In 25 of 25 it was intact: same block height, successful, same amounts. In 6 of 25 the hash of that block had changed since the first read. In the soak of the earlier deployment, 22 of 22 were intact and 14 had a changed block hash. We saw no leader swap reorganized away, which says nothing about whether it can happen. Our inference, not confirmed, is that these hash changes come from preconfirmed blocks being replaced by the sealed block at the same height.

## Coverage of real leaders

From a 7-day sample of 23 leader-like wallets on Unichain mainnet, 518 swaps (November 2026): 29.7 percent (154 of 518) are mirrorable by the current detection rule, 35.9 percent have a native-ETH leg, and 31.5 percent are Uniswap v3 only. The native-ETH and v3 figures were classified under an earlier, stricter rule, and the sample is thin, with wallets chosen by behaviour filters. Treat these as indications, and run the coverage tool on your own leader.
