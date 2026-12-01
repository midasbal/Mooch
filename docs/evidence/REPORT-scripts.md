# Report: threshold change and the remaining scripts

> **Curated copy.** This is an internal record. **Nothing here is an audit, and the code is not audited.** Where a record says "independent" or "reviewer", it means a separate internal review pass; no outside person or firm took part. The text below is the dated record as written. Removed from this copy: a third party's wallet from the research sample.
>
> **Read with care:** Its first section is current. Where later sections differ from it, they are superseded; they also describe a README that has since been rewritten. Where 670,000 or 520,000 appear in it, they are the old figures being corrected, or values that tests use.

2026-12-01. No git commands run by me. No key printed or logged. One live transaction (part 1). Everything else was read only or on local forks.

## Cleanup before committing (2026-12-01, later)

No git commands run. No key printed or logged. No live transaction. All Forge runs were in scratch copies without `.env`. The sections after this one are the earlier work; where they differ, this section is current.

### 1. The current `src/` reproduces both deployed contracts. CONFIRMED

- `src/` was not edited. All 6 files match the hash list written before the deploy (`script/redeploy/tree-534pass.sha`).
- **Clean build** (fresh folder: `foundry.toml`, `src/`, `lib/`): solc 0.8.30+commit.73712a01, optimizer 200, via IR, cancun, `bytecodeHash: none`.

| | Watcher (Lasna) | Vault (Base) |
|---|---|---|
| Deployment transaction input = local creation bytecode + expected constructor arguments | **byte for byte** (9,791 + 320 bytes) | **byte for byte** (26,580 + 640 bytes) |
| Runtime code = local code with immutables filled in, each an expected value | **all 8,328 bytes** | **all 24,116 bytes** |
| Metadata trailer, both sides | `a164736f6c634300081e000a` | the same |

- **The explorer route also reproduces:** solc alone, given each contract's standard JSON input (what verification uses), produces the same bytecode. This matters with `via_ir`, where a different set of files can change the output.
- **A correction to the premise. No metadata hash is in either deployed contract.** The trailer holds only the solc version. I changed one NatSpec line in an in-memory copy of each: **the bytecode stayed identical; only the metadata JSON changed.**
  - So NatSpec is part of the metadata, but the chain does not commit to it. Bytecode comparison cannot detect a comment edit.
  - What shows the source is unchanged is the pre-deploy hash list. Leaving `src/` alone is still right.
  - **Expected on explorers, not tested:** nothing was submitted. Explorers that compare bytecode should verify. Sourcify's exact match needs an embedded metadata hash, so expect at most its ordinary (partial) match.
- **Ready for later,** in `script/verify/`: both standard JSON inputs, both constructor arguments, `repro.py` and `standard_json.py`.

### 2. The failing fork test. FIXED (test only)

`MoochContainmentGasFork` now forks **block 65,995,054**, one before the live pool was created. It still asserts the pool is absent there. All 12 tests pass. **It needs an RPC that still serves that block;** if the public node stops, `setUp` fails rather than skips.

### 3. The deploy script refuses callback gas below 800,000. DONE

- `MIN_DEPLOY_CALLBACK_GAS = 800_000`, applied where every live step reads `CALLBACK_GAS`: `watcher()`, `vault()`, `bind()`, `align()` and `check()`. So `check()` also rejects a watcher that requests less. The raw value is tested before it is cut to 64 bits.
- **3 new tests:** 0, 520,000, 650,000, 700,000 and 799,999 refused; 800,000 and 900,000 accepted; an oversized value refused; all five entry points refuse; the contract itself still accepts 650,000.
- **Real read-only run:** `check()` with 799,999 is REFUSED; with 800,000 it is GO.
- README and PLAN.md state the corrected figures (about 612,700 at 800,000; about 465,000 at 650,000), that the 650,000 minimum is too permissive, that the script enforces 800,000, and why the `src/` comments stay. `.env.example` says the same briefly.

### 4. Coverage tool and the leader's liquidity. IT DID NOT ALWAYS ANSWER NO-GO. Fixed

