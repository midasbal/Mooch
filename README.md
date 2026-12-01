# Mooch

Fully on-chain, non-custodial copy trading across chains: a leader trades on Unichain, your Base vault copies it about two seconds later, with no bot, server or operator that you or we run. You are still a freeloader, now a trustless one.

## What you get

The vault mirrors the leader's positions on your chain at your chain's prices, with standard execution protection. It does not copy the leader's exact fills: the leader trades on another chain and another market, so your entry and exit prices will differ from theirs. Buys and exits are priced differently on purpose. A buy must return at least the leader's own fill ratio minus a tolerance that absorbs cross-chain price differences, so the vault does not chase a price far worse than the leader's. Because that reference lives on another chain, an attacker on your chain cannot move it: a sandwich of the callback makes the buy miss its floor and the buy is skipped, which costs nothing and makes the attack unprofitable. An exit is priced against your own pool's price just before the swap, with a wider tolerance, so a price gap between the chains does not by itself block it. **An exit is not guaranteed to complete** (see Operating caveats). Exits accept local execution and are not protected against a sandwich; the per-trade cap and the exposure ceiling bound what a bad execution can cost on both sides.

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

**v1 trades only pools with a tick spacing of at least 1,000 and a fee of at least 0.119 percent, with exit and buy slippage of at most 5 percent.** The vault enforces this on-chain, and allows **at most four base assets over its life** (removed ones count). No pool of a standard tier (tick spacing 1, 10, 60 or 200) can be traded. This describes the code in this repository, which is not yet deployed: the live evidence below is from an earlier deployment that used spacing-60 pools. Why, and what would lift the restriction, is under Operating caveats.

Every token must be gas-probed before it is allowlisted. A mirrored swap runs inside a callback whose gas is fixed by the watcher's request, and **the vault receives much less than the request.** The request is the gas limit of the whole delivery transaction: the transaction's base cost (about 25,300), the callback proxy's own work before the call (about 32,000) and the proxy's reserve (130,000 on Base Sepolia at the time of writing, read from the proxy) all come out of it. Measured on 2026-12-01 by replaying live deliveries: the deploy script's default request of 800,000 delivers **about 612,700**, and the watcher's minimum request of 650,000 **about 465,000** (measured by the gas probe through the real proxy). Earlier versions of this file said 670,000 and 520,000, which left out the first two costs. **The watcher contract's minimum of 650,000 is too permissive:** at about 465,000 delivered, two measured two-attempt exits (472,000, and 519,500 with mock tokens and a protocol fee) do not fit, and with the demo tokens the smallest headroom is about 40,000. **The deploy script therefore enforces a request of at least 800,000:** every live step, `check()` included, refuses less. The contract itself still accepts 650,000 to 900,000, so a watcher deployed any other way is not protected. The vault keeps 200,000 of what it receives for its own bookkeeping. Allowlist a token only if its worst-case buy and exit, measured against the real pool on a fork or the real chain, fit well inside what is delivered. **Measure the exit with one third-party liquidity boundary on its price path** (about 50,000 gas more; see Operating caveats). Measured on Base Sepolia, ordinary ERC20 tokens need about 140,000 to 265,000 gas for a whole first buy; tokens with transfer hooks, compliance checks or vote checkpoints can need far more (one real testnet token needs about 880,000 for a single buy), and a token whose transfer alone approaches the callback ceiling is unsupported in v1. If a token slips through, or its gas drifts upward later, the on-chain backstop is the capacity skip: a swap that uses up its gas allowance is reported as `CapacityExceeded`, nothing is bought, and it does not count toward the failure-streak breaker, so one heavy token cannot halt buys of the others. It is a report, not a fix: that token simply stops being mirrored until it is removed or the callback gas budget is raised.

Two scope limits follow from how detection works. First, the vault mirrors only Uniswap v4 swaps: detection is corroborated against the v4 PoolManager's own Swap log, so a leader's swaps on Uniswap v2 or v3, or routed through an aggregator, are not seen, and a leader who trades mostly there will be followed very little. Second, the leader's swap legs must transfer directly to and from the PoolManager. The common path, the Universal Router with Permit2 into a v4 pool, does exactly that (the leader's tokens go straight to the PoolManager and the output comes straight back), and subscribing to just those transfers also stops anyone from running up the watcher's costs by sending the leader dust. Swaps that route the leader's tokens through a custody contract or a permissioned-token adapter first are not seen. On a sample of real Unichain transactions about 99% of Universal Router swaps had the direct shape; check a prospective leader's own history before relying on it.

