# Soak report: the new pair

> **Curated copy.** This is an internal record. **Nothing here is an audit, and the code is not audited.** Where a record says "independent" or "reviewer", it means a separate internal review pass; no outside person or firm took part. The text below is the dated record as written. Nothing was removed.
>
> **Read with care:** This is the soak of the current deployment.

Generated from `log.jsonl`. These are counts, not a reliability claim.

**Status: COMPLETE**

- Leader swaps sent and verified: 25 of 25 planned; 25 met every rule.
- Foreign swaps with the watcher reserve unchanged to the wei: 3 of 3.
- Warnings: reserve fired 1 time(s), eth fired 1 time(s).
- Reorg re-checks, about ten minutes after each swap: transaction intact 25 of 25; block hash changed with the transaction intact 6. Not yet re-checked: 0.
- Realigns of the Base pool: 1.

## Reserve cost per leader swap (lREACT)

25 swaps: total 0.972340, mean 0.038894, median 0.038874, min 0.038872, max 0.039354.

| outcome | swaps | mean cost |
|---|---|---|
| BelowMinBuy | 1 | 0.038874 |
| ExposureExceeded | 1 | 0.038874 |
| InsufficientInventory | 1 | 0.038874 |
| WindowCapExceeded | 1 | 0.038874 |
| buy | 10 | 0.038874 |
| sell | 11 | 0.038918 |

## Per swap

| id | outcome | latency s | reserve cost | reserve after | vault fee µETH | reaction gas |
|---|---|---|---|---|---|---|
| A1 | BelowMinBuy | 1 | 0.038874 | 3.961126 | 1.346 | 190508, 119291 |
| A2 | buy | 1 | 0.038874 | 3.922251 | 2.377 | 190520, 119315 |
| A3 | buy | 1 | 0.038874 | 3.883376 | 1.817 | 190520, 119315 |
| A4 | buy | 1 | 0.038874 | 3.844502 | 1.817 | 190520, 119315 |
| A5 | buy | 1 | 0.038874 | 3.805627 | 1.818 | 190520, 119315 |
| A6 | buy | 1 | 0.038874 | 3.766753 | 1.818 | 190520, 119315 |
| A7 | ExposureExceeded | 1 | 0.038874 | 3.727879 | 1.193 | 190520, 119315 |
| B1 | sell | 1 | 0.038874 | 3.689004 | 1.695 | 190532, 119303 |
| B2 | sell | 1 | 0.038874 | 3.650129 | 1.695 | 190544, 119315 |
| B3 | WindowCapExceeded | 1 | 0.038874 | 3.611255 | 1.193 | 190520, 119315 |
| C1 | sell | 1 | 0.039354 | 3.571901 | 1.695 | 190544, 124111 |
| C2 | sell | 2 | 0.038872 | 3.533029 | 1.694 | 190533, 119304 |
| C5 | sell | 1 | 0.038874 | 3.494154 | 1.695 | 190532, 119303 |
| C6 | sell | 1 | 0.038874 | 3.455280 | 1.724 | 190544, 119315 |
| C7 | sell | 1 | 0.038874 | 3.416405 | 1.695 | 190544, 119315 |
| D1 | buy | 1 | 0.038874 | 3.377531 | 1.839 | 190520, 119315 |
| D2 | buy | 1 | 0.038874 | 3.338656 | 1.818 | 190532, 119315 |
| D3 | buy | 1 | 0.038874 | 3.299782 | 1.818 | 190508, 119291 |
| D4 | buy | 1 | 0.038874 | 3.260907 | 1.818 | 190520, 119315 |
| D5 | sell | 1 | 0.038874 | 3.222033 | 1.695 | 190544, 119315 |
| D6 | buy | 1 | 0.038874 | 3.183158 | 1.817 | 190532, 119315 |
| D7 | sell | 1 | 0.038874 | 3.144284 | 1.695 | 190544, 119315 |
| D8 | sell | 1 | 0.038874 | 3.105409 | 1.695 | 190544, 119315 |
| E1 | sell | 1 | 0.038874 | 3.066535 | 1.727 | 190532, 119303 |
| E2 | InsufficientInventory | 1 | 0.038874 | 3.027660 | 0.927 | 190520, 119303 |