The one existing test covered an add the leader sent and paid for. **The old tool answered only CAUTION, not NO-GO, in 6 of 13 add and remove cases tried:**
- a relayed removal paid to the leader through a router;
- five removals whose proceeds go to another address (including burning the position).

It looked only at transactions that moved the leader's ERC20 tokens.

**Fix:** it also keeps the leader's position-NFT transfers, and for configured pairs reads **every liquidity change in their pools** in the window. A change is the leader's if the leader sent the transaction, or if it changed a PositionManager position the leader owns. All 13 cases now give NO-GO, with the base as either currency.

**Two new things make GO impossible:** data without a complete search (including files saved earlier), and a configured-pool change that moves the leader's tokens but cannot be tied to it or ruled out. A failed search, an unreadable owner, or more changes than the limit is also partial data.

**Real runs:**
- **The deployer as "leader"** over today's real add (U5, PositionManager) and removal (U6, router): **NO-GO**, both found. The old tool would also have caught these two.
- **The new ownership route's inputs, checked on the real chain:** U5's log carries position 8134; `ownerOf` returns the deployer; a nonexistent position's revert is recognised; a wallet owning nothing is attributed nothing. **The previously missed cases are proven only on a simulated chain.**
- **Our leader, the same blocks as before:** 32 of 32 mirrorable, no liquidity, CAUTION. The same transactions and logs as the earlier recording, which this run replaced as the test fixture.

**So "NO-GO whenever" holds only for what can be tied to the leader.** Not covered (listed in README):
- a change through another router or contract, **sent by someone else,** that pays the leader indirectly or not at all. CAUTION if the leader's tokens move; **not seen** if they do not;
- a hooked or unusual-fee pool of the pair that no leader transaction in the window shows;
- positions held through someone else's contract, or not touched in the window;
- **liquidity on the destination chain. The tool reads only the leader's chain, so the leader providing liquidity to your local pool is not checked;**
- only Uniswap v4;
- ownership is read as of now. For an old window, a position that changed hands since can be misjudged.

**It can also answer NO-GO wrongly** (a hook changing liquidity inside the leader's swap; a bundled transaction with someone else's change). Cost: a third log query per 1,000 blocks, plus one or two calls per liquidity change. On a busy pool the 5,000 limit may be reached, which gives partial data.

### 5. Tests

| What | Result |
|---|---|
| Full suite, **first run** | **554 pass, 2 FAIL, 3 skipped.** Not green |
| Full suite, **second run**, same command, nothing changed | **556 pass, 0 fail, 3 skipped** (the gas-probe tests, on purpose). **Green.** No RPC errors |
| Python tool tests | **57 pass** (the 45, plus 12 for liquidity). The fixture behind 3 of the 45 was recorded again; the test-data builder gained the search record |

**Why the first run failed:** both failures were in `test/fork/MoochLegsGateFork.t.sol` (unchanged). The log has **exactly two RPC errors:** `sepolia.base.org` reset the connection while the fork read the PoolManager's storage. A fork that cannot read storage fails as `EvmError: Revert`. Before the second run I pinned the failing block in a scratch copy: the one test I tried passed alone, and the whole file passed 30 of 30. My earlier full run had passed both tests.

**This can happen again.** Several fork test files read the latest block over a public RPC, with nothing cached. I did not change that.

### Files changed in this cleanup

- `script/MoochDeploy.s.sol`, `test/MoochDeployGuard.t.sol`, `test/fork/MoochContainmentGasFork.t.sol`
- `tools/leader_coverage.py`, `tools/tests/test_leader_coverage.py`, `tools/tests/fixtures/leader_receipts.json`
- `README.md`, `.env.example`
- Notes: `PLAN.md`, this report, `script/verify/`

### Still open after the cleanup

- README's live-evidence section still describes the old pair, and its scope section still says this code "is not yet deployed". **Both are wrong; worth fixing before the commit.** Much of PLAN.md is also out of date.
- Some older fork tests still deliver 520,000 as the least the vault receives.
- Multi-base `watcher()`, `vault()` and `align()` have still not been run.
- **No independent review** of this work or the earlier script work.

---

## Read this first: the vault gets less callback gas than we said

