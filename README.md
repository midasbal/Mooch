<p align="center">
  <img src="docs/assets/hero.svg" alt="Mooch. A wallet you follow swaps on Unichain. Your vault follows on Base in about a second. Testnet, 35 of 36 delivered callbacks. Three lanes: Unichain Sepolia block 69269641, Reactive Lasna block 9689415, Base Sepolia block 66001007, from the recorded trade of proof 2." width="100%">
</p>

# Mooch

<p align="center"><b>Cross-chain copy trading with no operator.</b></p>

<p align="center">
<a href="https://themooch.vercel.app/app/"><img alt="Try the app at themooch.vercel.app" src="https://img.shields.io/badge/try_the_app-themooch.vercel.app-FF6A2B?style=flat-square&labelColor=0B0C0E"></a>
<a href="https://themooch.vercel.app/docs/"><img alt="Read the docs at themooch.vercel.app/docs" src="https://img.shields.io/badge/docs-themooch.vercel.app%2Fdocs-FF6A2B?style=flat-square&labelColor=0B0C0E"></a>
<a href="https://themooch.vercel.app/app/start/"><img alt="Network: Unichain Sepolia, chain id 1301, where the leader trades" src="https://img.shields.io/badge/network-Unichain_Sepolia-8B8A92?style=flat-square&labelColor=0B0C0E"></a>
<a href="https://themooch.vercel.app/app/start/"><img alt="Network: Reactive Lasna, chain id 5318007, where the watcher runs" src="https://img.shields.io/badge/network-Reactive_Lasna-8B8A92?style=flat-square&labelColor=0B0C0E"></a>
<a href="https://themooch.vercel.app/app/start/"><img alt="Network: Base Sepolia, chain id 84532, where the vault lives" src="https://img.shields.io/badge/network-Base_Sepolia-8B8A92?style=flat-square&labelColor=0B0C0E"></a>
<a href="#the-source-matches-the-deployed-bytecode"><img alt="Both contracts are verified on block explorers" src="https://img.shields.io/badge/contracts-verified_on_explorers-5FAF8B?style=flat-square&labelColor=0B0C0E"></a>
<a href="#tests"><img alt="Foundry suite: 556 passed, 0 failed, 3 skipped" src="https://img.shields.io/badge/foundry_tests-556_passed-5FAF8B?style=flat-square&labelColor=0B0C0E"></a>
<a href="#testing-and-review"><img alt="Not audited, reviewed internally" src="https://img.shields.io/badge/audit-none%2C_reviewed_internally-D9C35B?style=flat-square&labelColor=0B0C0E"></a>
<a href="LICENSE"><img alt="License: MIT" src="https://img.shields.io/badge/license-MIT-8B8A92?style=flat-square&labelColor=0B0C0E"></a>
</p>

A leader trades on Unichain, and your own vault on Base follows. No bot, keeper, relayer or server run by you or by us sits between the two: a reactive contract on the Reactive network sees the leader's trade and asks the network to call your vault.

