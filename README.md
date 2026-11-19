# Mooch

Fully on-chain, non-custodial copy trading across chains: a leader trades on Unichain, your Base vault copies it about two seconds later, with no bot, server or operator that you or we run. You are still a freeloader, now a trustless one.

## What you get

The vault mirrors the leader's positions on your chain at your chain's prices, with standard execution protection. It does not copy the leader's exact fills: the leader trades on another chain and another market, so your entry and exit prices will differ from theirs. Buys and exits are priced differently on purpose. A buy must return at least the leader's own fill ratio minus a tolerance that absorbs cross-chain price differences, so the vault does not chase a price far worse than the leader's. Because that reference lives on another chain, an attacker on your chain cannot move it: a sandwich of the callback makes the buy miss its floor and the buy is skipped, which costs nothing and makes the attack unprofitable. An exit is priced against your own pool's price just before the swap, with a wider tolerance, so it always completes and a price gap can never trap you in a position. That means exits accept local execution and are not protected against a sandwich; the per-trade cap and the exposure ceiling bound what a bad execution can cost on both sides.

## How it works

1. **You fund your own vault on Base** (`MoochVault`) and name one leader wallet on Unichain. You set the hard limits: which base assets and tokens may be mirrored, a per-trade cap, a slippage tolerance, and an on/off switch. Only you can withdraw, and withdrawals always go to you.
2. **A reactive contract on Lasna** (`MoochWatcher`) subscribes to the leader's ERC20 `Transfer` logs on Unichain. A swap is a transfer out of one token and a transfer in of a different token in the same transaction. Each swap is then checked against the Uniswap v4 PoolManager's own `Swap` log in that transaction (same pair, same direction, exact amounts), which rejects coincidences such as a sale paired with an unrelated receive.
3. **A callback mirrors the trade.** The watcher asks the vault to mirror the swap, and the callback records how the swap was detected (a small versioned provenance value). The vault spends the leader's notional in the base asset, never more than your cap and never more than it holds. A buy must return at least the leader's fill price minus your buy tolerance, otherwise the vault skips it. An exit reads your own pool's current price just before the swap and requires at least that price's output minus your wider exit tolerance, with no reference to the leader's price. A leader sell is proportional: the vault tracks what the leader holds of each token and sells the same fraction of its own inventory that the leader sold of that position, only out of inventory it acquired by mirroring. Sells are not capped, so a leader's full exit unwinds the mirrored position. Each leader transaction is handled at most once.
4. **Nothing is silent.** Every outcome that is not a trade (unsupported token, native-ETH swap, guard tripped, no inventory, duplicate, disabled) is an event.

What remains to trust is the Reactive network that delivers the callback (if it is down, mirroring stops and you can still withdraw) and the vault's code. There is no signer, relayer or server operated by the user or by us.

### Origin finality, a pending question

The vault assumes the origin logs Reactive delivers will not be reorganized. Reactive documents no finality or confirmation rule for origin chains (it documents instant finality only for its own chain), and our measurements show it reacting about a second after the origin block, which points to reacting near the origin head. If a leader swap is reorganized away after the vault has mirrored it, the vault can be left holding a phantom position on your chain for a trade that did not happen. The per-trade cap and the exposure ceiling bound how large that position can be; they do not remove it. Confirming Reactive's actual finality behavior is pending, and until it is confirmed this is an open risk, not a solved one.

### v1 scope

A configured set of base assets (the live deployment populates one mock base, SUB on Unichain mirrored as SBB on Base; the set is extensible, and WETH or another base can be added per vault by the owner), ERC20 to ERC20 only (native ETH legs are invisible to `Transfer` logs), hookless v4 pools, one curated leader per vault and watcher, an owner allowlist of mirrorable tokens, capped buys and proportional, uncapped exits. Multi-hop leader swaps are not mirrored.

Every token must be gas-probed before it is allowlisted. A mirrored swap runs inside a callback whose gas is fixed by the watcher's request, and the callback proxy withholds part of it before the vault runs (130,000 gas on Base Sepolia at the time of writing, read from the proxy), so a 650,000 request delivers about 520,000. The vault keeps 200,000 of that for its own bookkeeping, which leaves roughly 300,000 for the swap itself. Allowlist a token only if its worst-case buy and exit, measured against the real pool on a fork or the real chain, fit well inside that. Measured on Base Sepolia, ordinary ERC20 tokens need about 140,000 to 265,000 gas for a whole first buy; tokens with transfer hooks, compliance checks or vote checkpoints can need far more (one real testnet token needs about 880,000 for a single buy), and a token whose transfer alone approaches the callback ceiling is unsupported in v1. If a token slips through, or its gas drifts upward later, the on-chain backstop is the capacity skip: a swap that uses up its gas allowance is reported as `CapacityExceeded`, nothing is bought, and it does not count toward the failure-streak breaker, so one heavy token cannot halt buys of the others. It is a report, not a fix: that token simply stops being mirrored until it is removed or the callback gas budget is raised.