**At the 800,000 request, the vault receives about 612,700 gas, not 670,000.** At the watcher's minimum request of 650,000 it receives about **465,000, not 520,000.**

The request is the gas limit of the whole delivery transaction. Our figure took off only the proxy's 130,000 reserve. It missed the transaction's base cost and the proxy's own work before it calls the vault.

| Where 800,000 goes | Gas |
|---|---|
| Delivery transaction's base cost (varies a little with the calldata) | about 25,300 |
| Proxy's own work before the call | 31,978 |
| Proxy's reserve (`_extraGas` 80,000 + `_maxChargeGas` 50,000, read live) | 130,000 |
| **Reaches the vault** | **612,699 to 612,722** |

**Evidence:** I replayed four soak deliveries (A2, A7, B1, E1) on local forks and traced them. Each replay used exactly the gas the live transaction used.

**What it means:**
- **The deployed pair is fine.** It requests 800,000, and every probe case fits with at least 159,000 to spare (these tokens, WETH and USDC).
- **At the minimum request the margin is small.** All six cases fit for the demo token. The smallest headroom is 40,543 (first buy); the worst exit has 59,222.
- **Two earlier measurements do not fit at the minimum request:** two exit attempts outside the depth rule (472,000), and the same with mock tokens and a protocol fee (519,500). Earlier notes counted both as inside 520,000. Both fit at 800,000.
- **Some existing fork tests deliver 520,000** as "what the vault receives at the minimum". That premise is about 55,000 too generous. I did not change those tests.
- **Corrected:** README and the deploy script's comment. **Still stale, not edited because `src/` was left alone:** comments in `src/MoochWatcher.sol` (about lines 89 and 90) and `src/MoochVault.sol` (about line 257). PLAN.md and older reports also carry the old figures.

## Before part 1: the soak

It had finished. **COMPLETE:** 25 of 25 leader swaps met every rule; 3 of 3 foreign swaps left the watcher reserve unchanged; the reserve warning and the ETH warning each fired once; all 25 transactions were intact at the later reorg re-check (the block hash had changed for 6). Mean cost 0.038894 lREACT per leader swap. Details: `soak-newpair/report.md`.

## Part 1: watcher warnings. DONE

- **One transaction** on Lasna, block 9698553: low **1.0**, critical **0.4** lREACT. Confirmed at that block and at latest.
- **Strict nonce check:** expected 31. The first reading showed latest 31, pending 0 (the known Lasna glitch). The check waited until both read 31.
- Its only watcher event was `ReserveThresholdsSet`. Reserve unchanged to the wei (3.027660 lREACT). Vault ETH warning still 0.0002.
- **`check()`: GO**, price gap 0 bps. Recorded in DEPLOY-record.md.
- **Two things about how it was done:**
  - To keep Forge in the repository to the one send, I made the pre-send checks with `cast` instead of a Forge dry run.
  - `check()` then needed the key only to get the deployer's address. In the scratch copy alone, I replaced that one line with the public address. Part 2 removes the need (see `DEPLOYER_ADDRESS`).

## Part 2.1: gas probe. DONE

`tools/gas_probe.py`, with `test/probe/MoochGasProbe.t.sol`.

**How it measures:** on a pinned fork, each case goes **through the real callback proxy** with a transaction gas limit equal to the request. A stub placed at the recipient reads the gas handed over for the same calldata. The proxy's reserve is read from the live chain; if it differs at the pinned block, the probe stops.

**Calibration:** for live delivery A2 it measures **612,722**, the same figure as the traced replay.

**Results at 800,000** (gas the vault receives about 612,700; "needs" is the smallest allowance that trades the whole amount):

| Case | SBA (deployed) | WETH (candidate) | USDC (candidate) |
|---|---|---|---|
| First buy | 424,511 | 441,075 | 453,319 |
| Steady buy | 370,135 | 369,414 | 381,658 |
| Proportional exit, 25% | 345,647 | 345,647 | 359,691 |
| Full exit, no boundary | 345,647 | 344,927 | 358,971 |
| Full exit, third-party position on the path | 400,743 | 368,334 | 382,378 |
| Same, 4 bases all holding, every exit feature | 405,785 | 373,736 | 387,780 |
| **Exit code** | **0** | **0** | **0** |

