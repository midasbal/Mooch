# Deployment record

> **Curated copy.** This is an internal record. **Nothing here is an audit, and the code is not audited.** Where a record says "independent" or "reviewer", it means a separate internal review pass; no outside person or firm took part. The text below is the dated record as written. Nothing was removed.
>
> **Read with care:** It records the redeploy as it ended, with the vault disabled and nothing yet proven. The vault was enabled and the proofs and the soak ran afterwards (PROOFS-live.md, soak-report.md). Its last section records a later threshold change.

Redeploy, phase 2, 2026-12-01. No git commands run by me. No key printed or logged.

## Status: COMPLETE. The new vault is bound, funded and **DISABLED.**

**The final live `check()` reports `GO: bound and consistent across all three chains`** (10:31:54 UTC, price gap 0 bps), after the last transaction. No proofs and no soak were run. The leader has not traded (nonce 58 before and after), and the new vault has emitted no `Mirrored` or `Skipped` event.

## The new deployment

| What | Chain | Address or id |
|---|---|---|
| **MoochWatcher** | Reactive Lasna (5318007) | `0x688565A4B5ED88b1999305Bdd3B47a290767575c` |
| **MoochVault** | Base Sepolia (84532) | `0xABa540C39e2F78eA4CA2c7dBa5A475099FDb4dc8` |
| New Base pool (SBB/SBA, fee 3000, spacing 1000, no hook) | Base | pool id `0xe5e4c34abeece89b1960fa9435e400d58beae59cec78c61595a85dbfc4e38ce8` |
| New Base pool position (L = 4e18, [-887000, 887000]) | Base | PositionManager NFT **34513**, owned by the deployer |
| Leader pool (SUB/SUA, fee 3000, spacing 60, no hook) | Unichain (1301) | pool id `0xc39fd0d143c229075897b333560531f3c9d8b7619bf4c0975a43cc3d509e518a` |
| Leader pool position (L = 4e18, [-887220, 887220]) | Unichain | PositionManager NFT **8134**, owned by the deployer |

Both pools: `sqrtPriceX96` 78481133232757698235242579969, tick -190 (0.981231 token per base), liquidity exactly 4e18.

`.env`: `WATCHER` and `VAULT` hold the two new addresses (written in lower case; `check()` read them).

## Final state (read from the chains after the last step)

| Item | State |
|---|---|
| Watcher | bound to the vault; not paused or retired; **reserve 4.000000 lREACT;** debt 0; callback gas 800,000; warnings 0.5 and 0.2 lREACT; VERSION 2 |
| Vault | **`enabled` false;** not exit-only; accepts only the new watcher; **1 SBB and 0.003 ETH;** debt 0; ETH warning 0.0002; flat (inventory and leader position 0) |
| Vault settings | every limit equals `defaultLimits()`; slippage cap 500; both bands 2000; pool (3000, 1000); VERSION 2; no pending owner on either contract |
| Code | both contracts' runtime code equals the local build (immutables aside) |
| Old pair | watcher retired, balance 0; vault disabled, no SBB or ETH |
| Deployer | Base 0.007242 ETH, 1,394.66 SBB, 1,395.82 SBA. Lasna **1.714589 lREACT.** Unichain 0.062401 ETH, 995.66 SUB, 995.73 SUA |

- **The initial warning values are to be tuned after the soak.** **Done after the soak: the watcher is now at low 1.0 and critical 0.4 lREACT (last section).** The table above is the state as it was at the end of the redeploy.
- **One `EthLow` event is expected and was emitted at E1:** the warning was set while the vault held nothing. The signal re-arms at the first callback delivery, which sees the funded balance. No `ReserveLow` was emitted.

## Transactions (24, all successful, all from the deployer)

Checked separately from the driver: each hash was fetched from its chain, and **their nonces cover Lasna 18 to 22, Base 123 to 135 and Unichain 65 to 70 with no gap and no extra,** matching each chain's current nonce. Fees: Base 0.000057 ETH, **Lasna 0.225816 lREACT,** Unichain 0.0000016 ETH. Lasna receipts show a gas price of 0, so its fees are gas times 100.000000001 gwei; **start balance + old reserve - new reserve - these fees equals the balance now, to the wei.**