Two scope limits follow from how detection works. First, the vault mirrors only Uniswap v4 swaps: detection is corroborated against the v4 PoolManager's own Swap log, so a leader's swaps on Uniswap v2 or v3, or routed through an aggregator, are not seen, and a leader who trades mostly there will be followed very little. Second, the leader's swap legs must transfer directly to and from the PoolManager. The common path, the Universal Router with Permit2 into a v4 pool, does exactly that (the leader's tokens go straight to the PoolManager and the output comes straight back), and subscribing to just those transfers also stops anyone from running up the watcher's costs by sending the leader dust. Swaps that route the leader's tokens through a custody contract or a permissioned-token adapter first are not seen. On a sample of real Unichain transactions about 99% of Universal Router swaps had the direct shape; check a prospective leader's own history before relying on it.

Token pairs are supported only when the token has the same decimals on the two chains (for example 18 on Unichain and 18 on Base). The vault checks this when you configure a token and refuses a mismatch, because the buy floor applies the leader's raw fill ratio to your local amounts. The base assets are assumed to match across chains too, and the same check runs when a base is configured. Handling differing decimals through a stored scale factor is a deferred enhancement.

The vault stores a full set of limits per base asset (per-trade cap, buy and exit slippage, open exposure, a rolling-window buy cap, a minimum buy, a failure-streak breaker and a drawdown stop). All are enforced on buys only except the exit slippage (and the optional exit leader-ratio floor, off by default), which govern exits. The per-token cap and the per-token buy tolerance apply as defaults to every token of the base and compose with the per-base limits, the tighter of the two binding. The watcher can be paused, reconfigured and retired by its owner, which also returns its reserve.

### Operating caveats

These are known, bounded limits that are documented rather than removed in code. Each is recoverable: the owner can always `withdraw`.

- **Keep `maxDrawdown` non-zero.** A leader that also provides liquidity to the local pool can cycle the vault through buys and sells and collect the vault's pool fees. The drawdown stop, which counts realized loss since the last resume, is the only bound on that loss; setting it to 0 disables the bound.
- **Disabling the vault, or removing a token, pool or base, also stops exits of that position.** Those switches stop mirroring in both directions. A position held when one is used is not sold by the vault; recover it with `withdraw`. While the vault is disabled the tracked leader position keeps advancing, so the first sale after re-enabling can be sized larger than the vault's inventory justifies.
- **A dust sale can force a full exit once the tracked position is zero.** With no tracked position there is no fraction to compute, so the vault sells its whole remaining inventory of that token. The same happens when the leader holds more than the vault has been told about. The exit is at the market price, within the exit tolerance, and bounded by the vault's own inventory.
- **Do not allowlist fee-on-transfer or rebasing tokens.** The vault assumes standard ERC20 behavior. A fee-on-transfer token can be bought but cannot be sold, and a token that rebases down leaves the vault's ledger above its balance; either position gets stuck and can only be recovered with `withdraw`.
- **The buy local-spot floor does not defend against a pool pumped before the callback.** Every buy must clear both the leader-ratio floor and a wide floor taken from the pool's own pre-trade price. The second one bounds how far a swap executes from the price it saw, but when the pool was moved before the callback the reference moves with it. A leader who reports an absurd fill ratio into a pre-pumped pool can therefore still get a bad buy. This needs a malicious leader and is bounded by the per-trade cap, the exposure ceiling and the drawdown stop.

## Layout

