---
title: Introduction
summary: A vault that copies a stranger's swaps, on testnet, with nobody in the middle. Here is what that means, and the list of things it does not mean.
group: guide
order: 1
github: README.md
related: quickstart,how-it-works,safety-and-risks
---

Mooch is cross-chain copy trading with no operator. A leader trades on Unichain, and your own vault on Base follows. No bot, keeper, relayer or server run by you or by us sits between the two: a reactive contract on the Reactive network sees the leader's trade and asks the network to call your vault.

:::warning
**Testnet only, not audited.** The code was reviewed internally, which is not the same thing, and these pages will remind you. The tokens are mocks, the pools are test pools that we made, and the leader is a wallet we drive with a script. The live evidence is ten proofs and one soak of 25 leader swaps. Those are counts, not a reliability claim.
:::

## Mooch in five steps

1. **A leader swaps.** A wallet you chose trades one token for another on Unichain Sepolia, through Uniswap v4.
2. **A watcher notices.** A contract on Reactive Lasna subscribes to that wallet's two transfers with the Uniswap v4 PoolManager. When it has seen both halves of a swap, it asks the network for a callback.
3. **The network calls your vault.** The callback arrives on Base Sepolia through the Reactive callback proxy. The vault accepts it only from that proxy and only for that watcher.
4. **Your vault decides.** It works out what the leader's fill means for its record of the leader's position, applies your switches and limits, and either trades on its own pool or emits `Skipped` with a reason.
5. **You keep the keys.** The funds sit in a vault only you can withdraw from, and a withdrawal always pays the owner.

## What you get

The vault follows the leader's direction and proportions on your chain, at your chain's prices. It does not copy the leader's fills. The leader trades in another market on another chain, so your entry and exit prices will differ.

- **Buys** spend what the leader spent, in the base asset, cut down by your limits.
- **Sells** are proportional: if the leader sells a quarter of the position the vault has been told about, the vault asks to sell a quarter of what it holds. Sells are not capped.
- **Exits are not certain to complete.** Read [Safety and risks](/docs/safety-and-risks/) before you rely on one.

In the two runs on the current deployment, the vault's event came **1 second after the leader's swap in 35 of 36 delivered callbacks, and 2 seconds in one** (difference of block timestamps, which have one-second resolution; testnet, light load). [[Measured figures|README.md#measured-figures]]

## Where to go next

New here: the [Quickstart](/docs/quickstart/) gets you a wallet and a pair. Suspicious here (the correct attitude): [Safety and risks](/docs/safety-and-risks/) is the page we would read first. Building on it: [Architecture](/docs/architecture/).