| Step | Chain | Call | Hash | Block | Nonce | Gas | Fee |
|---|---|---|---|---|---|---|---|
| R1 | Lasna | old watcher `retire()` (irreversible) | `0x1d6a1c0e09f696ba3d9339c5250c4944049e2929f585b83d3839eb405f9618fb` | 9687429 | 18 | 90,492 | 0.009049 lREACT |
| R2 | Lasna | old watcher `withdrawReserve` (all 4.559634 lREACT) | `0xfef0028684e1adcc0801531d569f13f9755e4a689b14aa4130f7ca79eb30b141` | 9688061 | 19 | 29,970 | 0.002997 lREACT |
| R3 | Base | old vault `setEnabled(false)` | `0x37217d5ba0a7e22d6895dffed28bf4fdfa260d936e2de17961fd140add7457c4` | 65993743 | 123 | 24,946 | 0.261 µETH |
| R4 | Base | old vault withdraws 9.999810 SBB | `0x08e04e0485467962ebea313343242e8a7a9a28ce3354143b04560248b2536073` | 65993812 | 124 | 48,109 | 0.397 µETH |
| R5 | Base | old vault withdraws 0.002962 ETH | `0xbf9339dc6e3b0727bc61faaa04678b55e2c5a0936bfd8e9767ca1c3f5e959ce8` | 65993890 | 125 | 33,522 | 0.306 µETH |
| U1 | Unichain | SUB `approve(Permit2)` | `0x8c458f4661f605e1f4a5422c3f9b81aa0c976c3708f89ef9234b60de61d9783d` | 69268244 | 65 | 46,115 | 0.175 µETH |
| U2 | Unichain | SUA `approve(Permit2)` | `0x064a9df104aff7004233619fa203318fa41949969b6ae874657e286c74c5f61c` | 69268261 | 66 | 46,115 | 0.182 µETH |
| U3 | Unichain | Permit2 `approve(SUB, PositionManager)` | `0x51cbc2ae2a8113cb2f90c1fe7ba28cadb7e674b17a23dc4822d7e1419d32a7a8` | 69268288 | 67 | 47,638 | 0.189 µETH |
| U4 | Unichain | Permit2 `approve(SUA, PositionManager)` | `0x8b8504ecc7486549983121b1d8fd34592233a23a01795719020fce61cff6c9bc` | 69268307 | 68 | 47,650 | 0.200 µETH |
| U5 | Unichain | mint leader pool position 8134, L = 4e18 | `0x31ffc254d2f8e156ac1d029ad13ce8aacd6c2a93f3cca6fef9116154072839f1` | 69268336 | 69 | 421,645 | 0.623 µETH |
| U6 | Unichain | remove the exposed router position (L = 1e18) | `0x93dd908d0954be6d76422a9e23cd9fc452c9946c0700337a7075ae2376459068` | 69268364 | 70 | 147,628 | 0.281 µETH |
| P1 | Base | SBB `approve(Permit2)` | `0xf7b7644746f214b535b09e4788fe8005df17d904e258db530596ec500eed23bc` | 65994760 | 126 | 46,115 | 0.372 µETH |
| P2 | Base | SBA `approve(Permit2)` | `0x709a5e214e07002126aa0120a0b2cd9e45c18e7c0352a8f7bf34ea8a23d600f9` | 65994826 | 127 | 46,115 | 0.388 µETH |
| P3 | Base | Permit2 `approve(SBB, PositionManager)` | `0x382d52e9593ba97a664daaa597ac3033b2157f0249beab768e8f6df447a1d238` | 65994891 | 128 | 47,650 | 0.418 µETH |
| P4 | Base | Permit2 `approve(SBA, PositionManager)` | `0x9c5731a21eba2d47c399121942edf7b25cf92648515622ee063fbcab61f44861` | 65994952 | 129 | 47,650 | 0.410 µETH |
| P5 | Base | initialize the new pool and mint position 34513, L = 4e18 | `0x7f198586eb0e7e526ae255599f6d55d6984850ddbafe07f30a2a30681d553cf4` | 65995055 | 130 | 434,711 | 2.922 µETH |
| D1 | Lasna | **deploy the new watcher**, with 4 lREACT | `0x201b2c862a877675555b048b2569e487bcfee9bbe3e2100f8efcbab0888474a9` | 9688354 | 20 | 2,041,920 | 0.204192 lREACT |
| D2 | Base | **deploy the new vault** | `0x7e3bd9a284d62cc5fadb9a41b8c0890def264affe08330ce3bbfdb3afd77f50a` | 65995444 | 131 | 5,618,119 | 49.618 µETH |
| D2 | Base | vault `configureToken` | `0x07e0e3eae8d9467d48ae6c7248e6580fc2a5d9b44d301da6416786e73a6229af` | 65995446 | 132 | 113,234 | 0.831 µETH |
| D4 | Lasna | **bind:** `setVault` (irreversible) | `0x38e43c428d3c78dfe9e6e77387efb07d22b3ff2156ae5e341b4f0fbc099b14bd` | 9688449 | 21 | 47,423 | 0.004742 lREACT |
| E1 | Base | vault `setEthLowThreshold(0.0002 ETH)` | `0x5916521799f722b10c65412c59888d2380af44238bcf56f3032cda0ad82e260a` | 65995969 | 133 | 49,128 | 0.400 µETH |
| E2 | Lasna | watcher `setReserveThresholds(0.5, 0.2)` | `0x89cb790c0b93597964c4249cb18f549247321c148496b7f2524303f57deeef48` | 9688498 | 22 | 48,356 | 0.004836 lREACT |
| E3 | Base | 1 SBB to the vault | `0x01fdca5cf44c847e742099fb99b69722624432e6cdefed5f67bf71b53fb77e91` | 65996105 | 134 | 51,477 | 0.418 µETH |
| E4 | Base | 0.003 ETH to the vault | `0xb287da12180db7482a5209ea21b8a0f26b482a581c84cea116a8e6c5c41e483a` | 65996162 | 135 | 21,062 | 0.234 µETH |