Token pairs are supported only when the token has the same decimals on the two chains (for example 18 on Unichain and 18 on Base). The vault checks this when you configure a token and refuses a mismatch, because the buy floor applies the leader's raw fill ratio to your local amounts. The base assets are assumed to match across chains too, and the same check runs when a base is configured. Handling differing decimals through a stored scale factor is a deferred enhancement.

The vault stores a full set of limits per base asset (per-trade cap, buy and exit slippage, open exposure, a rolling-window buy cap, a minimum buy, a failure-streak breaker and a drawdown stop). All are enforced on buys only except the exit slippage (and the optional exit leader-ratio floor, off by default), which govern exits. The per-token cap and the per-token buy tolerance apply as defaults to every token of the base and compose with the per-base limits, the tighter of the two binding. The watcher can be paused, reconfigured and retired by its owner. Retiring unsubscribes and pauses it permanently; it does not move funds, and the owner reclaims the reserve with a separate `withdrawReserve` call.

### Operating caveats

These are known, bounded limits that are documented rather than removed in code. Each is recoverable: the owner can always `withdraw`.

- **Pools are restricted: tick spacing at least 1,000 and fee at least 0.119 percent, with exit and buy slippage at most 5 percent.** Why: a swap pays gas for every initialized tick it crosses. On an ordinary pool, a few dust positions from anyone, or ordinary liquidity ranges, along an exit's path could make a large exit run out of the callback's gas and sell nothing. Under these rules an exit's price limit lies less than one tick spacing away, so **one exit attempt crosses at most one initialized tick,** whatever the liquidity or the price. `configureToken` and the limits setter enforce the rules, and nothing can switch them off after deployment. They do **not** promise that every exit fits the callback (a costly token may not), and they say nothing about buys. **Roadmap, not built:** bounding the number of initialized ticks one sale may cross, inside the swap, would lift this restriction.
- **An exit is not guaranteed to complete, and your pool's depth decides how much sells at once.** For your whole holding to sell in one sale, keep your own liquidity giving a base-side virtual reserve of at least 40 times your exposure cap, down to 10 percent below the price, in a pool with a fee of at most 1 percent (from about 2.7 percent, 40 times is not enough; computed). The deploy script checks the depth and the fee ceiling at deploy and `check()` time; **the vault checks neither.** The depth holds until the token has risen from its buy price to about 3.9 times at a 0.3 percent fee, or 2.9 times at 1 percent (computed; tested up to double), after which an exit can fill in part. What is not sold is asked for again only when the leader next sells that token into the same base, except after `CapacityExceeded`, after which nothing is carried; otherwise it stays until you `withdraw`.
- **Someone adding liquidity can make a carried amount be dropped.** What an exit could not sell is normally carried to the next sale. After `CapacityExceeded` (out of gas) nothing is carried, earlier amounts included: you keep that amount until the leader's full exit asks for everything, or you `withdraw`. A third party can cause this in two ways, and gets its liquidity back. (1) By forcing a second swap attempt that does not fit the gas. This needs a holding too large for one sale, which the 40 times depth rule above prevents while it holds. (2) By putting one liquidity boundary on the exit's path, which costs about 50,000 gas more. This matters only for a token so costly that the exit has less than that to spare, **and it works even under the depth rule.** So measure each token's exit with such a position in place before allowing it. With the demo test tokens on the live pool, the heaviest contained exit the gas probe measures needs about 405,800, with that boundary, of the 612,700 delivered. Always carrying instead was rejected: in a test, a position left in place then blocked every later exit.
- **Keep `maxDrawdown` non-zero.** A leader that also provides liquidity to the local pool can cycle the vault through buys and sells and collect the vault's pool fees. The drawdown stop, which counts realized loss since the last resume, is the only bound on that loss; setting it to 0 disables the bound.
- **Disabling the vault, or removing a token, pool or base, also stops exits of that position.** Those switches stop mirroring in both directions. A position held when one is used is not sold by the vault; recover it with `withdraw`. While the vault is disabled the tracked leader position keeps advancing, so the first sale after re-enabling can be sized larger than the vault's inventory justifies.
- **A dust sale can force a full exit once the tracked position is zero.** With no tracked position there is no fraction to compute, so the vault sells its whole remaining inventory of that token. The same happens when the leader holds more than the vault has been told about. The exit is at the market price, within the exit tolerance, and bounded by the vault's own inventory.
- **Do not allowlist fee-on-transfer or rebasing tokens.** The vault assumes standard ERC20 behavior. A fee-on-transfer token can be bought but cannot be sold, and a token that rebases down leaves the vault's ledger above its balance; either position gets stuck and can only be recovered with `withdraw`.
- **The buy local-spot floor does not defend against a pool pumped before the callback.** Every buy must clear both the leader-ratio floor and a wide floor taken from the pool's own pre-trade price. The second one bounds how far a swap executes from the price it saw, but when the pool was moved before the callback the reference moves with it. A leader who reports an absurd fill ratio into a pre-pumped pool can therefore still get a bad buy. This needs a malicious leader and is bounded by the per-trade cap, the exposure ceiling and the drawdown stop.

