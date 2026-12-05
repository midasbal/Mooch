# Test pair record (2026-12-05)

A separate test pair for rehearsing the app's owner actions. **The demo pair was not touched.** Built with `script/testpair/testpair.py`, which reuses the redeploy driver's checks:
a dry run before every send, the deployer's latest and pending nonces both equal to the expected value before and after each step (started at Base 153, Lasna 33), and every result read back
on-chain at the block it landed in. No step stopped on a wrong value. One send attempt (D2) failed before broadcasting (connection reset to the Base RPC, no hash, nonce 154 unchanged) and
was retried after checking the nonce. The new contracts were deployed from the deployer with the existing `MoochDeploy.s.sol`; the pair's addresses were passed to Forge through the process environment, so the demo pair's lines in `.env` were never edited.

## Addresses

| What | Chain | Address |
|---|---|---|
| **Test vault** (MoochVault) | Base Sepolia (84532) | `0xd6f14515d5c541B1fedC43bd5D3d8C50a3Ece776` |
| **Test watcher** (MoochWatcher) | Reactive Lasna (5318007) | `0x58F49448A24376874CaBEE18Aa76e99b91a6881d` |
| Leader (same as the demo pair) | Unichain Sepolia | `0x17a8DC98599cE1f18183EE40215BA8927b7218Cb` |
| Test wallet (the future owner) | all | `0x19064dfBC8f0290fe57a8617BE1c6473f1eab1AC` |
| Deployer (current owner of both, until the transfers are accepted) | all | `0x4E913316596C819bb4b95F4432739bb63BDCe422` |

Same base (SUB to SBB), same token (SUA to SBA), same pools (Base pool fee 3000 spacing 1000, leader pool fee 3000 spacing 60) and the deploy-default limits as the demo pair.
Bound both ways. `check()` printed `GO: bound and consistent across all three chains` four times (price gap 0 bps). The vault is **disabled** (as deployed): the test wallet can enable it from the app.

## Transactions

| Step | Chain | What | Hash | Block | Deployer nonce | Gas |
|---|---|---|---|---|---|---|
| T1 | Base | fund the test wallet with 0.01 ETH | `0x236fd1c71d71feaf6783baeb6993b6f3c13031a4f12bbb62662fd2dac245d73e` | 67780563 | 153 | 21,000 |
| T2 | Lasna | fund the test wallet with 1 lREACT | `0xc0d7e6c1efd7d4d24e95f324a54ca0ef593ea7216c68b623326f295b25c51bdb` | 10016796 | 33 | 21,000 |
| D1 | Lasna | deploy the test watcher, with a 1 lREACT reserve | `0x7b5d48e1d9c55b09cf521b97021045cd7c8e121f0462e88eab9fb68a51a255a8` | 10016841 | 34 | 2,041,920 |
| D2.1 | Base | deploy the test vault | `0x35e973340f565a1c73dd7fe56d74fd8b5e94da9013e5e62787b985886140e747` | 67781167 | 154 | 5,618,119 |
| D2.2 | Base | configureToken (SUA to SBA against SUB, fee 3000, spacing 1000) | `0x29f5ca835c943ebfcf6820777965a4944a1773ac57d8d6a9dcc20b526950e9e2` | 67781170 | 155 | 113,234 |
| D4 | Lasna | bind: watcher.setVault(vault) (irreversible) | `0x5abefcb023b36eb0322b3ab8c521c7b0748aeef71849a4222c3db73c2db7f130` | 10016936 | 35 | 47,423 |
| E1 | Base | vault setEthLowThreshold(0.0002 ETH) | `0x6987319374d99ae9b2d1359ca9f2dac755cd5fd4e3fd50b1f288b7f81ff90a55` | 67781576 | 156 | 49,128 |
| E2 | Lasna | watcher setReserveThresholds(0.5, 0.2 lREACT) | `0x9ec80a510d27a0eed6bb4e9e04070caf5577c15b126d625d0f548a9555ce8161` | 10016973 | 36 | 48,356 |
| E3 | Base | 1 SBB to the vault | `0xd4278ee92f060a9a5ba0d33814fd4522a8a5893b1c73b2ba33c493ab17a426aa` | 67781682 | 157 | 51,477 |
| E4 | Base | 0.003 ETH to the vault | `0xfde2670389e8cceb48f65813e83fb3d55d6393d08f4e641578a62f5c77d1917b` | 67781735 | 158 | 21,062 |
| O1 | Base | vault transferOwnership(test wallet): offered, NOT accepted | `0x1507349c90fd14db310ac19101d45ca150b646ba6787fbb2110ca9923f4d1b94` | 67782005 | 159 | 48,567 |
| O2 | Lasna | watcher transferOwnership(test wallet): offered, NOT accepted | `0x9a1fe9b69eb32cf74dc1344181f30ec1491144540902f8b571898958438c0f2a` | 10017051 | 37 | 48,181 |

## State after the last step (read from the chains)

- Test wallet: **0.010000000000000000 ETH** on Base Sepolia, **1.000000000000000000 lREACT** on Lasna. It has sent nothing (nonce 0 on both).
- Test watcher: reserve **1.000000000000000000 lREACT**, thresholds low 0.5 and critical 0.2, no debt, running (not paused, not retired).
- Test vault: **0.003000000000000000 ETH**, 1 SBB, ETH warning 0.0002, no callback debt.
- Ownership: both contracts still have the deployer as owner and the **test wallet as pending owner**. Midas accepts both from the app (`acceptOwnership` on the vault on Base Sepolia, on the watcher on Reactive Lasna).
- Deployer after the run: 0.094170432203558585 ETH (Base), 27.401277299984676934 lREACT (Lasna).
- The demo vault's owner is still the deployer; its state was only read.

## Where

`script/testpair/` in the notes: `testpair.py` (driver), `state.json` (hashes and readings), `run.log` (the masked log). The new Forge script is `script/MoochTestPairOps.s.sol` in the repository.