- **The first buy needs the most,** more than the worst exit.
- **At 650,000** (vault about 465,000): the demo token passes; headroom 40,543 for the first buy and 59,222 for the worst exit.
- **Failure path, forced** with a 560,000 request (not a real setting; the watcher's minimum is 650,000): three cases skipped as `CapacityExceeded`, **exit 1.**
- **Exit codes:** 0 all fit; 1 a case does not fit; 2 could not complete. A missing case is never a pass.

**Limits:**
- WETH and USDC had no pool at this fee and spacing, so the probe created one on the fork at a raw 1:1 price. This measures the token's gas, not its real market.
- Balances are written directly on the fork. A token that does not allow that cannot be probed (exit 2).
- The vault is new, built from the repository, not the deployed instance.
- The delivering account is fixed in the probe (the sender of the deliveries seen). If the proxy changes it, the probe fails.
- One block, one state. An upgradeable token can change later.
- **Not built** (listed in PLAN.md, not in this request): a lone-transfer figure, fee-on-transfer and rebasing checks, price impact of a buy.

## Part 2.2: leader coverage. DONE

The rule is in README, "Choosing a leader". `tools/leader_coverage.py` applies it; a test fails if the thresholds in the two differ.

**Please review these thresholds. Several are my choice:**

| Threshold | Source |
|---|---|
| At least 8 mirrorable swaps in 7 days | PLAN.md |
| Median gap under 120 s counts as a bot | the research's filter |
| NO-GO under 25% mirrorable; CAUTION under 80% | **mine** |
| CAUTION when the median trade is over 1% of the origin pool's base side | **mine** |

- **NO-GO from partial data** comes only from facts more data cannot undo: the wallet is a contract, or it provided liquidity in a configured pair. Rates give NO-GO only from complete data of at least 7 days.
- **GO is impossible on partial data,** including any window under 7 days.
- **Missed exits are reported:** a followed token sold or moved away by a route Mooch cannot see.

**Run 1, our leader, 3 hours, configured pair: CAUTION** (short window; bot-like, median gap 83 s, as expected of a script).
- 32 swaps, all mirrorable (18 buys, 14 sells); no missed exit.
- **Checked against our records:** exactly the 32 leader transactions sent in that window (25 soak, 7 proofs), none missing or extra. All 25 soak swaps, which the watcher detected, are classed mirrorable.

**Run 2, research wallet (address withheld), Unichain mainnet, 24 hours, survey: CAUTION** (short window; no pairs given; only 6 mirrorable seen).
- 7 swaps: 6 mirrorable, 1 `ambiguous_legs`; median gap 6,414 s; EIP-7702 account.
- I checked the ambiguous one and one mirrorable one by hand. The ambiguous one has two transfers on each side.

**Limits:**
- It judges the shape of a swap, not delivery or fill. Three of our proof swaps count as mirrorable although they were deliberately missed while a contract was in debt.
- It does not apply the vault's price bands, which need the destination price at that moment.
- It sees only transactions with an ERC20 transfer to or from the wallet.
- Liquidity is seen only if added or removed **inside the window.** An older position is not found.
- Apart from our own wallet's receipts and the one hand check, the other categories are tested on constructed receipts.
- **Not built** (in PLAN.md, not in this request): recommended band widths.

## Part 2.3: up to four bases. DONE, with one gap in what was exercised

**Deploy script:**
- Bases 2 to 4 come from `ORIGIN_BASE_2` / `LOCAL_BASE_2` and so on; their pool fee and spacing default to base 1's. Gaps and a fifth base are refused.
- `watcher()` follows every base and the token. `vault()` checks every pool before deploying, then configures every base. `align()` takes `ALIGN_BASE`.

**`check()` now:**
- reads **the vault's own list of bases from its storage** (slot 17; a test ties this to the real vault). An active base that is not declared, or a declared one that is missing, is NO-GO;
- checks **every** declared base: configuration, all limit fields, slippage cap, local pool and its containment and depth, origin pool, price gap;
- requires the watcher to follow exactly the declared bases and the token;
- refuses **any other active pool** of an active base for a watched or declared token.

**The one limit on "every pool":** the vault cannot list its tokens. A pool for a token that is neither watched nor declared is not visible in state. It cannot trade, because the watcher never reports that token. `check()` says this when it runs. With `VAULT_FROM_BLOCK` it also reads every token from the vault's logs (`tools/vault_tokens.py`), all of the range or NO-GO. The public Base RPC allows 200 blocks per query, so this gets slower as the vault ages (about 2,200 queries per day of age).

**Two choices to know about:**
- All bases must share `TOKEN_DECIMALS` and the default limits. A base needing other limits, such as a 6-decimal stablecoin, is refused.
- **New `DEPLOYER_ADDRESS`:** lets `check()` run without a key. If `PRIVATE_KEY` is also set, the two must match. With a throwaway key, three forced failures at `-vvvvv` never showed it in Forge's raw output.

**Real read-only runs** against the live pair, from a scratch copy, no key, script unmodified:

| Run | Result |
|---|---|
| Plain | **GO**, price gap 0 bps |
| With `VAULT_FROM_BLOCK` = 65995444 (vault deployment) | **GO**, 27 s |
| A second base the deployment does not have | NO-GO: watcher does not follow exactly the declared bases and the token |
| Base 3 declared without base 2 | REFUSED: bases must be numbered without a gap |

**Not exercised:** the live pair has one base, so the four-base checks ran **only locally** (a real four-base vault and PoolManager, a stand-in watcher). The `watcher()`, `vault()` and `align()` entry points **were not run** with several bases, on a fork or live. Their shared helpers (adding a base, the token list, the checks) are tested. **Rehearse on forks before any multi-base deployment.**

## Tests of the earlier work (superseded by section 5 above)

| What | Result |
|---|---|
| Python tool tests (`python3 -m unittest discover tools/tests`) | 45 pass |
| New `test/MoochDeployMulti.t.sol` | 19 pass |
| Existing deploy guard tests | 20 pass |
| Full Forge suite (scratch copy, public RPCs), as the repository stands | **541 pass, 1 fails, 3 skipped.** The skips are the probe's tests |

**The one failure is in `test/fork/MoochContainmentGasFork.t.sol` (unchanged), in `setUp`,** so none of the 12 tests in that file ran. It requires that no SBB/SBA pool at spacing 1,000 exists on the live chain, and today's redeploy created that pool (Base block 65995055). **With its fork pinned one block earlier, in a scratch copy only, all 12 pass.** So every test has passed (534 earlier plus 19 new is 553, which is 541 plus 12), but **the suite is not green as committed.** Fix, not made here: pin that fork to a block before 65995055.

No mutation run and **no independent review** of this work.

## Files

- **New:** `tools/gas_probe.py`, `tools/leader_coverage.py`, `tools/vault_tokens.py`, `tools/tests/` (three test files; a fixture with our testnet leader's receipts), `test/probe/MoochGasProbe.t.sol`, `test/MoochDeployMulti.t.sol`.
- **Changed:** `README.md`, `script/MoochDeploy.s.sol`, `.env.example`, `.gitignore` (adds `__pycache__/`).
- **Unchanged:** `src/`, and every other file in the list from the 534-pass run.
- **Notes:** `DEPLOY-record.md`, `script/thresholds/`.

## Still open after the earlier work (see the current list above)

- **The failing fork test** above.
- README's live-evidence section still describes the old pair, and its scope section still says this code "is not yet deployed". Both are wrong now. PLAN.md is also out of date.
- The stale gas comments in `src/` and the 520,000 premise in the fork tests, above.

## Process

- Forge ran from the repository **once,** for the part 1 send. All other Forge runs used scratch copies without `.env`; Forge's own `git` calls were blocked by a stand-in.
- `cast` and `anvil` ran from folders without `.env`. One `cast 4byte` lookup sent two public function selectors to its signature service.
- The public Base RPC refused tracing, so the delivery traces were made on local forks.
