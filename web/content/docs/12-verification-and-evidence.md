---
title: Verification and evidence
summary: How to check that the code on chain is the code in the repository, and how to follow one trade across three chains with nothing but read-only commands.
group: dev
order: 12
mark: evidence
github: docs/evidence/README.md
related: measured-figures,testing,deploy-your-own
---

The proofs and the soak ran on 2026-12-01 against the deployment below. The records are in [docs/evidence/](https://github.com/midasbal/Mooch/tree/main/docs/evidence), and every transaction hash can be checked on chain. None of this is an audit.

## The source matches the deployed bytecode

A clean build of `src/` reproduces both deployed contracts: each deployment transaction's input is byte for byte the local creation bytecode followed by the constructor arguments, and the code on chain equals the local runtime code with the immutable values filled in (checked on 2026-12-01). Build settings: solc 0.8.30, optimizer with 200 runs, via IR, EVM version cancun, `bytecode_hash = "none"`.

Both contracts are verified on block explorers. MoochVault: [Sourcify](https://sourcify.dev/#/lookup/0xABa540C39e2F78eA4CA2c7dBa5A475099FDb4dc8) and [Blockscout on Base Sepolia](https://base-sepolia.blockscout.com/address/0xABa540C39e2F78eA4CA2c7dBa5A475099FDb4dc8?tab=contract). MoochWatcher: [Sourcify](https://sourcify.dev/#/lookup/0x688565A4B5ED88b1999305Bdd3B47a290767575c) and [Reactscan](https://lasna.reactscan.net/address/0x688565A4B5ED88b1999305Bdd3B47a290767575c). The Sourcify results are a partial match, not an exact one, because `bytecode_hash` is "none".

To check the creation bytecode yourself (needs `jq`):

```bash
forge build
LOCAL=$(jq -r .bytecode.object out/MoochVault.sol/MoochVault.json)
SENT=$(cast tx 0x7e3bd9a284d62cc5fadb9a41b8c0890def264affe08330ce3bbfdb3afd77f50a input --rpc-url https://sepolia.base.org)
[[ "$SENT" == "$LOCAL"* ]] && echo "vault: match"

LOCAL=$(jq -r .bytecode.object out/MoochWatcher.sol/MoochWatcher.json)
SENT=$(cast tx 0x201b2c862a877675555b048b2569e487bcfee9bbe3e2100f8efcbab0888474a9 input --rpc-url https://lasna-rpc.rnk.dev/)
[[ "$SENT" == "$LOCAL"* ]] && echo "watcher: match"
```

The browser setup wizard does the same comparison before it enables a deploy button: it reads those two transactions and checks that their inputs start with the creation bytecode it carries.

:::note
**Stale gas comments in `src/` are left on purpose.** Comments in the two contracts still give old callback-gas figures. They are deliberately not edited: apart from line 1 of each file, `src/` stays byte-identical to the source of the deployed contracts. NatSpec is part of the compiler's metadata, and the chain cannot show that the comments are unchanged, so only leaving the files alone keeps them so. The figures in the README are the correct ones.
:::

## The deployment

| What | Chain | Address |
|---|---|---|
| MoochWatcher | Reactive Lasna (5318007) | `0x688565A4B5ED88b1999305Bdd3B47a290767575c` |
| MoochVault | Base Sepolia (84532) | `0xABa540C39e2F78eA4CA2c7dBa5A475099FDb4dc8` |
| Leader wallet | Unichain Sepolia (1301) | `0x17a8DC98599cE1f18183EE40215BA8927b7218Cb` |
| Callback proxy | Base Sepolia | `0x476F44b11F5C942c58f4c8E3d0300E5710743585` |
| System contract | Reactive Lasna | `0x8888888888888888888888888888888888888888` |

## One buy, followed across three chains

The full trace is in [[full-loop.md|docs/evidence/full-loop.md]]. The short version, for the buy of proof 2:

1. **The leader's swap,** Unichain Sepolia, block 69269641. The leader pays 0.004 SUB to the PoolManager and receives 0.003909289343933394 SUA from it. `0x598b58191b66fd57cd2050994708e764127c708f43da32c4b08e75a3d4dd0c7c`
2. **The watcher's reaction that detects the swap,** Reactive Lasna, block 9689415. It has both transfers, emits `SwapDetected` and requests the callback. `0x19701674884f5e09ff68bf7b789b778202417aa3498a9a01753073c6b247b7b7`
3. **The callback delivery,** Base Sepolia, block 66001007. The vault spends 0.004 SBB and receives 0.003909289343933394 SBA, the same amounts as the leader, because the two pools were at the same price. `0x3a95d1451a6e60924bf14854e647a8d25fbfe2bb49519e471bf2de7a5e49783b`

What links the three is the Unichain transaction hash: each reaction's input carries it, `SwapDetected` and the vault's `Mirrored` event both index it, and the delivery's payload contains it.

```bash
cast receipt 0x598b58191b66fd57cd2050994708e764127c708f43da32c4b08e75a3d4dd0c7c --rpc-url https://sepolia.unichain.org
cast receipt 0x3a95d1451a6e60924bf14854e647a8d25fbfe2bb49519e471bf2de7a5e49783b --rpc-url https://sepolia.base.org
```

In the Base receipt, the second topic of the vault's `Mirrored` log is the Unichain hash. The public Base RPC limits `eth_getLogs` to 200 blocks per query.

:::warning
**About the times.** They are block timestamps from three different chains, in whole seconds, and the clocks are not one clock. In both traced examples the Lasna reactions are stamped earlier than the leader's swap that caused them. The hashes show what caused what, not the timestamps.
:::

## The ten live proofs

Each proof's expected result was written down before its first transaction. All ten passed. A separate read-only checking program then rebuilt the results from the chains: 50 checks, none failed. It is the project's own check of its own run, not an audit.

| # | Proof | Observed |
|---|---|---|
| 1 | Enable the vault | Enabled; nothing else changed |
| 2 | Buy is mirrored | Spent 0.004 SBB and received exactly the leader's amount |
| 3 | Partial exit | Leader sold 40 percent; the vault sold the same fraction of its holding |
| 4 | Full exit | Vault flat, to the wei |
| 5 | Someone else trades the leader's pool | Reserve unchanged to the wei; no reaction, no event |
| 6 | Classify first | With the vault's pool pushed 35 percent away: `Skipped(RatioOutOfBand)`, tracked position unchanged |
| 7 | Exit-only | The buy was skipped but tracked; the sale still exited in proportion |
| 8 | Reserve warning | `ReserveLow` fired once and re-armed |
| 9 | Watcher debt and `coverDebt` | Two swaps were never delivered; after `coverDebt` and a top-up, the next swap was mirrored |
| 10 | Vault debt and `coverDebt` | The next swap was never delivered, though the watcher paid for it; `coverDebt` and funding restored service |

**Two pass rules were changed during the run,** after proof 6 and before proof 7, without stopping to ask first. No check had failed. The rule for what a mirrored buy must receive was corrected to allow for a price gap between the two pools. The rule for judging that reactions stop during debt was made looser, which in hindsight was not needed. [[The proofs|docs/evidence/PROOFS-live.md]]

## What the evidence does not show

- Not exercised live: partial fills and the carried amount, `ExitResidual`, the price-guard and capacity skips, the exit band, a crafted fake swap, a second base, an ownership transfer, simultaneous bursts, and long unattended running.
- The three swaps missed during debt were all buys. A missed sale was not tested live.
- All of it is on testnet, with our pools, at light load.