## Nonce readings

Each cell: **latest / pending (expected), time UTC, seconds waited.** Expected = the nonce before the redeploy's first transaction on that chain, plus the transactions recorded there; it is never taken from the reading it is compared with. A step starts only when both readings equal it, checks again just before sending, and again after. **All 66 readings, three for each of 22 sending steps, matched on the first try.**

| Step | Chain | Before the step | Just before sending | After sending |
|---|---|---|---|---|
| R2 | Lasna | 19 / 19 (19), 10:23:14, 0.3 s | 19 / 19 (19), 10:23:21, 0.5 s | 20 / 20 (20), 10:23:26, 0.4 s |
| R3 | Base | 123 / 123 (123), 10:23:27, 0.3 s | 123 / 123 (123), 10:23:32, 0.4 s | 124 / 124 (124), 10:23:38, 0.4 s |
| R4 | Base | 124 / 124 (124), 10:23:40, 0.4 s | 124 / 124 (124), 10:23:46, 0.4 s | 125 / 125 (125), 10:23:52, 0.4 s |
| R5 | Base | 125 / 125 (125), 10:23:53, 0.4 s | 125 / 125 (125), 10:24:00, 0.4 s | 126 / 126 (126), 10:24:07, 0.4 s |
| U1 | Unichain | 65 / 65 (65), 10:24:19, 0.7 s | 65 / 65 (65), 10:24:26, 0.7 s | 66 / 66 (66), 10:24:35, 0.7 s |
| U2 | Unichain | 66 / 66 (66), 10:24:37, 0.7 s | 66 / 66 (66), 10:24:44, 0.7 s | 67 / 67 (67), 10:24:52, 0.7 s |
| U3 | Unichain | 67 / 67 (67), 10:24:55, 0.7 s | 67 / 67 (67), 10:25:03, 2.1 s | 68 / 68 (68), 10:25:19, 0.8 s |
| U4 | Unichain | 68 / 68 (68), 10:25:22, 0.8 s | 68 / 68 (68), 10:25:29, 0.9 s | 69 / 69 (69), 10:25:38, 0.8 s |
| U5 | Unichain | 69 / 69 (69), 10:25:43, 0.8 s | 69 / 69 (69), 10:25:54, 0.7 s | 70 / 70 (70), 10:26:08, 1.2 s |
| U6 | Unichain | 70 / 70 (70), 10:26:13, 0.8 s | 70 / 70 (70), 10:26:23, 0.8 s | 71 / 71 (71), 10:26:35, 0.7 s |
| P1 | Base | 126 / 126 (126), 10:26:52, 0.3 s | 126 / 126 (126), 10:26:57, 0.3 s | 127 / 127 (127), 10:27:01, 0.5 s |
| P2 | Base | 127 / 127 (127), 10:27:05, 0.4 s | 127 / 127 (127), 10:27:10, 0.4 s | 128 / 128 (128), 10:27:14, 0.4 s |
| P3 | Base | 128 / 128 (128), 10:27:17, 0.3 s | 128 / 128 (128), 10:27:22, 0.3 s | 129 / 129 (129), 10:27:27, 0.3 s |
| P4 | Base | 129 / 129 (129), 10:27:30, 0.4 s | 129 / 129 (129), 10:27:35, 0.4 s | 130 / 130 (130), 10:27:40, 0.4 s |
| P5 | Base | 130 / 130 (130), 10:27:43, 0.3 s | 130 / 130 (130), 10:27:52, 0.3 s | 131 / 131 (131), 10:28:00, 0.4 s |
| D1 | Lasna | 20 / 20 (20), 10:28:14, 0.4 s | 20 / 20 (20), 10:28:39, 0.4 s | 21 / 21 (21), 10:28:44, 0.3 s |
| D2 | Base | 131 / 131 (131), 10:29:00, 0.4 s | 131 / 131 (131), 10:29:10, 0.3 s | 133 / 133 (133), 10:29:19, 0.4 s |
| D4 | Lasna | 21 / 21 (21), 10:29:46, 0.4 s | 21 / 21 (21), 10:30:04, 0.7 s | 22 / 22 (22), 10:30:26, 0.3 s |
| E1 | Base | 133 / 133 (133), 10:30:52, 0.4 s | 133 / 133 (133), 10:30:57, 0.4 s | 134 / 134 (134), 10:31:04, 0.5 s |
| E2 | Lasna | 22 / 22 (22), 10:31:05, 0.4 s | 22 / 22 (22), 10:31:12, 0.3 s | 23 / 23 (23), 10:31:17, 0.3 s |
| E3 | Base | 134 / 134 (134), 10:31:19, 0.4 s | 134 / 134 (134), 10:31:25, 0.5 s | 135 / 135 (135), 10:31:30, 0.4 s |
| E4 | Base | 135 / 135 (135), 10:31:31, 0.4 s | 135 / 135 (135), 10:31:36, 0.3 s | 136 / 136 (136), 10:31:42, 0.4 s |

