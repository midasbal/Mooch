# Evidence

The records behind what this project says about itself. **The code is not audited. It was reviewed internally.** Nothing in this folder is an audit. Where a record says "independent" or "reviewer", it means a separate internal review pass; no outside person or firm took part.

**Start with [full-loop.md](full-loop.md):** one buy and one partial exit, each followed from the leader's swap on Unichain Sepolia, through the watcher's reactions on Reactive Lasna, to the delivery on Base Sepolia.

## The current deployment

| Record | What it is |
|---|---|
| [DEPLOY-record.md](DEPLOY-record.md) | The redeploy: addresses, pools, every transaction, and the later change of the watcher's warnings |
| [PROOFS-live.md](PROOFS-live.md) | The ten live proofs, each with its expected result written first, and the two pass rules changed during the run |
| [soak-report.md](soak-report.md) | The soak: 25 leader swaps and 3 swaps by someone else |
| [soak-report-earlier-pair.md](soak-report-earlier-pair.md) | The soak of an **earlier, retired** pair of contracts. Kept for its reorg observations |

## Internal reviews, and the build passes they led to

In date order. Each describes the code **as it stood then.** Later passes changed the code and corrected some statements.

| Date | Record | What it is |
|---|---|---|
| 11-18 | [REVIEW-watcher.md](REVIEW-watcher.md) | Adversarial review of the watcher |
| 11-19 | [REVIEW-vault.md](REVIEW-vault.md) | Adversarial review of the vault |
| 11-20 | [REVIEW-legs-only.md](REVIEW-legs-only.md) | Adversarial review of legs-only detection, with the narrowed claim |
| 11-20 | [REPORT-legs-only.md](REPORT-legs-only.md) | Building legs-only detection |
| 11-20 | [REVIEW-legs-only-gate.md](REVIEW-legs-only-gate.md) | Crafted real-v4 operations against it |
| 11-20 | [REVIEW-legs-only-fixes.md](REVIEW-legs-only-fixes.md) | Review of the proposed fixes |
| 11-20 | [REPORT-legs-only-fixes.md](REPORT-legs-only-fixes.md) | Those fixes, including the exit band |
| 11-30 | [REPORT-verification.md](REPORT-verification.md) | Stateful invariants, and a gap found alongside them |
| 11-30 | [REPORT-vault-pass.md](REPORT-vault-pass.md) | Classify-first, exit-only, warnings, position reset |
| 11-30 | [REPORT-watcher-pass.md](REPORT-watcher-pass.md) | Two-step ownership, reserve warning, `coverDebt` |
| 11-30 | [REPORT-batch-review.md](REPORT-batch-review.md) | Review pass: a large exit could sell nothing |
| 11-30 | [REPORT-fix-pass.md](REPORT-fix-pass.md) | Partial exits |
| 11-30 | [REPORT-fix-review.md](REPORT-fix-review.md) | Review pass: extra ticks could run exits out of gas |
| 11-30 | [REPORT-containment.md](REPORT-containment.md) | Containment rules |
| 12-01 | [REPORT-enforcement.md](REPORT-enforcement.md) | The rules enforced on-chain |
| 12-01 | [REPORT-final-review.md](REPORT-final-review.md) | Final review pass before deployment, and the fix pass after it. **That last fix pass had no review of its own** |
| 12-01 | [REPORT-scripts.md](REPORT-scripts.md) | Work after deployment: the corrected callback-gas figures, the bytecode check, the gas probe, the coverage tool. No review pass |

## Rerun: the leader's earlier holdings

[REVIEW-vault.md](REVIEW-vault.md) showed that holdings the leader had **before** the vault learned of them can turn a small sale into a full exit. It was shown on an early version of the vault, so it was **rerun against the current `src/` on 2026-12-01, and it still holds.** Setup: a real vault with the deploy's default limits and both bands, a v4 pool with fee 0.3 percent, spacing 1,000 and liquidity 4e18, and one mirrored leader buy. The leader is then taken to hold 100 times the position the vault tracks.

| Leader sale | Share of the vault's holding sold |
|---|---|
| 1 percent of the true holding | **all of it** (the vault ends flat) |
| 0.5 percent of the true holding | half (4,999 basis points; rounding) |
| Control: nothing hidden, 1 percent | 99 basis points |

Why: the vault measures a sale against the position it tracks, and a sale at least as large as that position asks for everything. The rerun used a local test, not a live trade. The sale fitted the pool's depth and was priced at the market, so no band refused it.

## How the copies were made

- Each copy is the original record with **a note added under its title.** The only other changes are the removal of local file paths (which included a session identifier) and of one wallet address belonging to a third party, and, in `REPORT-fix-review.md` and `REPORT-final-review.md`, one reworded line each: the reviewer is now described as "a separate internal review pass" where the original said "a fresh agent". A script checked that nothing else differs from the originals.
- Before copying, checked offline: **none of the 102 distinct 32-byte values in these records is the private key** of any of 20 addresses (every address that appears in them, including the deployer and the leader, and the earlier spike's and rehearsal's accounts). Each of those values is a transaction or block hash from the project's run records, a pool id computed from its pool key, or, in one case, a transaction confirmed inside the block the record names. No email address, credential pattern, keyed RPC URL or IP address was found.
- Some records describe how the project's `.env` file was handled. They contain no private key.

## Not included

The records refer to things that are **not published here:** the first sixteen build reports (an earlier design), research notes, plans, run logs, mutation logs and driver scripts. Those references do not resolve. A few figures in the project's documents rest partly on the unpublished research notes: the share of swaps with a native-ETH leg or on Uniswap v3 alone, how rare Uniswap v2 was, the median wallet's coverage, the count of sales into ETH, and what Reactive's documentation says about delivery and finality.