```
src/MoochVault.sol            follower's vault (Base), a Reactive callback target
src/MoochWatcher.sol          reactive contract (Lasna): detection, corroboration, callback request, owner lifecycle
src/interfaces/               IMoochVault (shared callback ABI), IERC20Min
src/libs/V4Swapper.sol        exact-input swap through the v4 PoolManager (unlock, settle, take)
src/libs/SafeTransfer.sol     ERC20 transfer tolerant of tokens that return nothing
test/                         unit and integration tests against a real v4 PoolManager
test/utils/                   mock tokens, mock Reactive system contract, test router, fixtures
script/                       MoochDeploy.s.sol: deploy, bind, align and readiness check (`Live` entry points)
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

Taken from Reactive's and Uniswap's official docs (re-verify before use): Lasna system contract `0x8888888888888888888888888888888888888888`; callback proxy on Base Sepolia `0x476F44b11F5C942c58f4c8E3d0300E5710743585`; Uniswap v4 PoolManager on Unichain Sepolia `0x00b036b58a818b1bc34d502d3fe730db729e62ac` and on Base Sepolia `0x05E73354cFDd6745C338b50BcFDfA3Aa6fA03408`. Deployment configuration is read from the environment by `script/MoochDeploy.s.sol` (see `.env.example`).

## Live testnet evidence

A real leader swap on Unichain Sepolia was mirrored on Base Sepolia through the Reactive network, with no mock in the path. Limits, stated once: testnet; mock ERC20 tokens in private pools; one leader; three events, not a soak.

### Deployment

| What | Chain | Address |
|---|---|---|
| MoochWatcher | Reactive Lasna (5318007) | `0xCa8567C69db480b00Bc5D805acD03770F0cD0162` |
| MoochVault | Base Sepolia (84532) | `0x49633c99C58952637fB551EF301ADC3E399b8a8C` |
| Leader | Unichain Sepolia (1301) | `0x17a8DC98599cE1f18183EE40215BA8927b7218Cb` |
| Base token SUB / traded token SUA | Unichain Sepolia | `0x7Fa0E1eE620A88dE5b52c7D8c0f1C022D2D5b213` / `0xe5dCdD46D3AbB8e79405eB356e62926fdb6a94B2` |
| Base token SBB / traded token SBA | Base Sepolia | `0x5E0D986Ea61693b394f16D2344F0d23bA25b697d` / `0x7c0b807dCfA364b26AA9ADa1EAd6F048b2A1da03` |
| Leader router | Unichain Sepolia | `0xf587f73dd937EA4C0f1A1baB7Cc804dA52464c7A` |

Both pools are hookless v4 pools at fee 3000 and tick spacing 60 on the PoolManagers listed above, price-aligned before binding. Watcher deploy tx `0xaf741b9b34c7e786dde4066dd6b27fd50d027f0f80d6bee729036418885fa4b8` (Lasna); bind tx `0x341662dcd202dc2409bb3c01685c5c7cce0dd4c0f0656d0402e03c04eb4822e7`.

### Proof of life

| Event | Unichain Sepolia | Reactive Lasna | Base Sepolia |
|---|---|---|---|
| Mirrored buy | leader swap `0x367c96a9d8e34d09f94972357f3d7896d9f34bfd339f1a68058b014261e331a5` (block 68181155) | watcher reaction `0x87b8121f3538b65585431be0c0d8c3b870811687fbef2dc432aa10910b5d8755` (block 8678908) | vault mirror `0x5a35b4cffa440f4094eef35a4ae9719781ff6707d5ea04c3eef193540724ec06` (block 60558580) |
| Proportional exit | leader sell `0xd7af627eea361c87e458f154362eb827dd44f19c0fb06eeac25ff08d53901b5d` (block 68181372) | watcher reaction `0x9c792cdf22d470515dd093e851e5b8553d189247471682936325af1af3948398` (block 8679113) | vault mirror `0x255d7e194b0f0471e84867853555f5ef6ade21b8f7ca2ab951aec5167351fd8f` (block 60559664) |
| Dust, no reaction | transfer of 1,000 wei SUA to the leader from a non-PoolManager sender `0x531205b92e36e771dc77d375852e47ce2f3578a5858f844f49ec6411107f77f5` (block 68181552) | none; watcher reserve unchanged | none; no vault event, balances unchanged |

- **Buy:** the leader put in 0.005 SUB and received 4,670,330,586,767,229 SUA. The vault spent 0.005 SBB and received the same SBA amount.
- **Exit:** the leader sold 2,335,165,293,383,614 SUA, half of its tracked position. The vault sold 2,335,165,293,383,613 SBA, the same fraction (0.4999999999999997) of its own inventory, released 2,499,999,999,999,998 of 5e15 cost basis and struck a realized PnL of -8,964,246,193,825 wei.
- **Dust:** over about 100 seconds the watcher reserve stayed at exactly 886,081,800,000,000,000 wei, with no `SwapDetected` and no vault event. The Reactive network never delivered the transfer, because it matches no pinned subscription.

### Headline metrics

- End-to-end latency from leader swap to vault mirror: 1 to 2 seconds (block timestamps, one-second resolution).
- Minimum-output margin: the buy cleared its floor (the leader's fill ratio less 3%) by 3.1%; the exit cleared its floor (95% of the local pre-trade mid) by 4.7%.
- Reactive cost: about 0.057 lREACT per leader swap (watcher reserve 1.000 to 0.943 for the buy, 0.943 to 0.886 for the exit).
- Callback cost: about 2.5e-6 ETH for the buy and 1.7e-6 ETH for the exit, paid from the vault's balance; proxy debt stayed 0. Delivery used 367,942 gas of a 650,000 limit.

### Verify it yourself

Read-only commands, public RPCs only (Base Sepolia `https://sepolia.base.org`; use the Lasna and Unichain Sepolia RPCs from their official docs):

```
cast call 0xCa8567C69db480b00Bc5D805acD03770F0cD0162 "vault()(address)" --rpc-url $LASNA_RPC
cast call 0x49633c99C58952637fB551EF301ADC3E399b8a8C "leaderPosition(address)(uint256)" 0xe5dCdD46D3AbB8e79405eB356e62926fdb6a94B2 --rpc-url https://sepolia.base.org
cast receipt 0x5a35b4cffa440f4094eef35a4ae9719781ff6707d5ea04c3eef193540724ec06 --rpc-url https://sepolia.base.org
cast receipt 0x255d7e194b0f0471e84867853555f5ef6ade21b8f7ca2ab951aec5167351fd8f --rpc-url https://sepolia.base.org
```

The `Mirrored` event in each Base receipt carries the leader's Unichain transaction hash, which links the mirror back to the swap above. The Base RPC limits `eth_getLogs` to 200 blocks per query.