- **R1** ran under the earlier check, which did not log readings. What is recorded: it required latest and pending to agree and started from 18; its transaction has nonce 18.
- **The stop before R2** (10:12:01) likewise logged no values. Afterwards five readings showed latest 19, pending 19.

`check()` runs: C1 `GO: ready to bind (watcher not yet bound)` 10:29:37; C2 and C3 `GO: bound and consistent across all three chains` 10:30:41 and 10:31:54. Price gap 0 bps each time. C3 was followed by its read-backs, all confirmed.

## How the run went

1. **Rehearsal 1,** all 27 steps on local forks of the three chains with a throwaway key: passed after one stop at D2 on my own affordability check, which priced gas from the fork's quote (about 170 times the real one). Rerun from the start. Log `script/redeploy/rehearsal-full-2026-12-01.log`.
2. **Live R1,** then **stopped before R2** on `a transaction of the deployer is already pending on lasna`. Nothing was sent by R2. Likely the public node lagging between two readings (inferred).
3. **Stricter nonce check** (approved). Tested read-only: all three real chains settled on the first reading; a deliberately wrong value on Lasna stopped after 60 s with 19 readings; replayed lag settled once both matched; never matching, matching each other but not the expected value, and a nonce moved by someone else all stopped; an unreadable answer was retried. Log `script/redeploy/nonce-check-test-2026-12-01.log`.
4. **Two other small driver changes made with it:** `check()` first waits until each public node has reached the last block sent there, and C3 is recorded as done only after its read-backs pass (before, it was recorded right after `check()`).
5. **Rehearsal 2 with that exact driver,** mirroring the resume (R1 already done): R2 to C3 passed, 80 confirmations, 66 nonce readings, no stop. Log `script/redeploy/rehearsal-resume-2026-12-01.log`.
6. **Live R2 to C3:** no stop. Log `script/redeploy/live-run.log`.

## Keys, `.env` and git

- The driver never reads the key. Forge loaded `.env` itself and the scripts read `PRIVATE_KEY` from it; nothing put it on a command line. All Forge output was masked before being shown or saved (any 32-byte hex value or very long number).
- In both rehearsals and the forced failures, Forge's **unmasked** output never showed the throwaway key. Both throwaway key files are deleted. The real key was not searched for in any file, since that would mean reading it. The 32-byte values in this record are transaction hashes, each fetched from its chain, and the two pool ids.
- `.env`: I read only the named public settings (all as the plan required) and edited only the `WATCHER=` and `VAULT=` lines; each edit changed the file's size by exactly that line and left its mode alone. `UNICHAIN_SEPOLIA_RPC` was not printed (same public host, no path or credentials).
- **Forge runs git by itself** (`git rev-parse`, `git submodule status`). A stand-in `git` that only fails was first on the path for every run and blocked every such call.

## Files

- `script/MoochRedeployOps.s.sol` (new, in the repository): the manual transactions. It has no function to enable the vault. Everything the 534-test run covered is unchanged.
- Forge's broadcast records are under `broadcast/` in the repository. The previous deployment's `*-latest.json` files were overwritten; its timestamped ones remain.
- `script/redeploy/` in the notes: driver, state (`live-state.json`), logs, rehearsal tests.

