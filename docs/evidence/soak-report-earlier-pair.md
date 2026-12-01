# Soak report

> **Curated copy.** This is an internal record. **Nothing here is an audit, and the code is not audited.** Where a record says "independent" or "reviewer", it means a separate internal review pass; no outside person or firm took part. The text below is the dated record as written. Nothing was removed.
>
> **Read with care:** This is the soak of an **earlier pair of contracts, since retired,** on other pools. Its costs and gas figures do not apply to the current deployment.

Generated from `soak-log.jsonl` (raw log kept beside this file). Results are counts, not a reliability claim.

## Outcome

- Leader swaps sent and observed: 22. Outcomes matching the declared expectation with every invariant holding: 22 of 22. (1 of these matched by hand after a stop, see below)
- Matched by hand: P3.burst leg 1, leader tx 0x015e24a6ac4b80376cd1769db9a8d455dc94a1612cc2544eeca22dece3220bdc (Unichain block 68243590): the vault emitted exactly one Mirrored (buy, 0.005 in, 4316987664171676 out, not clipped) and LeaderPositionUpdated (57074402189707891 to 61391389853879567) in Base tx 0x9605d3ff6783989777448c331587242098c72da7b5588603d5f0c67a187479f6, block 60870752; the live ledgers reconcile to it exactly. Leg 2 reverted out of gas at the leader (tx 0xa18d1a469a7ec602bd64c1d644a36b1a5eb47904931ba62c9cd13c128e1580da) and produced nothing; it is not counted as a swap.
- Foreign swaps and dust (no vault event expected): 4, all as expected: yes.
- Anomalies in the final run (run 3): 1 : align did not bring the gap under 20 bps (now 20.12)
- Earlier stops (each was a stop on the anomaly rule, not a vault fault): run 1: reorg detected for 0x90c36678c01123d2a4d9ab9003499311eca733fb02713f0f12f985c466ecb748; run 2: leader swap reverted: 0xa18d1a469a7ec602bd64c1d644a36b1a5eb47904931ba62c9cd13c128e1580da
- Skip reasons that fired, all by design: BelowMinBuy x1, ExposureExceeded x1, GuardTripped x1, InsufficientInventory x1, WindowCapExceeded x3
- Duplicate outcomes: 0 (each leader transaction produced exactly one Mirrored or Skipped event).
- Reorg re-checks (about ten minutes after each swap): transaction intact (same height, success, same amounts) 22 of 22; block hash changed with the transaction intact (benign reorg observations) 14.
- Realigns of the local pool: 8.

## Latency (leader swap block to vault mirror block, block timestamps)

- p50 1.0 s, p95 2.0 s, max 2.0 s over 21 swaps (one second resolution).
- First observation by the monitor after send (3 s polling, an upper bound): p50 4.1 s, max 14.0 s.

## Callback gas (delivery transaction, limit 650,000)

- min 119989, median 231701, max 339030.

## Cost

- lREACT per leader swap: mean 0.0570, max 0.0572.
- lREACT per foreign swap (watcher reacts, no callback): 0.0257, 0.0237, 0.0237.
- Watcher reserve: 5.8861 at start, 4.5596 at the end (last heartbeat, the run did not reach its final state), 1.3264 consumed.
- Vault ETH fee per callback: mean 1.53e-06 ETH.

## Buys

- Effective minimum-output floor cleared by (percent above the floor, per mirrored buy): 3.08, 3.08, 3.08, 3.08, 3.08, 3.09, 3.09, 3.09, 3.58.

## Final ledger state

- The run did not reach its final state (see anomalies).

## Per-swap table

| id | outcome | latency s | gas | lREACT | notes |
|---|---|---|---|---|---|
| P0.flatten | Mirrored exit | 1 | 207303 | 0.0572 | leader 1.0000 vault 1.0000 |
| P1.B1 | Mirrored buy | 1 | 339030 | 0.0570 | margin 3.08% (leader floor) |
| P1.B2 | Mirrored buy | 1 | 249601 | 0.0570 | margin 3.08% (leader floor) |
| P1.B3 | Mirrored buy | 1 | 250382 | 0.0570 | margin 3.08% (leader floor) |
| P1.B4 | Mirrored buy | 1 | 250334 | 0.0570 | margin 3.08% (leader floor) |
| P1.B5 | Mirrored buy | 2 | 250410 | 0.0570 | margin 3.08% (leader floor) |
| P1.B6 | Skipped ExposureExceeded | 2 | 150627 | 0.0570 |  |
| P2.X1 | Mirrored exit | 1 | 231701 | 0.0570 | leader 0.2500 vault 0.2500 |
| P2.X2 | Mirrored exit | 2 | 231549 | 0.0570 | leader 0.3333 vault 0.3333 |
| P2.W1 | Skipped WindowCapExceeded | 1 | 150669 | 0.0570 |  |
| P2.burst.1 | Skipped WindowCapExceeded | 2 | 150681 | 0.0570 |  |
| P2.burst.2 | Skipped WindowCapExceeded | 2 | 150681 | 0.0570 |  |
| P3.T1 | Skipped BelowMinBuy | 1 | 151909 | 0.0570 |  |
| P3.G1 | Skipped GuardTripped | 1 | 233093 | 0.0570 |  |
| P3.B7 | Mirrored buy | 1 | 267482 | 0.0570 | margin 3.09% (leader floor) |
| T1.burst.1 | Mirrored buy | 1 | 253554 | 0.0570 | margin 3.09% (leader floor) |
| T1.burst.2 | Mirrored buy | 1 | 250350 | 0.0570 | margin 3.09% (leader floor) |
| T2.E1 | Mirrored exit | 2 | 230804 | 0.0570 | leader 0.5000 vault 0.5000 |
| T3.CLIP | Mirrored buy | 1 | 250417 | 0.0570 | margin 3.58% (leader floor) |
| T4.E2 | Mirrored exit | 2 | 207303 | 0.0570 | leader 1.0000 vault 1.0000 |
| T5.E3 | Skipped InsufficientInventory | 1 | 119989 | 0.0570 |  |
