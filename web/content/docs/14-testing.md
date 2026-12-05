---
title: Testing
summary: Five hundred and fifty-six tests, one invariant campaign, some mutants we killed on purpose, and a plain list of what none of it covered.
group: dev
order: 14
mark: Testing
github: README.md
related: verification-and-evidence,measured-figures,developer-faq
---

The code is not audited. It was reviewed internally.

## The suites

| What | Result on the current tree |
|---|---|
| Foundry suite, fork tests included | **556 passed, 0 failed, 3 skipped** (the 3 are the gas probe's, which run only through the tool) |
| Python tool tests | **57 passed** |

The suite includes unit and integration tests against a real Uniswap v4 PoolManager, crafted adversarial transactions (netted liquidity operations, donations, hostile hooks) run both locally and on a Base Sepolia fork, and fork tests with the deployed test tokens. The fork tests use public RPC endpoints and most read the latest block, so they can fail for network reasons: the first full run of the final tree had 2 failures, both after the public RPC reset the connection, and the second run, with nothing changed, was green.

```bash
forge test
python3 -m unittest discover tools/tests
```

## The invariant campaign

One stateful invariant test checks six properties of the vault against a real PoolManager after random sequences of 16 kinds of action: inventory never exceeds the token balance; tokens leave only to the owner, to the pool in a swap, or as callback gas; the tracked position follows the stated rules; no leader transaction is mirrored twice; cost accounting stays consistent; only the authorized path changes anything.

**640 runs of depth 500, 320,000 calls, no reverts, no breach.** Eight bugs planted on purpose in a copy were all caught. It does not cover the watcher, the caps, ownership transfer, unusual tokens or hooked pools, and no symbolic checks were done. A bounded random search is evidence, not proof.

## Mutation runs

At each pass, hand-written mutants of the lines that pass changed were run against selected tests, mostly without the fork and invariant tests. This is not mutation testing of the whole code.

| Pass | Killed | Notes |
|---|---|---|
| Legs-only detection, crafted gate | 29 of 31 | 2 equivalent; two test gaps found and closed |
| Fixes after that gate | 28 of 28 | |
| Vault pass, buy path | 35 of 36 | 1 equivalent |
| Watcher pass | 29 of 29 | |
| Partial-exit pass | 40 of 42 | 2 equivalent in normal use; 4 first-run survivors were real test gaps, then closed |
| Containment pass | 36 of 36 | one first-run survivor closed with a new test |
| On-chain enforcement pass | 27 of 27 | |
| Last contract and deploy-script fixes | 18 of 18 | |

## The gas probe

`tools/gas_probe.py` pins a Base Sepolia block, reads the proxy's reserve from the live chain, and sends each case through the real proxy on a fork with the watcher's request as the transaction's gas limit, so the vault receives what it would receive live. Six cases: first buy, later buy, 25 percent exit, full exit, full exit with one tiny third-party position on its path, and the same with four bases all holding the token and every exit feature on. Exit code 0 means every case fits, 1 means a case does not fit, and 2 means the probe could not complete, which is not a pass. It does not check fee-on-transfer or rebasing behaviour, or the price impact of a buy.

## Review, and what it did not cover

**The code is not audited. It was reviewed internally:** adversarial reviews of the watcher, the vault and the legs-only design, and three later passes before deployment. Among other things they found that the exit tolerance does not bound a sandwich, that reorgs are an open risk, and that a leader's own liquidity operations can fake a swap.

**No review pass covered:** the last contract change before deployment (the cap of 4 bases) and the script fixes made with it; the operations scripts; the programs that ran the redeploy, the proofs, the checks on them and the soak; and anything built after the deployment, including the tools. The reviews also showed several earlier claims made during the build to be wrong, mostly because the tests behind them could not fail.