### Stale gas comments in `src/`, left on purpose

Comments in `src/MoochWatcher.sol` and `src/MoochVault.sol` still give the old figures (670,000 and 520,000 delivered, and the watcher's 650,000 minimum as if it were enough). **They are deliberately not edited.** `src/` is kept byte-identical to the source the deployed contracts were built from, so that the source to be verified on the explorers (not done yet) is exactly that source. NatSpec is part of the compiler's metadata, so editing a comment changes the metadata. It would **not** change the bytecode: this build sets `bytecode_hash = "none"`, so no metadata hash is in the deployed code. That also means the chain cannot show that the comments are unchanged; only leaving the files alone keeps them so. The figures in this file and in the deploy script are the correct ones.

A clean build of `src/` reproduces both deployed contracts' creation bytecode and runtime code byte for byte, immutables filled in (checked on 2026-12-01). Build settings: solc 0.8.30, optimizer with 200 runs, via IR, EVM version cancun, `bytecode_hash = "none"`.

## Choosing a leader

**Run the coverage report on a wallet before you follow it** (`tools/leader_coverage.py`, see Tools). Mooch sees only part of what a wallet does, and in an earlier 7-day sample of 23 leader-like Unichain wallets the median wallet had no swap it could mirror.

### The leader must trade, not provide liquidity, in your configured pairs

The watcher reads only the leader's own two transfers with the PoolManager: one token out and a different token in, in one transaction. It does not read the pool's swap log. So a liquidity operation that nets to exactly two such transfers looks the same as a swap, and your vault may follow it as one. A leader who also provides liquidity to your local pool can in addition move that pool around your buys and sells and collect your fees. **Do not follow a wallet that adds or removes liquidity in a pool of any configured pair.** The vault's reference band and drawdown stop limit the damage; they do not remove it.

**The coverage tool answers NO-GO for such an operation in a Uniswap v4 pool on the leader's chain whenever it can tie it to the leader:** the leader sent the transaction; or the PoolManager was paid by or paid the leader in it; or it changed a PositionManager position that the leader owns, or minted, moved or burned in the window. It finds the last even when nothing of the leader's moves, by reading every liquidity change in the pair's pools. **What it cannot do:**

- tie to the leader a change made through another router or a contract, sent by someone else, that pays the leader only indirectly or not at all. If the leader's tokens move in that transaction the data counts as partial (never GO); if nothing of the leader's moves, it is not seen;
- search a hooked or unusual-fee pool of the pair that no transaction of the leader's in the window shows;
- see positions held through someone else's contract (such as a liquidity manager), or one that was not touched in the window;
- check **your destination chain.** It reads only the leader's chain, so whether the leader provides liquidity to your local pool is **not** checked.

It can also say NO-GO wrongly, for instance when a hook changes liquidity inside the leader's own swap, or when one bundled transaction holds both the leader's swap and someone else's liquidity change.

### What can be mirrored (the coverage limits)

A leader transaction is **mirrorable** only if, counting just the tokens the watcher follows (your bases and tokens):

- the leader's wallet sends **exactly one** transfer of one token **directly to** the Uniswap v4 PoolManager and receives **exactly one** transfer of a different token **directly from** it;
- exactly one of the two is a configured base, the other a configured token.

Multi-hop v4 routes count, because the PoolManager nets the middle tokens to zero. These are **not** mirrored: a swap with a native-ETH leg (there is no ERC20 transfer for it); a swap on Uniswap v2 or v3, or any other venue; a route where the leader's tokens go through a router, custody contract or adapter before the PoolManager; more than one followed transfer on a side (the result then depends on delivery order); a token-for-token or base-for-base exchange. A swap in a hooked pool on the leader's chain is mirrored, but your hookless local pool may price it differently.

**What this means for exits matters most.** If the leader sells a token you hold by a route Mooch cannot see, or just moves it to another wallet, your vault keeps it, and its record of the leader's position stays too high until you `withdraw` or reset it.

The detection rule says nothing about price. The vault can still skip a mirrorable trade: its reference and exit bands, slippage floors, caps and gas limit all apply.

### The verdict

The tool applies these thresholds. **It never says GO on partial data:** a window shorter than 7 days, a failed or skipped request, a transaction limit that cut the list short, or a pool it could not identify.

**NO-GO,** from any amount of data, because more data cannot undo it:

- the wallet is a contract (it must be a plain account, or one delegated under EIP-7702);
- it added or removed liquidity in a pool of a configured pair (as far as the tool can see: see above).

**NO-GO,** only from complete data covering at least 7 days:

- fewer than **8** mirrorable swaps per 7 days;
- less than **25%** of its swaps are mirrorable;
- it looks like a bot: at least 8 swaps with a median gap under **120** seconds.

**CAUTION,** if nothing above applies but any of these does:

- the data is partial, or covers less than 7 days;
- no configured pairs were given, so the tool had to assume that you allowlist every token;
- less than **80%** of its swaps are mirrorable;
- it sold or moved away a followed token by a route Mooch cannot see (a **missed exit**);
- any mirrorable swap went through a hooked pool;
- its median trade is more than **1%** of the base side of the origin pool's active liquidity (large trades move that pool, and your buys are priced against your own);
- from data short of 7 days: it has fewer than 8 mirrorable swaps, or the bot pattern.

**GO** otherwise. GO means only that the coverage rule is met in that window. It is not a statement that the leader trades well, and a window's coverage does not predict the next one.

### New tokens need the gas probe

A mirrored swap runs inside a callback with a fixed gas allowance, and a token with a costly transfer may not fit. **Before you allowlist a new token, run `tools/gas_probe.py --candidate <token>`** and allowlist it only if every case fits (see Tools and Operating caveats). The probe measures the token as it is at one block; an upgradeable token can get costlier later.

## Tools

All three are read only, use only Python's standard library, and read no key.

### Gas probe

```
python3 tools/gas_probe.py                          # the deployed test tokens
python3 tools/gas_probe.py --candidate 0xTOKEN      # also a new token (--candidate-fee, --candidate-spacing)
```

It pins a Base Sepolia block (`--block`, default 20 behind the head), reads the proxy's reserve from the live chain, and sends each case **through the real proxy** with a transaction gas limit equal to the watcher's request (`--request`, default 800,000), so the vault receives what it would receive live. This method reproduces the gas a live delivery gave the vault exactly. The vault is a new one built from this repository; the PoolManager, the proxy and the test tokens' pool are the deployed ones. Cases: the first buy, a later buy, a proportional exit, a full exit, a full exit with one tiny third-party position on its path, and the same with four bases all holding the token and every exit feature on. For each it prints what the vault receives, the least it needs, and the headroom.

For a candidate it uses the token's pool against the test base at the given fee and spacing if one exists, otherwise it creates one on the fork, and adds liquidity there if the pool is too shallow. It sets balances directly on the fork, so a token whose balances cannot be set that way cannot be probed, which is not a pass. **Exit code: 0 every case fits; 1 a case does not fit; 2 the probe could not complete.** It needs Foundry, and Forge loads any `.env` in the project folder. It does not check fee-on-transfer or rebasing behaviour, or the price impact of a buy.

### Leader coverage

```
python3 tools/leader_coverage.py --network unichain --leader 0xWALLET --base 0x.. --token 0x.. --days 7
python3 tools/leader_coverage.py --network unichain --leader 0xWALLET --days 7          # survey: never GO
python3 tools/leader_coverage.py --load saved.json                                      # offline, from --save
```

`--network` is `unichain` or `unichain-sepolia`; the window is `--hours`, `--days` or `--from-block`/`--to-block`. It reads every transaction in the window in which the wallet sent or received an ERC20 token, and prints the counts by category, the missed exits, liquidity operations, hooked pools, cadence, trade size against the origin pool, configured pairs never traded, and the verdict by the rule above. With configured pairs it also reads every liquidity change in their pools in the window, and attributes each (`--max-liquidity-events`, default 5,000; beyond it the data is partial). It judges the **shape** of each swap, not whether Mooch would have delivered or filled it. The public RPCs allow 1,000 blocks per log query, so 7 days is about 1,800 queries, plus one or two for each liquidity change found. **Exit code: 0 GO, 1 CAUTION, 2 NO-GO, 3 could not run.**

Tests for both: `python3 -m unittest discover tools/tests` (offline).

### More than one base

The deploy script takes up to four bases (`ORIGIN_BASE_2`/`LOCAL_BASE_2` to `_4`, see `.env.example`), each with its own pool against the one token on both chains. `watcher()` follows all of them, `vault()` configures all of them with the default limits, and `align()` moves one pool at a time (`ALIGN_BASE`). All bases must share `TOKEN_DECIMALS` and the default limits, whose amounts suit an 18-decimal base worth about one WETH; the script refuses a vault whose base needs anything else.

`check()` verifies **every** declared base and its pools, reads the vault's own list of bases from its storage and refuses an active base that is not declared, and refuses any other active pool for a watched token. A pool of a token that is neither watched nor declared cannot be listed from contract state; it cannot trade, because the watcher does not report that token. To have `check()` look for those too, set `VAULT_FROM_BLOCK` to the vault's deployment block: it then reads the vault's whole log history, which on the public Base Sepolia RPC takes one query per 200 blocks (about 43 seconds of chain time). `check()` needs no key: set `DEPLOYER_ADDRESS`.

## Layout

```
src/MoochVault.sol            follower's vault (Base), a Reactive callback target
src/MoochWatcher.sol          reactive contract (Lasna): detection, corroboration, callback request, owner lifecycle
src/interfaces/               IMoochVault (shared callback ABI), IERC20Min
src/libs/V4Swapper.sol        exact-input swap through the v4 PoolManager (unlock, settle, take)
src/libs/SafeTransfer.sol     ERC20 transfer tolerant of tokens that return nothing
test/                         unit and integration tests against a real v4 PoolManager
test/probe/                   the gas probe's fork measurements (skipped unless run by tools/gas_probe.py)
tools/                        gas_probe.py, leader_coverage.py, vault_tokens.py (used by check()), and their tests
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

A real leader swap on Unichain Sepolia was mirrored on Base Sepolia through the Reactive network, with no mock in the path. This is the final hardened build: buys must clear both the leader-ratio floor and a wide local-spot floor, and a pool sitting at its price limit is reported as a market skip that does not count toward the failure-streak breaker. Limits, stated once: testnet; mock ERC20 tokens in private pools; one leader; three events, not a soak.

### Deployment

| What | Chain | Address |
|---|---|---|
| MoochWatcher | Reactive Lasna (5318007) | `0x223ab1deF23D14f4AF30A56D5fD808d069A38c03` |
| MoochVault | Base Sepolia (84532) | `0xF46Ff6F5C74F37aE7FD10f2E739F9d4dD61395eD` |
| Leader | Unichain Sepolia (1301) | `0x17a8DC98599cE1f18183EE40215BA8927b7218Cb` |
| Base token SUB / traded token SUA | Unichain Sepolia | `0x7Fa0E1eE620A88dE5b52c7D8c0f1C022D2D5b213` / `0xe5dCdD46D3AbB8e79405eB356e62926fdb6a94B2` |
| Base token SBB / traded token SBA | Base Sepolia | `0x5E0D986Ea61693b394f16D2344F0d23bA25b697d` / `0x7c0b807dCfA364b26AA9ADa1EAd6F048b2A1da03` |
| Leader router | Unichain Sepolia | `0xf587f73dd937EA4C0f1A1baB7Cc804dA52464c7A` |

Both pools are hookless v4 pools at fee 3000 and tick spacing 60 on the PoolManagers listed above, price-aligned before binding. Deployment transactions: watcher deploy `0x13509c8dee3779ee76b9776a10ac98f299db02e80800015aec862f127aebd562` (Lasna, block 8730101, funded with 6.0 lREACT); vault create `0x9b282f7d3d7b3b54d56267487a7abaa585781073631d3899b4a0fb92b2c47689` and token configuration `0x67d128e3c7746114ec65def939659133172ec17c1e4dd0fc359e31577d492a33` (Base, block 60829852); bind `0xa201414c1ae5577d8f627d57ea72d8f8d8478a4b99bc747e4cbff9d71bef5662` (Lasna, block 8730278). The optional per-token cap and exit leader-ratio floor are left off (0) in this deployment.

An earlier pair of the same contracts (before the final hardening) was retired: its watcher at `0xCa8567C69db480b00Bc5D805acD03770F0cD0162` was retired with `retire()`, which unsubscribes and pauses it, and its reserve was then reclaimed with a separate `withdrawReserve` call; its vault at `0x49633c99C58952637fB551EF301ADC3E399b8a8C` was emptied with `withdraw`.

### Proof of life

| Event | Unichain Sepolia | Reactive Lasna | Base Sepolia |
|---|---|---|---|
| Mirrored buy | leader swap `0x953d2f5693ad00a96f3cb95612e842b07cee98921d52f6dfea741e262091f413` (block 68235854) | watcher reaction `0x08746f8216b226a5950e3eeba8cdd72e2dc011fb7e1ae14a5e7c9b5bcaf5d1c5` (block 8730539) | vault mirror `0x236e30140ea055546248049fe1023f65a29e28b297ba34a5bbe6cad67ac0b1e4` (block 60832073) |
| Proportional exit | leader sell `0x0e458fcf510238eaab4a631a12010358a8885d3a995c6ab291b6a9152313dd6b` (block 68235895) | watcher reaction `0xdc4427ae471390fde94802d0307bc8427b113dec18dacb157db42983c7726eca` (block 8730579) | vault mirror `0x4829fc7abab4ee99ffb3dc886c0df63d5371b43498ca7024bdb5fcdb6d0e49f4` (block 60832281) |
| Dust, no reaction | transfer of 1,000 wei SUA to the leader from a non-PoolManager sender `0xe82b33d5f5ad572ce4d4312fcd2687354879da50ce2df01b5ea8245b3a8d6493` (block 68235935) | none; watcher reserve unchanged | none; no vault event, balances unchanged |

- **Buy:** the leader put in 0.005 SUB and received 4,647,863,850,903,092 SUA. The vault spent 0.005 SBB and received 4,647,863,850,903,092 SBA, and recorded the leader's position as the same amount.
- **Exit:** the leader sold 2,323,931,925,451,546 SUA, exactly half of its tracked position. The vault sold 2,323,931,925,451,546 SBA, exactly half of its own inventory, released 2,500,000,000,000,000 of 5e15 cost basis and struck a realized PnL of -8,978,727,100,460 wei. Exposure fell from 0.005 to 0.0025.
- **Dust:** over about 100 seconds the watcher reserve stayed at exactly 5,886,081,800,000,000,000 wei, with no `SwapDetected`, no vault event and no callback request naming the vault. The Reactive network never delivered the transfer, because it matches no pinned subscription.

### Headline metrics

- End-to-end latency from leader swap to vault mirror: about 1 to 2 seconds (block timestamps, one-second resolution: 1 second for the buy, 2 for the exit).
- Minimum-output margin on the buy: the effective floor was the leader's fill ratio less 3%, 4,508,427,935,375,999, and the vault received 3.1% above it. The wide local-spot floor (75% of the pool's own spot quote, about 3.51e15) was slack, as designed.
- Reactive cost: about 0.057 lREACT per leader swap (watcher reserve 6.000 to 5.943 for the buy, 5.943 to 5.886 for the exit).
- Callback cost: about 2.5e-6 ETH for the buy and 1.7e-6 ETH for the exit, paid from the vault's balance; proxy debt stayed 0. The buy's delivery transaction used 372,477 gas of a 650,000 limit (248,717 for the exit).

### Soak: the risk controls under sequence

After the three single proofs, a driver sent a designed sequence of leader swaps at the live pair while a separate monitor watched all three chains and matched each leader transaction to the vault's own event. The driver ran in three segments because it stops on its first anomaly and does not retry. It stopped three times, each time for a reason in the driver or its checks and none in the vault: a reorg check that compared only the block hash (run 1), a leader transaction that ran out of gas because two burst legs shared one gas estimate (run 2), and its final align step landing at a 20.12 bps price gap against a strict 20 bps target (run 3). The driver now sizes each swap's gas separately with headroom. The vault finished flat, confirmed directly on chain: inventory, leader position, exposure and cost basis all 0, proxy debt 0, no latch. Across the whole log, 22 leader swaps were observed and all 22 matched their declared outcome with every invariant holding (one burst leg was matched by hand after the stop; the full log and per-swap table are kept in the project notes, not here). Each leader transaction produced exactly one `Mirrored` or `Skipped` event, with no duplicates and none missing. This is a count, not a reliability claim: 22 of 22 puts the 95 percent upper bound on a failure rate at roughly 14 percent.

- **Exposure ceiling:** five 0.01 buys filled the 0.05 ceiling, and a sixth was skipped as `ExposureExceeded`.
- **Rolling-window buy cap:** with exposure room free but the window spent, a 0.01 buy and a burst of two 0.005 buys sent one to two seconds apart were all skipped as `WindowCapExceeded`, one outcome each. After the window rolled, buying resumed.
- **Minimum buy:** a 0.00005 buy was skipped as `BelowMinBuy`.
- **Guard trip:** a foreign swap opened a price gap, and the next leader buy was skipped as `GuardTripped`. The failure streak stayed 0 and the breaker did not latch.
- **Per-trade-cap clip:** a leader buy of 0.015 was mirrored as a 0.01 spend with `clipped` true.
- **Proportional exits:** exits of 25 percent, then one third of the remainder, and 50 percent of the leader's tracked position were each mirrored as exactly the same fraction of the vault's own inventory.
- **Full exit to zero:** the leader sold its whole tracked position and the vault sold its whole inventory, taking inventory, cost basis, exposure and leader position to exactly 0.
- **InsufficientInventory:** a leader sell with nothing tracked was skipped as `InsufficientInventory`.
- **Latency:** leader swap block to vault mirror block was p50 1 s and p95 2 s, max 2 s, over 21 swaps (block timestamps, one-second resolution).
- **Callback gas:** 119,989 to 339,030 gas, median 231,701, against the 650,000 limit.
- **Cost:** about 0.057 lREACT per leader swap (0.0572 at most). A swap by a non-leader on the watched pool cost 0.0237 to 0.0257 lREACT and produced no vault event. The watcher reserve went from 5.886 to 4.560 lREACT over the whole soak, 1.326 consumed.

**Finality observation.** About ten minutes after each swap the driver re-read the leader transaction on Unichain Sepolia. In all 22 re-checks the transaction was intact: same block height, status success, same leader amounts. In 14 of the 22, the hash of that block had changed since the first read, a block the transaction was still in. The first of these stopped the driver in run 1, because that check originally compared the block hash alone; it was then split into transaction integrity (a failure still stops the run) and block hash (a change is counted). No swap was ever dropped or altered. This fits the finality caveat above as corroboration: the hash a client sees seconds after inclusion is not always the hash the block ends with, so reacting near the origin head means reacting to data that can still be rewritten. We read it as consistent with preconfirmed blocks being replaced by the sealed block at the same height, but that explanation is our inference and Reactive's finality behavior is still unconfirmed. These runs saw no leader swap reorganized out, which says nothing about their absence in general, so the risk stays open.

### Verify it yourself

Read-only commands, public RPCs only (Base Sepolia `https://sepolia.base.org`; use the Lasna and Unichain Sepolia RPCs from their official docs):

```
cast call 0x223ab1deF23D14f4AF30A56D5fD808d069A38c03 "vault()(address)" --rpc-url $LASNA_RPC
cast call 0xF46Ff6F5C74F37aE7FD10f2E739F9d4dD61395eD "_CALLBACK_SENDER()(address)" --rpc-url https://sepolia.base.org
cast call 0xF46Ff6F5C74F37aE7FD10f2E739F9d4dD61395eD "leaderPosition(address)(uint256)" 0xe5dCdD46D3AbB8e79405eB356e62926fdb6a94B2 --rpc-url https://sepolia.base.org
cast receipt 0x236e30140ea055546248049fe1023f65a29e28b297ba34a5bbe6cad67ac0b1e4 --rpc-url https://sepolia.base.org
cast receipt 0x4829fc7abab4ee99ffb3dc886c0df63d5371b43498ca7024bdb5fcdb6d0e49f4 --rpc-url https://sepolia.base.org
```

The first call returns the vault and the second returns the watcher, which shows the two contracts are bound to each other. The `Mirrored` event in each Base receipt carries the leader's Unichain transaction hash, which links the mirror back to the swap above. The Base RPC limits `eth_getLogs` to 200 blocks per query.
