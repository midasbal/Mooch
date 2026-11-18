# Mooch

Fully on-chain, non-custodial copy trading across chains: a leader trades on Unichain, your Base vault copies it about two seconds later, with no bot, server or operator that you or we run. You are still a freeloader, now a trustless one.

## How it works

1. **You fund your own vault on Base** (`MoochVault`) and name one leader wallet on Unichain. You set the hard limits: which base assets and tokens may be mirrored, a per-trade cap, a slippage tolerance, and an on/off switch. Only you can withdraw, and withdrawals always go to you.
2. **A reactive contract on Lasna** (`MoochWatcher`) subscribes to the leader's ERC20 `Transfer` logs on Unichain. A swap is a transfer out of one token and a transfer in of a different token in the same transaction. Each swap is then checked against the Uniswap v4 PoolManager's own `Swap` log in that transaction (same pair, same direction, exact amounts), which rejects coincidences such as a sale paired with an unrelated receive.
3. **A callback mirrors the trade.** The watcher asks the vault to mirror the swap, and the callback records how the swap was detected (a small versioned provenance value). The vault spends the leader's notional in the base asset, never more than your cap and never more than it holds, and it must receive at least the leader's fill price minus your slippage tolerance, otherwise it skips the trade. A leader sell is proportional: the vault tracks what the leader holds of each token and sells the same fraction of its own inventory that the leader sold of that position, only out of inventory it acquired by mirroring. Sells are not capped, so a leader's full exit unwinds the mirrored position. Each leader transaction is handled at most once.
4. **Nothing is silent.** Every outcome that is not a trade (unsupported token, native-ETH swap, guard tripped, no inventory, duplicate, disabled) is an event.

What remains to trust is the Reactive network that delivers the callback (if it is down, mirroring stops and you can still withdraw) and the vault's code. There is no signer, relayer or server operated by the user or by us.

### v1 scope

A configured set of base assets (WETH is the only one populated today), ERC20 to ERC20 only (native ETH legs are invisible to `Transfer` logs), hookless v4 pools, one curated leader per vault and watcher, an owner allowlist of mirrorable tokens, capped buys and proportional, uncapped exits. Multi-hop leader swaps are not mirrored.

The vault stores a full set of limits per base asset (per-trade cap, slippage, per-token caps, open exposure, a rolling-window buy cap). The per-trade cap and slippage are enforced; the rest are stored for later enforcement. The watcher can be paused, reconfigured and retired by its owner, which also returns its reserve.

## Layout

```
src/MoochVault.sol            follower's vault (Base), a Reactive callback target
src/MoochWatcher.sol          reactive contract (Lasna): detection, corroboration, callback request, owner lifecycle
src/interfaces/               IMoochVault (shared callback ABI), IERC20Min
src/libs/V4Swapper.sol        exact-input swap through the v4 PoolManager (unlock, settle, take)
src/libs/SafeTransfer.sol     ERC20 transfer tolerant of tokens that return nothing
test/                         unit and integration tests against a real v4 PoolManager
test/utils/                   mock tokens, mock Reactive system contract, test router, fixtures
script/                       product deployment scripts (to come)
lib/                          vendored dependencies, see below
```

## Build and test

```
forge build
forge test        # add -vv to see the action tables and gas figures
```

Foundry 1.9.0. Solc is chosen per file (`auto_detect_solc`): the project compiles with 0.8.30, and v4-core's `PoolManager` pins 0.8.26, so tests deploy it from its compiled artifact (`test/utils/PoolManagerImport.sol`).

## Dependencies

Vendored under `lib/` so the project compiles and tests as is. No git commands were used to fetch them. Convert them to git submodules at these exact versions:

| Library | Repository | Version | Vendored |
|---|---|---|---|
| reactive-lib-omni | https://github.com/Reactive-Network/reactive-lib-omni | commit `3ade0dcf1d27e67e5783ef807e73a1b9e0c0cce8` | `src/` |
| v4-core | https://github.com/Uniswap/v4-core | commit `bea7f6d1c11cd5dc4f0d5151ffa37a1c239feee6` | `src/`, `licenses/` |
| forge-std | https://github.com/foundry-rs/forge-std | tag `v1.17.0` | `src/` |
| solmate | https://github.com/transmissions11/solmate | commit `89365b880c4f3c786bdd453d4b8e8fe410344a69` | `src/auth/Owned.sol` only |

Notes for the conversion:

- Remappings (already in `foundry.toml`): `reactive-lib-omni/=lib/reactive-lib-omni/src/`, `v4-core/=lib/v4-core/src/`, `forge-std/=lib/forge-std/src/`, `solmate/=lib/solmate/`.
- solmate is needed only because v4-core's `PoolManager` inherits `Owned`; it is used by tests, not by `src/`.
- v4-core carries mixed licenses (BUSL-1.1 for core contracts, MIT for most interfaces and libraries); see `lib/v4-core/licenses/`. This project imports only interfaces and libraries from v4-core in `src/`.
- The project's own files carry `SPDX-License-Identifier: UNLICENSED` as a placeholder; choose a license before publishing.

## Network addresses

Taken from Reactive's and Uniswap's official docs (re-verify before use): Lasna system contract `0x8888888888888888888888888888888888888888`; callback proxy on Base Sepolia `0x476F44b11F5C942c58f4c8E3d0300E5710743585`; Uniswap v4 PoolManager on Unichain Sepolia `0x00b036b58a818b1bc34d502d3fe730db729e62ac` and on Base Sepolia `0x05E73354cFDd6745C338b50BcFDfA3Aa6fA03408`. Deployment configuration lives in the scripts, which come in a later step.