> **Status:** live on testnet. Both contracts are verified on block explorers. The vault's event came 1 second after the leader's swap in 35 of 36 delivered callbacks, and 2 seconds in one (testnet, light load). **Not audited, reviewed internally.** Read [Status and scope](#status-and-scope) before anything else.

## At a glance

| | |
|---|---|
| **What it is** | Cross-chain copy trading with no operator. A leader trades on Unichain, and your own vault on Base follows. |
| **Status** | Testnet only. Not audited, reviewed internally. Ten live proofs and one soak of 25 leader swaps: counts, not a reliability claim. |
| **Chains** | Unichain Sepolia (chain id 1301): the leader trades. Reactive Lasna (chain id 5318007): the watcher runs. Base Sepolia (chain id 84532): the vault lives. |
| **Watcher** | `0x688565A4B5ED88b1999305Bdd3B47a290767575c` on Reactive Lasna |
| **Vault** | `0xABa540C39e2F78eA4CA2c7dBa5A475099FDb4dc8` on Base Sepolia |
| **Leader** | `0x17a8DC98599cE1f18183EE40215BA8927b7218Cb` on Unichain Sepolia, a wallet we drive with a script |
| **Owner of both contracts** | `0x4E913316596C819bb4b95F4432739bb63BDCe422` |
| **Market** | Mock tokens: SUB and SUA on Unichain Sepolia, SBB and SBA on Base Sepolia. Two hookless test pools, fee 0.3 percent. |
| **Deployed** | 2026-12-01. Callback gas request 800,000. |
| **Vault defaults** | 0.01 per buy, 0.05 open exposure, 0.05 per rolling hour, buy tolerance 3 percent, exit tolerance 5 percent, both price bands 20 percent. See [Live deployment](#live-deployment). |
| **Latency** | Leader swap to vault event: 1 s in 35 of 36 delivered callbacks, 2 s in one. |
| **Watcher cost** | 0.0389 lREACT per leader swap. A swap by someone else costs 0. |
| **Callback fee (vault)** | 0.93 to 2.38 µETH in the soak, at testnet prices. |
| **Tests** | Foundry: 556 passed, 0 failed, 3 skipped. Python tools: 57 passed. |
| **Verified on** | Blockscout (Base Sepolia), Reactscan (Reactive Lasna) and Sourcify (a partial match). |
| **Links** | [App](https://themooch.vercel.app/app/), [docs](https://themooch.vercel.app/docs/), [evidence](docs/evidence/README.md), [source](src/). |

## Status and scope

Read this before anything else.

- **Testnet only.** Unichain Sepolia, Base Sepolia and Reactive Lasna.
- **Our own demo market.** The tokens are mocks. Both pools are test pools that we created and supplied with liquidity. Anyone could trade them. The leader is a wallet we drive with a script. In our tests, price gaps between the two pools stayed until we moved the Base pool back ourselves: no arbitrage did it for us.
- **One leader, one vault, one watcher.** The pair is bound for life.
- **Not audited.** The code has not been audited. It was reviewed internally; what that covered, and what it did not, is under Testing and review.
- **Small numbers.** The live evidence is ten proofs and one soak of 25 leader swaps. These are counts, not a reliability claim.

## The problem

A vault on one chain that follows a trader on another needs something to carry the news across. Mooch uses a reactive contract on the Reactive network for that, so no bot, keeper, relayer or server run by you or by us sits in between. The cost of that design is spelled out, not hidden: the vault follows the leader's direction and proportions at your chain's prices, an exit is not certain to complete, and what you must trust is the Reactive network, the callback proxy and the two contracts. [What you get](#what-you-get) says what you receive, [Safety model](#safety-model) says what bounds a buy and an exit, and [Operating caveats](#operating-caveats) lists every limit we know of.

## How it works

```mermaid
flowchart TD
    A["Leader swaps on Unichain (Uniswap v4)"] --> B["Watcher on Lasna sees the leader's two transfers"]
    B --> C{"One followed token out, a different one in?"}
    C -- no --> N["Nothing mirrored, no event"]
    C -- yes --> D["Watcher requests a callback"]
    D --> E["Proxy delivers it to Base"]
    E --> F["Vault classifies the fill"]
    F --> G{"Switches and limits allow a trade?"}
    G -- yes --> H["Trades on its own pool: Mirrored"]
    G -- no --> I["Skipped, with a reason"]
```

### The pieces

| Piece | Chain | What it does |
|---|---|---|
| `MoochWatcher` | Reactive Lasna | A reactive contract. It subscribes to the leader's token transfers on Unichain, recognises a swap, and requests a callback. It pays for its own execution from its lREACT balance, called its **reserve**. |
| Reactive network and callback proxy | Lasna to Base | Runs the watcher when a subscribed log appears, and delivers the callback to Base through the callback proxy. |
| `MoochVault` | Base Sepolia | Your funds and your limits. It accepts callbacks only from that proxy and only for that watcher, handles each leader transaction once, and trades on a Uniswap v4 pool. It pays callback fees from its own ETH. |

**No off-chain infrastructure is in the operating path.** The scripts in this repository deploy, check and measure. None of them has to run for a trade to be mirrored. Three things are still your job, by hand: keeping the watcher and the vault funded, watching their warnings, and checking that your pool stays deep enough.

### What you must trust

What you must trust is the Reactive network (if it stops delivering, mirroring stops and you can still withdraw), the callback proxy, and the two contracts.

### Detection: what the watcher claims, and no more

The watcher reads only the leader's own two transfers with the Uniswap v4 PoolManager. For every token it follows it makes two subscriptions: transfers **from the leader to the PoolManager**, and **from the PoolManager to the leader**. It does not subscribe to any pool's `Swap` log.

> Mooch mirrors a leader's **net exchange of one followed token for another against the Uniswap v4 PoolManager within a single transaction**: the leader's wallet sent exactly one token directly to the PoolManager and received exactly one different token directly from it. The amounts are what the leader actually paid and received, after fees. Multi-hop v4 routes are included, because the PoolManager nets the middle tokens to zero.

What follows from that:

- Nothing a stranger does **outside the leader's own transactions** can cause a mirror: not a gift, not dust, not trading on the same pool. A transfer between the leader and anyone but the PoolManager matches no subscription. Someone else's swap on the leader's pool costs the watcher nothing: in four live tries its balance did not change by one wei.
- A mirror has the direction of the leader's two transfers, and their amounts.
- More than one followed transfer on a side, seen before the pair is complete, makes the transaction ambiguous and nothing is mirrored. A transfer that arrives after the first complete pair is ignored, so a size can be understated.

What it does **not** guarantee:

- **It does not verify that the exchange was a swap.** A leader's own liquidity operation that nets to exactly one token out and another in looks the same. Only the leader can produce this. Choosing a leader who does not provide liquidity in your pairs is the main control (see Choosing a leader). In research on Unichain mainnet, none of 149 liquidity, donation and other non-swap PoolManager transactions formed such a pair, and in 1,404 transactions where a leader-like wallet moved tokens with the PoolManager, every pair-shaped one contained swaps that explained it.
- **A hostile hook on the leader's pool can mis-join the two transfers** by sending the leader a gift during the swap, so the mirror carries the gift's amount. The vault's price band rejects an absurd amount. A fake amount near the market price passes.
- It assumes the logs of one transaction arrive in order, and that the leader is not crafting transactions to deceive its followers.
- A route through a router, custody contract or adapter before the PoolManager, a native-ETH leg and any venue other than Uniswap v4 are **skipped silently**, with no event. A route that mixes venues is seen only through its v4 part, so its size can be understated.

### What the vault does with a callback

1. **Classifies** the fill first, before any switch or limit (see Safety model), and updates its record of the leader's position.
2. Applies your switches and limits.
3. Trades on its own hookless v4 pool, or emits `Skipped` with a reason. Every callback the vault processes ends in `Mirrored` or `Skipped`. A swap that never reaches the vault leaves no event there.

## Quick links

| | |
|---|---|
| **Live app** | [https://themooch.vercel.app/app/](https://themooch.vercel.app/app/) |
| **Docs** | [https://themooch.vercel.app/docs/](https://themooch.vercel.app/docs/) |
| **Evidence** | [docs/evidence/](docs/evidence/README.md), starting with [one trade traced across three chains](docs/evidence/full-loop.md) |
| **MoochVault** | [Blockscout, Base Sepolia](https://base-sepolia.blockscout.com/address/0xABa540C39e2F78eA4CA2c7dBa5A475099FDb4dc8?tab=contract), [Sourcify](https://sourcify.dev/#/lookup/0xABa540C39e2F78eA4CA2c7dBa5A475099FDb4dc8) |
| **MoochWatcher** | [Reactscan, Reactive Lasna](https://lasna.reactscan.net/address/0x688565A4B5ED88b1999305Bdd3B47a290767575c), [Sourcify](https://sourcify.dev/#/lookup/0x688565A4B5ED88b1999305Bdd3B47a290767575c) |
| **Demo video** | VIDEO_LINK |
| **Source** | [https://github.com/midasbal/Mooch](https://github.com/midasbal/Mooch) |

## Contents

- [Status and scope](#status-and-scope)
- [The problem](#the-problem) and [How it works](#how-it-works)
- [One recorded trade](#one-recorded-trade)
- [What you get](#what-you-get) and [Measured figures](#measured-figures)
- [Safety model](#safety-model), [Operating caveats](#operating-caveats) and [Choosing a leader](#choosing-a-leader)
- [The app and the docs](#the-app-and-the-docs)
- [Deploy your own](#deploy-your-own), [Tools](#tools) and [Build and test](#build-and-test)
- [Live deployment](#live-deployment) and how to [verify it yourself](#verify-it-yourself)
- [Evidence](#evidence) and [Testing and review](#testing-and-review)
- [Roadmap](#roadmap), [Layout](#layout) and [Dependencies and license](#dependencies-and-license)

## One recorded trade

One of the ten live proofs, a buy of proof 2, on 2026-12-01. The leader swapped 0.004 SUB for 0.003909289343933394 SUA on Unichain Sepolia. The watcher on Reactive Lasna was given the two transfers in two reactions, the second of which detected the swap and requested the callback. The vault on Base Sepolia then spent 0.004 SBB and received 0.003909289343933394 SBA, the same amounts as the leader because the two pools were at the same price. The Base block is 1 second after the Unichain block (block timestamps, one-second resolution). The full trace, with an exit as a second example, is in [docs/evidence/full-loop.md](docs/evidence/full-loop.md).

| Step | Chain | Block | What happened | Transaction |
|---|---|---|---|---|
| 1 | Unichain Sepolia | 69269641 | The leader pays 0.004 SUB to the PoolManager and receives 0.003909289343933394 SUA from it | [0x598b58...0c7c](https://unichain-sepolia.blockscout.com/tx/0x598b58191b66fd57cd2050994708e764127c708f43da32c4b08e75a3d4dd0c7c) |
| 2 | Reactive Lasna | 9689415 | The watcher is given one transfer (the leader to the PoolManager) | [0xd23435...ab48](https://lasna.reactscan.net/tx/0xd23435fa66108b3dc36c9733a29846d8238c58112b8df2116c66f390a1ddab48) |
| 3 | Reactive Lasna | 9689415 | The watcher is given the other transfer, now has the pair, emits `SwapDetected` and requests the callback | [0x197016...b7b7](https://lasna.reactscan.net/tx/0x19701674884f5e09ff68bf7b789b778202417aa3498a9a01753073c6b247b7b7) |
| 4 | Base Sepolia | 66001007 | The callback is delivered: the vault spends 0.004 SBB and receives 0.003909289343933394 SBA | [0x3a95d1...783b](https://base-sepolia.blockscout.com/tx/0x3a95d1451a6e60924bf14854e647a8d25fbfe2bb49519e471bf2de7a5e49783b) |

```mermaid
sequenceDiagram
    participant L as Leader (Unichain Sepolia)
    participant W as Watcher (Reactive Lasna)
    participant P as Callback proxy (Base Sepolia)
    participant V as Vault (Base Sepolia)
    L->>L: Swap 0.004 SUB for 0.003909289343933394 SUA, block 69269641
    L-->>W: Transfer from the leader to the PoolManager, block 9689415
    L-->>W: Transfer from the PoolManager to the leader, block 9689415
    W->>W: SwapDetected, callback requested
    W->>P: Callback request
    P->>V: Callback delivered, block 66001007
    V->>V: Classify, check limits, buy 0.004 SBB for 0.003909289343933394 SBA
```

**The order above is by cause, not by clock.** The times are block timestamps from three different chains, in whole seconds, and the clocks are not one clock. In both examples in the full trace the Lasna reactions are stamped earlier than the leader's swap that caused them. What links the three is the Unichain transaction hash: each reaction's input carries it, `SwapDetected` and the vault's `Mirrored` event both index it, and the delivery's payload contains it.

To read the four transactions yourself (read only, needs [Foundry](https://getfoundry.sh)):

```bash
cast receipt 0x598b58191b66fd57cd2050994708e764127c708f43da32c4b08e75a3d4dd0c7c --rpc-url https://sepolia.unichain.org
cast receipt 0xd23435fa66108b3dc36c9733a29846d8238c58112b8df2116c66f390a1ddab48 --rpc-url https://lasna-rpc.rnk.dev/
cast receipt 0x19701674884f5e09ff68bf7b789b778202417aa3498a9a01753073c6b247b7b7 --rpc-url https://lasna-rpc.rnk.dev/
cast receipt 0x3a95d1451a6e60924bf14854e647a8d25fbfe2bb49519e471bf2de7a5e49783b --rpc-url https://sepolia.base.org
```

## What you get

The vault follows the leader's direction and proportions on your chain, at your chain's prices. It does not copy the leader's fills. The leader trades on another chain in another market, so your entry and exit prices will differ.

- **Buys** spend what the leader spent, in the base asset, cut down by your limits. A buy goes through only if it returns at least the leader's own fill ratio less a tolerance. Someone on your chain cannot move that reference, because it comes from the leader's chain.
- **Sells** are proportional: if the leader sells a quarter of the position the vault has been told about, the vault asks to sell a quarter of what it holds. Sells are not capped.
- **An exit is not guaranteed to complete,** and it is not protected against a sandwich the way a buy is. See Safety model and Operating caveats.
- **Only you can withdraw,** and a withdrawal always pays the owner.

In the two runs on the current deployment, the vault's event came **1 second after the leader's swap in 35 of 36 delivered callbacks, and 2 seconds in one** (difference of block timestamps, which have one-second resolution; testnet, light load).

## Measured figures

| What | Result |
|---|---|
| Leader swap to vault event | 1 s in 35 of 36 delivered callbacks, 2 s in one (11 in the proofs, all 1 s; 25 in the soak) |
| Watcher cost per leader swap | **0.0389 lREACT** (soak, 25 swaps: mean 0.038894, median 0.038874, range 0.038872 to 0.039354; proofs, 12 swaps: mean 0.038900). Two reactions per swap, about 190,000 and 119,000 gas. At Lasna's gas price of about 100 gwei; the cost moves with that price. The highest figure is the reaction that also emitted a warning. |
| Cost of a swap by someone else on the leader's pool | **0.** Reserve unchanged to the wei, 4 of 4 |
| Callback fee paid by the vault | 0.93 to 2.38 µETH in the soak (mean 1.69; skips are the cheaper ones), 1.7 to 2.8 µETH in the proofs. At testnet prices. |

Whether the vault bought, sold or skipped made no material difference to the watcher's cost. It is charged the same when the vault never receives the callback.

## Safety model

The limits bound **buys.** Exits are not capped or rate limited, so that a limit never keeps you in a position. What bounds an exit is what you hold and the checks below.

### Classify first

Before any switch or limit, the vault decides what the leader's fill means for its record of the leader's position. Sells are sized from that record.

| Leader fill | Tracked position |
|---|---|
| Buy in a configured pool, **within the buy band** | rises, **even if the vault then does not trade** (frozen, exit-only, a latch, a cap, no funds) |
| Buy **outside the band** | unchanged; `Skipped(RatioOutOfBand)` |
| Buy with no configured pool, or one that cannot be judged (unreadable price, pool too thin) | unchanged |
| **Any attributable sale,** in or out of band, with or without a pool | falls, not below zero |
| One token swapped for another | the token sold falls; the token received is not tracked |

A pool is too thin to judge a buy when the base side of its active virtual reserve is below your per-trade cap. This is a threshold, not a guarantee.

### The two bands and the buy floors

- **Buy band** (20 percent by default, per base, at most 50 percent, 0 switches it off): the leader's implied price for the whole fill must be within this distance of your pool's current price.
- **Exit band** (20 percent by default; 0, or 10 to 50 percent): an exit is refused if the leader's implied price differs from your pool's current price by more than that.
- **A buy must clear two floors:** the leader's own fill ratio less your buy tolerance, and a fixed floor 25 percent under what your pool's current price implies. A buy is all or nothing.

The bands are backstops against fake or badly priced fills. A fake fill near the market price passes them.

### Partial exits

- An exit asks to sell **what is still owed from earlier exits, plus the leader's fraction of the rest.** If the tracked position is already zero, it asks for everything the vault holds of that token against that base.
- The swap carries a **price limit** taken from your pool's price just before it, so that the average price is no worse than your exit tolerance. It sells what fits. With uneven liquidity it can retry once with a stricter limit, so **asking for more can sell less.**
- What could not be sold because of price or a failed swap is **carried** (`exitBacklog`) and asked for again only when the leader next sells that token into the same base. **After `CapacityExceeded` (out of gas) nothing is carried,** earlier amounts included.
- When the leader's tracked position reaches zero and the vault still holds the token, it emits **`ExitResidual`** (not for a token you have removed).

### On-chain containment rules

The vault refuses pools and settings outside these, and nothing can switch the rules off after deployment:

| Rule | Value |
|---|---|
| Pool tick spacing | **at least 1,000** |
| Pool fee | **at least 0.119 percent** |
| Slippage: exit, buy and per-token | **at most 5 percent** |
| Base assets over the vault's life, removed ones included | **at most 4** |

With these, **one exit attempt crosses at most one initialized tick,** whatever the liquidity or the price. The rules bound ticks, not gas, and say nothing about buys. Why they exist is explained under Operating caveats.

### Your switches and recoveries

| Control | Effect |
|---|---|
| **Exit-only** (`setExitOnly`) | No new buys. Sells still follow the leader out. Buys within the band are still tracked, so exits stay proportional. |
| **Emergency freeze** (`setEnabled(false)`) | Nothing trades, **exits included.** Fills are still classified and tracked. |
| **Withdraw** | Always available to the owner, in any state. It moves tokens to you; it does not sell them. |
| **Position reset** (`resetLeaderPosition`) | Sets the tracked position of one token to zero, the only value it can set. It is the only way to correct a position that is too high. Later sales then ask for everything. **It can leave you holding more than without it,** because a larger request can trip the stricter limit or run out of gas. **Do not use it while exits report `CapacityExceeded`; withdraw instead.** |
| **Resume buys** (`resumeBuys`) | Clears the failed-swap and realized-loss latches. |
| **`coverDebt`**, on both contracts | Anyone may call it, sending the money or not, to pay the contract's whole debt from its balance. Proven live on both (proofs 9 and 10). |

### Warnings

- **Reserve warning** (watcher): two thresholds, low and critical, off until set. The watcher checks its balance at the start of every reaction, before that reaction is charged, and also on a withdrawal, `coverDebt` and a threshold change. `ReserveLow` fires once per downward crossing and re-arms after a top-up. **Set now: 1.0 and 0.4 lREACT,** about 25 and 10 leader swaps at the measured cost.
- **ETH warning** (vault): one threshold, off until set. The vault checks at the start of each delivery, before paying for it, and on a withdrawal, `coverDebt` and a threshold change. So a delivery that takes the balance under the threshold is seen at the next one. **Set now: 0.0002 ETH,** at least about 70 deliveries at the highest fee seen.
- **A warning is only an event.** Nobody is told unless you watch for it. Balances are checked only when a contract is called, a `coverDebt` that fails for lack of funds also rolls back its own warning, and a contract already in debt may get no call that could warn you.

A **paused** watcher requests nothing, and swaps seen while paused are never replayed. **Retiring** a watcher is permanent.

Ownership of each contract moves in two steps (propose, then accept). The watcher's first owner is set in one step at deployment. **The vault owner and the watcher owner are separate:** whoever owns the watcher can pause or retire it, drain its reserve or change the followed tokens, which cuts or changes your exit signals. Hold and transfer both together.

## Operating caveats

Every limit we know of. `withdraw` always works for the owner.

### Ordinary pools are refused

v1 trades only pools with **tick spacing at least 1,000 and fee at least 0.119 percent.** No standard tier (spacing 1, 10, 60 or 200) can be used. **Why:** a swap pays gas for every initialized tick it crosses. In an internal review, a few extra liquidity boundaries on an exit's path in an ordinary pool made a large exit run out of the callback's gas, so that it sold nothing. Under the rules, an exit's price limit is less than one tick spacing away. The roadmap's bounded-crossing fix would lift this restriction.

### Exits

- **An exit can fill in part, or not at all.** What is left waits for the leader's next sale into the same base, if one comes. A sale into a different base does not retry it.
- **How much sells at once depends on your pool.** For your whole holding to sell in one sale, keep your own liquidity giving a base-side virtual reserve of **at least 40 times your exposure cap,** down to 10 percent below the price, in a pool with a **fee of at most 1 percent.** The deploy script and `check()` test this at that moment. **The vault enforces neither the depth nor the fee ceiling.** It lapses if you raise caps, remove liquidity, or the token rises from your buy price to about 3.9 times at a 0.3 percent fee, or 2.9 times at 1 percent (computed; tested up to double).
- **The carried amount can be dropped.** After `CapacityExceeded` the carry is set to zero, and `exitBacklog` reads zero although you still hold more than your share, so **watch those skips.** A third party can cause this and get its liquidity back, in two ways: by forcing a second swap attempt that does not fit in the gas, which needs a holding too large for one sale (the depth rule prevents that while it holds); or by putting one liquidity boundary on the exit's path, which costs about 50,000 more gas and matters only for a token so costly that the exit has less than that to spare, **even under the depth rule.** Keeping the carry instead was rejected: in a test, a position left in place then blocked every later exit.
- **The exit tolerance is measured against your pool at the moment of the sale,** not against the leader's price. Someone who moves your pool just before an exit can make you sell at a worse price: **the 5 percent tolerance does not bound a sandwich.** The exit band limits how far your pool may be from the leader's price (20 percent by default). One partial sale at 5 percent slippage can move the pool by about 9 percent; if nobody trades it back, the next sale starts from there. With the exit band off and no leader floor (an optional setting, off by default), this is not bounded.
- **An exit tolerance at or below the pool's total swap fee means no exit can fill.**
- A tiny sale of a tiny holding can round to nothing (`ZeroSize`); a later sale asks again from the leader's fraction.
- **The freeze, and removing a token, pool or base, also stop exits** of that position. No `ExitResidual` is emitted for a removed token.

### The record of the leader's position can be wrong

- **Holdings the leader already had are not tracked.** The vault knows only what it has been told since deployment. Tokens the leader got earlier, by transfer or on another venue are invisible to it. A sale from them is measured against the smaller tracked position, so **a small sale can be a full exit for you:** in a test rerun against the current code on 2026-12-01, a 1 percent sale from a holding 100 times the tracked one sold all of the vault's holding (a 0.5 percent sale sold half; with nothing hidden, a 1 percent sale sold about 1 percent).
- **With a tracked position of zero, any leader sale of the token, however small, asks for your whole holding.**
- **The position can be too high,** which makes your exits too small. Causes: fake buys within the band, sales the watcher cannot see, and sales that are lost (a paused watcher, either contract in debt, a callback that reverts or runs short of gas, a token no longer followed, a transaction skipped as ambiguous). **After any outage, compare your holdings with the leader's.**
- **It can be too low.** Someone who pushes your pool outside the buy band just before a callback makes the vault reject a real buy and leave it untracked. Later sales then sell a larger share of your holding.
- **A rejected fake sale still lowers the position,** so a later small sale can ask for everything.
- **A refused exit is not remembered once the leader buys again** (exits refused by the freeze, an unsupported pool, the exit band, size, or a token-for-token swap).

### Swaps missed during debt are not queued

If either contract owes a debt, it stops being served. Live, three buys **were never delivered,** including after the debts were paid (still undelivered 17 to 33 minutes later): the one whose charge put the watcher into debt, one made while the watcher was in debt, and one made while the vault was. This is what we observed; Reactive's documentation does not say whether such events are dropped or queued. A debt on the vault's side still costs the watcher its full reaction fee. A missed **sale** leaves the tracked position too high.

### Native ETH is not followed, in either direction

A native-ETH leg has no ERC20 transfer, so the watcher sees one leg and does nothing, with no event. **If the leader sells a token you hold for native ETH, the vault keeps it** and its record stays too high, until you withdraw or reset. In the research sample, only 1 of 102 sales into ETH followed an earlier mirrorable buy of the same token by the same wallet, within one week of data; that is an estimate from a small, windowed sample, not a bound.

### Uniswap v2 and v3 are not covered

The watcher sees only transfers with the Uniswap v4 PoolManager. From a 7-day sample of **23 leader-like wallets on Unichain mainnet, 518 swaps** (November 2026):

| | Share of swaps |
|---|---|
| Mirrorable by the current detection rule | **29.7 percent** (154 of 518) |
| Native-ETH leg | 35.9 percent |
| Uniswap v3 only | 31.5 percent |
| Everything else | the rest |

Uniswap v2 was rare: it appeared in 133 of the 39,844 swap transactions in the chain-wide sample windows. The native-ETH and v3 figures were classified under an earlier, stricter rule; under that rule **the median wallet had nothing mirrorable** (14 of the 23 had none), and the median was not recomputed for the current rule. Across 2,400 swap transactions sampled chain-wide, the current rule would mirror 39.5 percent. The sample is thin and its wallets were chosen by behaviour filters, so treat these as indications. **Run the coverage tool on your own leader.**

### Funding and debt

- **Fund the watcher by plain transfer of lREACT to its address.** Do not fund it through the system contract's `depositTo`: that credit is not in the watcher's balance, so the reserve warning cannot see it. (`depositTo` remains a way to revive a contract that is already in debt.)
- **Check its debt on the system contract,** not only its balance: `cast call 0x8888888888888888888888888888888888888888 "debt(address)(uint256)" $WATCHER --rpc-url $LASNA`. In the live test, one reaction left a debt while the balance stayed untouched, because payment is all or nothing. Withdrawing the reserve removes what charges are paid from.
- **Fund the vault with ETH** and check its debt on the callback proxy.
- At the measured cost, 4 lREACT lasts about 100 leader swaps. **Mainnet costs were not measured.**
- `health()` on the vault has blind spots: the realized-loss flag shows only after a buy has evaluated it, never in exit-only mode, and an unconfigured base reads as healthy with unlimited room.

### Finality, delivery and reorgs

Reactive documents no delivery or ordering guarantee for the logs it passes on. The watcher's logic does not depend on the order of separate transactions, and it ignores an exact repeat of a log; the detection claim above does assume that the logs of one transaction arrive in order.

Reactive also documents no finality or confirmation rule for the chain it watches (its own chain has instant finality). Our measurements show the callback landing about a second after the leader's block, too soon to be waiting for that block to be final. So **the watcher acts on blocks that can still change.** If a leader swap is reorganized away after the vault has mirrored it, the vault keeps a trade that never happened on the leader's side, and its record of the leader is off. A callback already sent is not recalled. Per-trade and exposure caps bound the size of such a buy; they do not remove the risk. This is **open.**

### Callback gas: the corrected figures, and the 800,000 floor

A mirrored trade runs inside the gas of the callback. **The vault receives much less than the watcher requests,** because the request is the gas limit of the whole delivery transaction: its base cost (about 25,300), the proxy's own work before the call (about 32,000) and the proxy's reserve (130,000, read from the proxy; its owner can change it) all come out first.

| The watcher requests | The vault receives |
|---|---|
| 800,000 (the deployment) | **about 612,700** (replays of live deliveries) |
| 650,000 (the watcher contract's minimum) | **about 465,000** (gas probe) |

Earlier versions of this project said 670,000 and 520,000, which left out the first two costs. **The watcher's 650,000 minimum is too permissive:** about 465,000 does not fit two measured two-attempt exits (472,000, and 519,500 with mock tokens and a protocol fee), and with the demo tokens leaves about 40,000 to spare. **The deploy script refuses any request below 800,000,** in every live step including `check()`. The contract itself still accepts 650,000 to 900,000, so a watcher deployed another way is not protected. The vault keeps 200,000 of what it receives for its own bookkeeping.

### Tokens and pools

- **Allowlist only tokens that have passed the gas probe.** A token with a costly transfer may not fit; it then shows as `CapacityExceeded`, which does not count toward the failed-swap latch.
- **No fee-on-transfer or rebasing tokens.** A fee-on-transfer token can be bought but not sold, and a token that rebases down leaves the vault's ledger above its balance. Only `withdraw` recovers either. The tools do not detect them.
- A token must have the **same decimals on both chains** (the vault checks).
- v4 pools only, and the vault's own pools are hookless.
- **Your own limits matter.** Keep the realized-loss limit (`maxDrawdown`) above zero: a leader who also provides liquidity in your pool can otherwise cycle the vault through trades and collect its fees. A very large per-trade cap, used to switch the cap off, makes every banded buy untracked and skipped.
- The 25 percent buy floor moves with your pool. A malicious leader, together with someone who has moved your pool, could still get you a bad buy within your caps.
- **Every cap is per base.** With two bases, the vault can hold twice one exposure cap. A carried amount is retried only through its own base.

## Choosing a leader

**Run the coverage report on a wallet before you follow it** (`tools/leader_coverage.py`, see Tools).

### The leader must trade, not provide liquidity, in your configured pairs

The legs-only rule cannot tell a liquidity operation that nets to two transfers from a swap, so your vault may follow it as one. A leader who also provides liquidity to your pool can in addition move it around your buys and sells and collect your fees. **Do not follow a wallet that adds or removes liquidity in a pool of any configured pair.** The bands and the realized-loss limit reduce the damage; they do not remove it.

**The coverage tool answers NO-GO for such an operation in a Uniswap v4 pool on the leader's chain whenever it can tie it to the leader:** the leader sent the transaction; or the PoolManager was paid by or paid the leader in it; or it changed a PositionManager position that the leader owns, or that the leader minted, moved or burned in the window. It finds that last case even when nothing of the leader's moves, by reading every liquidity change in the pair's pools. **What it cannot do:**

- tie to the leader a change made through another router or a contract, sent by someone else, that pays the leader only indirectly or not at all. If the leader's tokens move in that transaction the data counts as partial (never GO); if nothing of the leader's moves, it is not seen;
- search a hooked or unusual-fee pool of the pair that no transaction of the leader's in the window shows;
- see positions held through someone else's contract (such as a liquidity manager), or one that was not touched in the window;
- check **your destination chain.** It reads only the leader's chain, so whether the leader provides liquidity to your local pool is **not** checked.

It can also say NO-GO wrongly, for instance when a hook changes liquidity inside the leader's own swap, or when one bundled transaction holds both the leader's swap and someone else's liquidity change. It reads who owns a position as of now, so for an old window it can misjudge a position that has changed hands since.

### What can be mirrored

A leader transaction is **mirrorable** only if, counting just the tokens the watcher follows (your bases and tokens):

- the leader's wallet sends **exactly one** transfer of one token **directly to** the Uniswap v4 PoolManager and receives **exactly one** transfer of a different token **directly from** it;
- exactly one of the two is a configured base, the other a configured token.

A swap in a hooked pool on the leader's chain can be mirrored, but your hookless pool may price it differently. **What this means for exits matters most:** if the leader sells a token you hold by a route Mooch cannot see, or just moves it to another wallet, your vault keeps it. A mirrorable trade can still be skipped by the vault's bands, floors, caps or gas limit.

### The verdict

The tool applies these thresholds. The figure of 8 swaps comes from the project's selection rule and the 120 seconds from the coverage research; the share and trade-size thresholds are judgement calls. **It never says GO on partial data:** a window shorter than 7 days, a failed or skipped request, a transaction limit that cut the list short, or a pool it could not identify.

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
- its median trade is more than **1%** of the base side of the origin pool's active liquidity;
- it provides liquidity in a pool with a base asset, when no pairs were given;
- from data short of 7 days: it has fewer than 8 mirrorable swaps, or the bot pattern.

**GO** otherwise. GO means only that the coverage rule is met in that window. It does not say that the leader trades well, and one window does not predict the next.

### New tokens need the gas probe

**Before you allowlist a new token, run `tools/gas_probe.py --candidate <token>`** and allowlist it only if every case fits. The probe measures the token as it is at one block; an upgradeable token can get costlier later.

## The app and the docs

The app at [https://themooch.vercel.app/app/](https://themooch.vercel.app/app/) reads the vault, its watcher and the leader live from public RPCs, in the browser, with no server of ours in between. A browser wallet is optional and is loaded only when you connect. The docs at [https://themooch.vercel.app/docs/](https://themooch.vercel.app/docs/) are fifteen pages drawn from this README and from `docs/evidence/`, and say nothing these do not.

| Where | What it is for |
|---|---|
| `/app/` | Overview: the state of a pair at a glance |
| `/app/feed/` | Activity: what the vault did, from its events |
| `/app/positions/` | Positions: what the vault holds and what the leader's record says |
| `/app/vault/` | Vault: its limits and bands, and every owner action, each with a dry run that needs no wallet |
| `/app/watcher/` | Watcher: its reserve and runway, and every owner action |
| `/app/leader/` | Leader: the leader's swaps, joined to the watcher's and the vault's events, with the states "waiting", "reached Reactive", "followed", "skipped" and "no vault event" |
| `/app/setup/` | Setup wizard: deploy and bind your own watcher and vault |
| `/app/deployments/` | Deployments: the checks for a pair, read from the chains |
| `/app/start/` | Try it yourself: wallet, networks, faucets and costs |
| `/docs/` | Docs: Guide (introduction, quickstart, how it works, your switches, safety and risks, funding and costs, limits and bands, FAQ) and Developers (architecture, contract reference, deploy your own, verification and evidence, measured figures, testing, FAQ) |

## Deploy your own

The deploy script (`script/MoochDeploy.s.sol`) deploys and binds a pair and has a read-only `check()`. It does not create pools, and the vault starts disabled. Follow the order and variables in `.env.example`. [Tools](#tools) has `check()`, the gas probe and the leader coverage tool, and [Build and test](#build-and-test) has the commands.

The browser setup wizard at `/app/setup/` does the same without the script, from your own wallet, in seven steps: the market, the watcher on Reactive Lasna, the vault on Base Sepolia, the token, the permanent bind, warnings and funding, and switching mirroring on. Each step is simulated before you sign and is read back from the chain, and a refresh resumes from what the chain says. Before a deploy button turns on, your browser reads the demo vault's and watcher's deployment transactions and checks that each input starts with the creation bytecode the page carries (the same comparison as in [The source matches the deployed bytecode](#the-source-matches-the-deployed-bytecode)). It is not an audit. The wizard does not create or seed a pool, run leader coverage, mint tokens or deploy to mainnet, and it never holds a key.

## Tools

The gas probe and the coverage tool use only Python's standard library. None of the three tools sends a transaction or needs a key. Forge loads any `.env` file in the project folder by itself.

### Gas probe

```bash
python3 tools/gas_probe.py                          # the deployed test tokens
python3 tools/gas_probe.py --candidate 0xTOKEN      # also a new token (--candidate-fee, --candidate-spacing)
```

It pins a Base Sepolia block, reads the proxy's reserve from the live chain, and sends each case **through the real proxy on a fork** with the watcher's request as the transaction's gas limit (`--request`, default 800,000), so the vault receives what it would receive live. This method reproduced the gas that a live delivery gave the vault exactly. The vault in the probe is a new one built from this repository.

Six cases: first buy, later buy, 25 percent exit, full exit, full exit with one tiny third-party position on its path, and the same with four bases all holding the token and every exit feature on. On 2026-12-01 the demo token needed at most **424,511** (the first buy) and **405,785** for the worst exit, of about 612,700. WETH and USDC, tried as candidates in pools created on the fork, also fit. **Exit code 0: every case fits. 1: a case does not fit. 2: the probe could not complete, which is not a pass.** It does not check fee-on-transfer or rebasing behaviour, or the price impact of a buy.

### Leader coverage

```bash
python3 tools/leader_coverage.py --network unichain --leader 0xWALLET --base 0xBASE --token 0xTOKEN --days 7
python3 tools/leader_coverage.py --network unichain --leader 0xWALLET --days 7      # survey: never GO
python3 tools/leader_coverage.py --load saved.json                                  # offline, from --save
```

`--network` is `unichain` or `unichain-sepolia`; the window is `--hours`, `--days` or `--from-block` with `--to-block`. `--base` and `--token` repeat. It prints counts by kind of transaction, missed exits, liquidity operations, hooked pools, cadence, trade size against the origin pool, pairs never traded, and the verdict above. It judges the **shape** of each swap, not whether Mooch would have delivered or filled it, and sees only transactions that move the leader's ERC20 tokens or positions, plus the liquidity changes it searches for. Seven days is about 1,800 log queries on the public RPC, plus one or two for each liquidity change found. **Exit code 0 GO, 1 CAUTION, 2 NO-GO, 3 could not run.**

Checked on our own testnet leader, it found exactly the 32 swaps our records show for that window and classed all of them as mirrorable. Three of them are swaps that were deliberately missed during debt: shape is not delivery.

### `check()`

`check()` reads all three chains and prints **GO** or stops with the first **NO-GO** reason. It needs no key: give the deployer's public address as `DEPLOYER_ADDRESS`. For this deployment:

```bash
DEPLOYER_ADDRESS=0x4E913316596C819bb4b95F4432739bb63BDCe422 \
LEADER=0x17a8DC98599cE1f18183EE40215BA8927b7218Cb \
WATCHER=0x688565A4B5ED88b1999305Bdd3B47a290767575c \
VAULT=0xABa540C39e2F78eA4CA2c7dBa5A475099FDb4dc8 \
ORIGIN_CHAIN_ID=1301 DEST_CHAIN_ID=84532 REACTIVE_CHAIN_ID=5318007 TOKEN_DECIMALS=18 \
ORIGIN_POOL_MANAGER=0x00B036B58a818B1BC34d502D3fE730Db729e62AC \
ORIGIN_BASE=0x7Fa0E1eE620A88dE5b52c7D8c0f1C022D2D5b213 \
ORIGIN_TOKEN=0xe5dCdD46D3AbB8e79405eB356e62926fdb6a94B2 \
ORIGIN_POOL_FEE=3000 ORIGIN_POOL_TICK_SPACING=60 \
POOL_MANAGER=0x05E73354cFDd6745C338b50BcFDfA3Aa6fA03408 \
LOCAL_BASE=0x5E0D986Ea61693b394f16D2344F0d23bA25b697d \
LOCAL_TOKEN=0x7c0b807dCfA364b26AA9ADa1EAd6F048b2A1da03 \
LOCAL_POOL_FEE=3000 LOCAL_POOL_TICK_SPACING=1000 \
CALLBACK_PROXY=0x476F44b11F5C942c58f4c8E3d0300E5710743585 \
BASE_SEPOLIA_RPC=https://sepolia.base.org \
UNICHAIN_SEPOLIA_RPC=https://sepolia.unichain.org \
LASNA_RPC=https://lasna-rpc.rnk.dev/ \
forge script script/MoochDeploy.s.sol:Live --sig "check()" --ffi
```

It last returned `GO: bound and consistent across all three chains`. The first build is slow: about 13 minutes on our machine. The pools are public testnet pools, so a later NO-GO can simply mean that someone traded or changed one: for example a price gap above 1.5 percent. It also fails if the watcher holds less than 0.5 lREACT.

**It checks:** the binding and the owner on both sides; the leader, chain ids and callback gas; that the watcher follows exactly the declared bases and the token; every declared base, with every limit equal to the deploy defaults; the vault's own list of bases; that each local pool meets the containment, depth and fee rules; that each origin pool exists; and each pair of pools' price gap. **It does not check:** the bands, the on/off and exit-only switches, the vault's ETH and warnings, the watcher's warnings, pending owners, the version or the bytecode. A pool for a token that is neither watched nor declared cannot be listed from the vault's state (it cannot trade while the watcher does not follow the token); setting `VAULT_FROM_BLOCK` to the vault's deployment block, 65995444, makes `check()` search the logs for those too, which gets slower as the vault ages.

**More than one base.** The deploy script takes up to four (`ORIGIN_BASE_2` and `LOCAL_BASE_2` up to `_4`; see `.env.example`), which must share their decimals and the default limits. `check()` over four bases has been tested **locally only**, and the deploy steps themselves have **not** been run with more than one base. Rehearse on forks first.

## Build and test

The dependencies are git submodules, so after cloning run `git submodule update --init` (not `--recursive`) before `forge build`.

```bash
forge build
forge test                                      # fork tests are skipped unless their RPC variables are set
python3 -m unittest discover tools/tests        # offline
```

Foundry 1.9.0. The fork tests read `BASE_SEPOLIA_RPC` and `LASNA_RPC`; one older fork test file needs an RPC that still serves Base Sepolia block 65995054. Solc is chosen per file: the project compiles with 0.8.30, and v4-core's `PoolManager`, used by the tests, pins 0.8.26.

To deploy your own pair, follow the order and variables in `.env.example`. The script does not create pools, and the vault starts disabled.

## Live deployment

Deployed on 2026-12-01. The vault's pool was created then. The leader's pool already served an earlier pair of contracts, and its liquidity was replaced by a larger position that we own. After both steps the two pools had the same price and the same liquidity. The earlier pair of contracts was retired and emptied the same day.

| What | Chain | Address |
|---|---|---|
| **MoochWatcher** | Reactive Lasna (5318007) | `0x688565A4B5ED88b1999305Bdd3B47a290767575c` |
| **MoochVault** | Base Sepolia (84532) | `0xABa540C39e2F78eA4CA2c7dBa5A475099FDb4dc8` |
| Leader wallet | Unichain Sepolia (1301) | `0x17a8DC98599cE1f18183EE40215BA8927b7218Cb` |
| Owner of both contracts and of both pool positions | all | `0x4E913316596C819bb4b95F4432739bb63BDCe422` |
| Base and traded token on Unichain: SUB, SUA | Unichain Sepolia | `0x7Fa0E1eE620A88dE5b52c7D8c0f1C022D2D5b213`, `0xe5dCdD46D3AbB8e79405eB356e62926fdb6a94B2` |
| Base and traded token on Base: SBB, SBA | Base Sepolia | `0x5E0D986Ea61693b394f16D2344F0d23bA25b697d`, `0x7c0b807dCfA364b26AA9ADa1EAd6F048b2A1da03` |
| Uniswap v4 PoolManager | Unichain Sepolia, Base Sepolia | `0x00B036B58a818B1BC34d502D3fE730Db729e62AC`, `0x05E73354cFDd6745C338b50BcFDfA3Aa6fA03408` |
| Uniswap v4 PositionManager | Unichain Sepolia, Base Sepolia | `0xf969Aee60879C54bAAed9F3eD26147Db216Fd664`, `0x4B2C77d209D3405F41a037Ec6c77F7F5b8e2ca80` |
| Callback proxy | Base Sepolia | `0x476F44b11F5C942c58f4c8E3d0300E5710743585` |
| System contract | Reactive Lasna | `0x8888888888888888888888888888888888888888` |
| Router the demo leader swaps through | Unichain Sepolia | `0xf587f73dd937EA4C0f1A1baB7Cc804dA52464c7A` |

| Pool (both hookless, fee 0.3 percent) | Tick spacing | Pool id | Our position |
|---|---|---|---|
| Leader's pool, SUB/SUA on Unichain | 60 | `0xc39fd0d143c229075897b333560531f3c9d8b7619bf4c0975a43cc3d509e518a` | PositionManager NFT 8134, liquidity 4e18, full range |
| Vault's pool, SBB/SBA on Base | 1000 | `0xe5e4c34abeece89b1960fa9435e400d58beae59cec78c61595a85dbfc4e38ce8` | PositionManager NFT 34513, liquidity 4e18, full range |

**Vault settings** (the deploy defaults, per base, in the base's units): at most 0.01 per buy; 0.05 open exposure; 0.05 bought per rolling hour; no buy under 0.0001; buys halt after 0.01 of realized loss or 3 failed swaps in a row; buy tolerance 3 percent; exit tolerance 5 percent; both price bands 20 percent. **Watcher:** callback gas request 800,000.

### Verify it yourself

All of these only read. They need [Foundry](https://getfoundry.sh) and public RPC endpoints. Balances, switches and thresholds can change after publication; the values in the comments are those read on 2026-12-01, after the soak.

```bash
LASNA=https://lasna-rpc.rnk.dev/
BASE=https://sepolia.base.org
UNI=https://sepolia.unichain.org
WATCHER=0x688565A4B5ED88b1999305Bdd3B47a290767575c
VAULT=0xABa540C39e2F78eA4CA2c7dBa5A475099FDb4dc8
SUB=0x7Fa0E1eE620A88dE5b52c7D8c0f1C022D2D5b213
SUA=0xe5dCdD46D3AbB8e79405eB356e62926fdb6a94B2
SBB=0x5E0D986Ea61693b394f16D2344F0d23bA25b697d
SBA=0x7c0b807dCfA364b26AA9ADa1EAd6F048b2A1da03

# the two contracts are bound to each other, and follow the same leader
cast call $WATCHER "vault()(address)" --rpc-url $LASNA                    # the vault
cast call $VAULT "_CALLBACK_SENDER()(address)" --rpc-url $BASE            # the watcher
cast call $WATCHER "LEADER()(address)" --rpc-url $LASNA
cast call $VAULT "LEADER()(address)" --rpc-url $BASE
cast call $WATCHER "watchedTokens()(address[])" --rpc-url $LASNA          # SUB and SUA
cast call $WATCHER "CALLBACK_GAS_LIMIT()(uint64)" --rpc-url $LASNA        # 800000

# the watcher: reserve, warnings, debt
cast balance $WATCHER --ether --rpc-url $LASNA                            # 3.0277
cast call $WATCHER "reserveLowThreshold()(uint96)" --rpc-url $LASNA       # 1e18
cast call $WATCHER "reserveCriticalThreshold()(uint96)" --rpc-url $LASNA  # 4e17
cast call 0x8888888888888888888888888888888888888888 "debt(address)(uint256)" $WATCHER --rpc-url $LASNA   # 0

# the vault: switches, pool, limits, bands, ETH warning, debt
cast call $VAULT "enabled()(bool)" --rpc-url $BASE                        # true
cast call $VAULT "exitOnly()(bool)" --rpc-url $BASE                       # false
cast call $VAULT "pools(address,address)(uint24,int24,bool)" $SUA $SUB --rpc-url $BASE    # 3000, 1000, true
cast call $VAULT "limits(address)(uint16,uint16,uint32,uint16,uint16,uint16,uint256,uint256,uint256,uint256,uint256,uint256)" $SUB --rpc-url $BASE
cast call $VAULT "refBandBps(address)(uint16)" $SUB --rpc-url $BASE       # 2000
cast call $VAULT "exitBandBps(address)(uint16)" $SUB --rpc-url $BASE      # 2000
cast call $VAULT "ethLowThreshold()(uint128)" --rpc-url $BASE             # 2e14
cast call 0x476F44b11F5C942c58f4c8E3d0300E5710743585 "debt(address)(uint256)" $VAULT --rpc-url $BASE      # 0

# the pools: the ids are the hashes of the pool keys, and our positions hold the stated liquidity
cast keccak $(cast abi-encode "f(address,address,uint24,int24,address)" $SBB $SBA 3000 1000 0x0000000000000000000000000000000000000000)
cast keccak $(cast abi-encode "f(address,address,uint24,int24,address)" $SUB $SUA 3000 60 0x0000000000000000000000000000000000000000)
cast call 0x4B2C77d209D3405F41a037Ec6c77F7F5b8e2ca80 "getPositionLiquidity(uint256)(uint128)" 34513 --rpc-url $BASE   # 4e18
cast call 0xf969Aee60879C54bAAed9F3eD26147Db216Fd664 "getPositionLiquidity(uint256)(uint128)" 8134 --rpc-url $UNI     # 4e18
```

**Follow one mirrored trade.** The vault's `Mirrored` event carries the hash of the leader's Unichain transaction:

```bash
cast receipt 0x3a95d1451a6e60924bf14854e647a8d25fbfe2bb49519e471bf2de7a5e49783b --rpc-url https://sepolia.base.org
cast receipt 0x598b58191b66fd57cd2050994708e764127c708f43da32c4b08e75a3d4dd0c7c --rpc-url https://sepolia.unichain.org
```

In the first receipt, the second topic of the vault's `Mirrored` log is the second hash. The public Base RPC limits `eth_getLogs` to 200 blocks per query.

**Run the whole readiness check** with `check()`, which needs no key; see Tools.

### The source matches the deployed bytecode

A clean build of `src/` reproduces both deployed contracts: each deployment transaction's input is byte for byte the local creation bytecode followed by the constructor arguments, and the code on chain equals the local runtime code with the immutable values filled in (checked on 2026-12-01). Build settings: solc 0.8.30, optimizer with 200 runs, via IR, EVM version cancun, `bytecode_hash = "none"`. **Both contracts are verified on block explorers.** MoochVault: [Sourcify](https://sourcify.dev/#/lookup/0xABa540C39e2F78eA4CA2c7dBa5A475099FDb4dc8) and [Blockscout on Base Sepolia](https://base-sepolia.blockscout.com/address/0xABa540C39e2F78eA4CA2c7dBa5A475099FDb4dc8?tab=contract). MoochWatcher: [Sourcify](https://sourcify.dev/#/lookup/0x688565A4B5ED88b1999305Bdd3B47a290767575c) and [Reactscan](https://lasna.reactscan.net/address/0x688565A4B5ED88b1999305Bdd3B47a290767575c), which shows "Contract Source Code Verified (Exact Match)". The Sourcify results are a partial match, not an exact one, because `bytecode_hash` is "none" (no metadata hash is embedded in the build).

To check the creation bytecode yourself (needs `jq`; the first build is slow, about 13 minutes on our machine):

```bash
forge build
LOCAL=$(jq -r .bytecode.object out/MoochVault.sol/MoochVault.json)
SENT=$(cast tx 0x7e3bd9a284d62cc5fadb9a41b8c0890def264affe08330ce3bbfdb3afd77f50a input --rpc-url https://sepolia.base.org)
[[ "$SENT" == "$LOCAL"* ]] && echo "vault: match"

LOCAL=$(jq -r .bytecode.object out/MoochWatcher.sol/MoochWatcher.json)
SENT=$(cast tx 0x201b2c862a877675555b048b2569e487bcfee9bbe3e2100f8efcbab0888474a9 input --rpc-url https://lasna-rpc.rnk.dev/)
[[ "$SENT" == "$LOCAL"* ]] && echo "watcher: match"
```

**Stale gas comments in `src/`, left on purpose.** Comments in `MoochWatcher.sol` and `MoochVault.sol` still give old callback-gas figures (670,000 and 520,000 delivered, and the watcher's 650,000 minimum as if it were enough). **They are deliberately not edited:** apart from line 1 of each file, `src/` stays byte-identical to the source of the deployed contracts. On 2026-12-05 the SPDX identifier on line 1 changed from `UNLICENSED` to `MIT`. The compiled bytecode is unchanged, and was re-proven byte for byte. NatSpec is part of the compiler's metadata, so editing a comment changes the metadata. It would **not** change the bytecode, because no metadata hash is embedded in this build. So the chain cannot show that the comments are unchanged; only leaving the files alone keeps them so. The figures in this file are the correct ones.

## Evidence

The proofs and the soak ran on 2026-12-01 against the deployment above. Curated copies of the records are in [docs/evidence/](docs/evidence/README.md), with [one buy and one exit traced across all three chains](docs/evidence/full-loop.md). The transaction hashes can be checked on chain.

### The ten live proofs

Each proof's expected result was written down before its first transaction. All ten passed. A separate read-only checking program then rebuilt the results from the chains: 50 checks, none failed. It is the project's own check of its own run, **not an audit.**

| # | Proof | Observed | A transaction to look at |
|---|---|---|---|
| 1 | Enable the vault | Enabled; nothing else changed | Base `0x5cf0d304208b06490a6c0d8e096bbee7f11559cdf1ffd58a20d8f86e18532ae3` |
| 2 | Buy is mirrored | Spent 0.004 SBB and received exactly the leader's amount (the pools were at the same price) | Base `0x3a95d1451a6e60924bf14854e647a8d25fbfe2bb49519e471bf2de7a5e49783b` |
| 3 | Partial exit | Leader sold 40 percent; the vault sold the same fraction of its holding | Base `0xaff5c3e9f41cf7b6a1aa4e8febf00f95b92c283522c846de7b4498e7c2caf760` |
| 4 | Full exit | Vault flat, to the wei | Base `0x089250c9a0dfc15f979991b4c722a65e47220c8fbe6598fea3ccbe235fb58dcc` |
| 5 | Someone else trades the leader's pool | Reserve unchanged to the wei; no reaction, no event | Unichain `0x4d169861aa1968ca64c2048c5a3ae74f70f75f17baa8838af770d2b5ae51063f` |
| 6 | Classify first | With the vault's pool pushed 35 percent away: `Skipped(RatioOutOfBand)`, tracked position unchanged | Base `0x684c692912d7ca9bbfa2e8dd811e55e038bf0797fd0f8c7070b3a16921f6ebed` |
| 7 | Exit-only | The buy was skipped but tracked; the sale still exited in proportion | Base `0xbe22a00f489f396234675d6ea549281e73e40a7138129e11a8c6314787943222` |
| 8 | Reserve warning | `ReserveLow` fired once, in the transaction that raised the threshold, did not repeat at the next swap, and re-armed | Lasna `0x4b13623a6e04e21d7485ae2fdf083f410c28d7798c06c525ab955cd2159bf28e` |
| 9 | Watcher debt and `coverDebt` | One reaction left a debt of 0.022994 lREACT. Two swaps were **never delivered.** After `coverDebt` and a top-up, the next swap was mirrored | Lasna `0xa544ecde3fc6487c6fb851f8cf33c9b5f0ebc3ed3e9b475a1f24ac0495a1ed12` |
| 10 | Vault debt and `coverDebt` | A buy delivered to a vault with no ETH left it in debt. The next swap was **never delivered,** though the watcher paid for it. `coverDebt` and funding restored service | Base `0xd7c47ad5cf1a52cbbfa6c4351c8c3ae3009c8ab0de9254f5ae5c504add6dd135` |

**Two pass rules were changed during the run,** after proof 6 and before proof 7, without stopping to ask first. No check had failed. The rule for what a mirrored buy must receive was corrected to allow for a price gap between the two pools (the old rule assumed there was none). The rule for judging that reactions stop during debt was made looser, which in hindsight was not needed. No proof run before the change would have failed the old rules. Two later buys would have failed the old buy rule.

### The soak

One scripted run of about 80 minutes, 40 of them spent waiting for the hourly buy window to end. It stops at the first result that is not as declared.

- **25 of 25 leader swaps met every rule.** They included buys, proportional sells and a full exit, buys cut down by the per-trade cap and by the room left under the exposure cap, and the skips `BelowMinBuy`, `ExposureExceeded`, `WindowCapExceeded` and `InsufficientInventory`.
- **3 of 3 swaps by someone else** left the watcher's reserve unchanged to the wei.
- **Both warnings fired once during operation:** `ReserveLow` from a reaction, and `EthLow` from a delivery. In both cases the threshold had first been set just under the balance.
- The vault ended flat. The driver moved the Base pool back into line once, at the end.

### Reorg observations

About ten minutes after each soak swap, the leader's transaction was read again on Unichain Sepolia. In **25 of 25** it was intact: same block height, successful, same amounts. In **6 of 25** the hash of that block had changed since the first read. In the soak of the earlier deployment (older contracts, other pools), 22 of 22 were intact and 14 had a changed block hash. We saw no leader swap reorganized away. That says nothing about whether it can happen. Our inference, not confirmed, is that these hash changes come from preconfirmed blocks being replaced by the sealed block at the same height.

### What this evidence does not show

- Not exercised live: partial fills and the carried amount, `ExitResidual`, the price-guard and capacity skips, the exit band, a crafted fake swap, a second base, an ownership transfer, simultaneous bursts, and long unattended running.
- The three swaps missed during debt were all **buys.** A missed sale was not tested live.
- All of it is on testnet, with our pools, at light load.

## Testing and review

### Tests

| What | Result on the current tree |
|---|---|
| Foundry suite, fork tests included | **556 passed, 0 failed, 3 skipped** (the 3 are the gas probe's, which run only through the tool) |
| Python tool tests | **57 passed** |

The suite includes unit and integration tests against a real Uniswap v4 PoolManager, crafted adversarial transactions (netted liquidity operations, donations, hostile hooks) run both locally and on a Base Sepolia fork, and fork tests with the deployed test tokens. The fork tests use public RPC endpoints, and most read the latest block, so they can fail for network reasons: the first full run of the final tree had 2 failures, both after the public RPC reset the connection; the second run, with nothing changed, was green. Some older fork tests still hand the vault 520,000 gas as the least it receives, which is more than a 650,000 request really delivers.

**Invariants.** One stateful invariant test checks six properties of the vault against a real PoolManager after random sequences of 16 kinds of action: inventory never exceeds the token balance; tokens leave only to the owner, to the pool in a swap, or as callback gas; the tracked position follows the stated rules; no leader transaction is mirrored twice; cost accounting stays consistent; only the authorized path changes anything. **640 runs of depth 500, 320,000 calls, no reverts, no breach.** Eight bugs planted on purpose in a copy were all caught. It does not cover the watcher, the caps, ownership transfer, unusual tokens or hooked pools, and no symbolic checks were done. A bounded random search is evidence, not proof. Building it led to finding, by reading the code, one gap that was then fixed by classifying first.

**Mutation runs.** At each pass, hand-written mutants of **the lines that pass changed** were run against selected tests, mostly without the fork and invariant tests. This is not mutation testing of the whole code.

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

The deploy-script work after the deployment and the tools were not mutation tested.

### Review

**The code is not audited. It was reviewed internally.**

- **Adversarial reviews** of the watcher, the vault, the legs-only design and its crafted gate, taking an attacker's view. Among other things they found that the exit tolerance does not bound a sandwich, that reorgs are an open risk, and that a leader's own liquidity operations can fake a swap.
- **Three later review passes** before the deployment:

| Review pass | Main findings | What happened |
|---|---|---|
| Batch review of the new vault and watcher features | High: a large exit could sell nothing and strand the holding. Medium: a token-for-token sale did not lower the position | Both changed: partial exits, position tracking. Lower findings documented above |
| Review of that fix pass | High: a few extra ticks could make exits run out of gas | The containment rules, later enforced on-chain |
| Final check before the deployment | No High or Critical. Medium: with 8 bases a whole callback could revert. Medium: added liquidity can make a carried amount be dropped. Two Low in the deploy script | Bases capped at 4. The dropped carry was kept and documented. Script fixed |

**No review pass covered:** the last contract change before deployment (the cap of 4 bases) and the script fixes made with it; the operations scripts; the programs that ran the redeploy, the proofs, the checks on them and the soak; and anything built after the deployment, including these tools. The reviews showed several earlier claims made during the build to be wrong, mostly because the tests behind them could not fail.

## Roadmap

**None of this is built.**

- **Mainnet.** A mainnet version is planned.
- **Bounded tick crossing, first,** because it would lift the v1 pool restriction. Bound how many initialized ticks one sale may cross, inside the swap, so that an exit always sells something and its gas is bounded on any pool. It does not fit the current vault: prototypes added 1,801 to 2,310 bytes, and the vault is 460 bytes under the contract size limit. It needs a separate linked contract or a restructured vault, and its own review.
- **Fan-out.** One watcher per leader, vaults that register themselves through an event on their own chain, on several destination chains. It rewrites how a vault trusts a watcher. The open question is who pays the shared watcher's lREACT; leader sponsorship is the candidate. Today's one-to-one pair is the building block.
- **Leader-goes-dark switch, using Reactive's Cron events.** After a long silence, move the vault to exit-only. Off by default, because a leader who is holding is not gone. First needs a measurement that cron subscriptions work and what they cost. Selling automatically would come later, if at all.
- **Stale-signal guard.** Skip a buy whose callback arrives too long after the watcher saw the swap. It depends on whether the watcher's timestamp can be trusted, and changes the callback, so it needs a new deployment.
- **Copy ratio.** Scale every buy to a fraction of the leader's size before the caps.
- **Owner unwind.** An owner-only sale of one holding on the vault's pool with the owner's own minimum price, for a position that no later leader sale will clear. Deferred, because it adds a new way for a funds contract to trade.
- **On-chain leader track record.** A separate reactive contract that computes a leader's realized result from the same two transfers, without touching the vault.

## Layout

`src/MoochVault.sol` `src/MoochWatcher.sol` `src/interfaces/` `src/libs/` `script/MoochDeploy.s.sol` `script/Mooch*Ops.s.sol` `test/` `test/probe/` `tools/` `lib/` `docs/evidence/` `docs/assets/` `web/`

<details>
<summary>What each path holds</summary>

```
src/MoochVault.sol            the follower's vault (Base), a Reactive callback target
src/MoochWatcher.sol          the reactive contract (Lasna): detection, callback request, warnings, owner controls
src/interfaces/               the shared callback interface and a minimal ERC20 interface
src/libs/                     exact-input v4 swap; ERC20 transfer that tolerates tokens returning nothing
script/MoochDeploy.s.sol      deploy, bind, align and check()
script/Mooch*Ops.s.sol        the single transactions used for the redeploy, the live proofs and the soak
test/                         unit, integration, invariant and fork tests
test/probe/                   the gas probe's measurements (run through tools/gas_probe.py)
tools/                        gas_probe.py, leader_coverage.py, vault_tokens.py (used by check()), and their tests
lib/                          dependencies, as git submodules pinned to exact commits
web/                          the site: the landing page, the app at /app and the docs at /docs (Next.js, static export)
docs/evidence/                the records behind what this project says about itself
docs/assets/                  the banner and the brand files
```

</details>

## Dependencies and license

Git submodules under `lib/`, each pinned to an exact commit (the forge-std tag `v1.17.0` is commit `f3dae6e6ee381f25eb6a246f7da9b85c91a68219`). After cloning, run `git submodule update --init`, **not** `--recursive`: the nested submodules are not needed.

| Library | Repository | Version |
|---|---|---|
| reactive-lib-omni | https://github.com/Reactive-Network/reactive-lib-omni | commit `3ade0dcf1d27e67e5783ef807e73a1b9e0c0cce8` |
| v4-core | https://github.com/Uniswap/v4-core | commit `bea7f6d1c11cd5dc4f0d5151ffa37a1c239feee6` |
| forge-std | https://github.com/foundry-rs/forge-std | tag `v1.17.0` |
| solmate (`src/auth/Owned.sol` only, used by the tests through v4-core) | https://github.com/transmissions11/solmate | commit `89365b880c4f3c786bdd453d4b8e8fe410344a69` |

v4-core carries mixed licenses (BUSL-1.1 for core contracts, MIT for most interfaces and libraries); see `lib/v4-core/licenses/`. `src/` imports only interfaces and libraries from it. The project's own code is licensed under MIT (see `LICENSE`); the dependencies keep their own licenses and are not covered by it.