## Not done

- **The vault is disabled.** Enabling it is `setEnabled(true)` from the owner. While it is disabled, any leader swap would still reach it (the pair is bound), cost the watcher reserve and move the vault's tracked leader position. **Do not trade as the leader before enabling.**
- No live proofs, no soak, no gas probe; `script/soak.py` still needs the updates in PLAN-redeploy.md section 6.
- README and PLAN.md still describe the old deployment. The old contracts' addresses in the README no longer work.
- No independent review of the last fix pass, of the new script or of the driver. Reactive delivery on the new pair is not yet observed.

## Other addresses

| What | Chain | Address |
|---|---|---|
| Deployer | all | `0x4E913316596C819bb4b95F4432739bb63BDCe422` |
| Leader | Unichain | `0x17a8DC98599cE1f18183EE40215BA8927b7218Cb` |
| SUB, SUA | Unichain | `0x7Fa0E1eE620A88dE5b52c7D8c0f1C022D2D5b213`, `0xe5dCdD46D3AbB8e79405eB356e62926fdb6a94B2` |
| SBB, SBA | Base | `0x5E0D986Ea61693b394f16D2344F0d23bA25b697d`, `0x7c0b807dCfA364b26AA9ADa1EAd6F048b2A1da03` |
| PoolManager | Unichain, Base | `0x00B036B58a818B1BC34d502D3fE730Db729e62AC`, `0x05E73354cFDd6745C338b50BcFDfA3Aa6fA03408` |
| PositionManager | Unichain, Base | `0xf969Aee60879C54bAAed9F3eD26147Db216Fd664`, `0x4B2C77d209D3405F41a037Ec6c77F7F5b8e2ca80` |
| Permit2 | Unichain, Base | `0x000000000022D473030F116dDEE9F6B43aC78BA3` |
| Leader router (still the leader's swap router; it no longer holds the pool's liquidity) | Unichain | `0xf587f73dd937EA4C0f1A1baB7Cc804dA52464c7A` |
| Callback proxy | Base | `0x476F44b11F5C942c58f4c8E3d0300E5710743585` |
| System contract | Lasna | `0x8888888888888888888888888888888888888888` |
| Old watcher (retired) | Lasna | `0x223ab1deF23D14f4AF30A56D5fD808d069A38c03` |
| Old vault (emptied) | Base | `0xF46Ff6F5C74F37aE7FD10f2E739F9d4dD61395eD` |

## Change after the soak: watcher reserve warnings (2026-12-01, 13:33 UTC)

| Setting | Before | After |
|---|---|---|
| Watcher low warning | 0.5 lREACT | **1.0 lREACT** |
| Watcher critical warning | 0.2 lREACT | **0.4 lREACT** |
| Vault ETH warning | 0.0002 ETH | 0.0002 ETH (not touched) |

- **One transaction,** `setReserveThresholds(1e18, 4e17)` from the deployer on Lasna, block 9698553, gas 31,256: `0x0ec508d5ad314db87a203abf966c0086a453f0c61bfa2f145a5739f5948b2e75`.
- **Sent after the soak had finished** (report: COMPLETE, process gone).
- **Strict nonce check,** expected 31 from the records (soak plan 29 plus its two Lasna transactions). Before the step, the first reading was latest 31, pending 0 (the known public-node glitch); 3.7 s later both read 31. Just before sending: 31 and 31. After: 32 and 32.
- **Before sending** (made with `cast`, no Forge dry run): thresholds 0.5 and 0.2; owner, binding, no pending owner, no debt, no warning raised; the call simulated from the deployer; gas and balance checked.
- **Confirmed on-chain,** at that block and at latest: low 1.0, critical 0.4. The transaction had exactly the expected calldata and no value; its only watcher event was `ReserveThresholdsSet(1.0, 0.4)`, with no `ReserveLow`. Reserve unchanged to the wei at 3.027660 lREACT; no debt. Vault ETH warning still 0.0002.
- **`check()`: GO: bound and consistent across all three chains,** price gap 0 bps.
- **How `check()` was run:** from a scratch copy with no `.env`, with the public settings passed in the environment. `check()` takes the deployer's address from `PRIVATE_KEY`, so in that copy only, that one line was replaced by the deployer's public address. No key was read or passed. The repository was not edited for this.
- **Forge ran in the repository once,** for the send (it loads `.env` itself). Its output was masked, and its own `git` calls were blocked.
- Files: `script/thresholds/` (script, state, log, `check.log`).
