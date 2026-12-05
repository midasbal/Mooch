---
title: Architecture
summary: Two contracts, one proxy, three chains and a deliberately narrow idea of what a swap is.
group: dev
order: 9
mark: Architecture
github: README.md
related: contract-reference,deploy-your-own,verification-and-evidence
---

## The pieces

| Piece | Chain | Role |
|---|---|---|
| `MoochWatcher` | Reactive Lasna | A reactive contract. Subscribes to the leader's token transfers on Unichain, recognises a swap, requests a callback, pays for its own execution from its balance (the reserve). |
| Reactive network and callback proxy | Lasna to Base | Runs the watcher when a subscribed log appears, and delivers the callback to Base through the callback proxy. |
| `MoochVault` | Base Sepolia | Funds and limits. Accepts callbacks only from the proxy and only for its watcher (`_CALLBACK_SENDER`, immutable), handles each leader transaction once, trades on a Uniswap v4 pool, pays callback fees from its own ETH. |

The scripts in the repository deploy, check and measure. None of them has to run for a trade to be mirrored.

## Legs-only detection

For every token it follows, the watcher makes two subscriptions: transfers from the leader to the PoolManager, and from the PoolManager to the leader. It does not subscribe to any pool's `Swap` log.

> Mooch mirrors a leader's net exchange of one followed token for another against the Uniswap v4 PoolManager within a single transaction: the leader's wallet sent exactly one token directly to the PoolManager and received exactly one different token directly from it. The amounts are what the leader actually paid and received, after fees. Multi-hop v4 routes are included, because the PoolManager nets the middle tokens to zero.

What follows from that:

- Nothing a stranger does outside the leader's own transactions can cause a mirror. A transfer between the leader and anyone but the PoolManager matches no subscription.
- More than one followed transfer on a side, seen before the pair is complete, makes the transaction ambiguous and nothing is mirrored. A transfer that arrives after the first complete pair is ignored, so a size can be understated.
- It does **not** verify that the exchange was a swap. A leader's own liquidity operation that nets to one token out and another in looks the same. In research on Unichain mainnet, none of 149 liquidity, donation and other non-swap PoolManager transactions formed such a pair.
- A hostile hook on the leader's pool can mis-join the two transfers by sending the leader a gift during the swap. The vault's price band rejects an absurd amount. A fake amount near the market price passes.
- It assumes the logs of one transaction arrive in order, and that the leader is not crafting transactions to deceive its followers.
- A route through a router, custody contract or adapter, a native ETH leg and any venue other than Uniswap v4 are skipped silently, with no event.

## Classify first

The vault decides what a fill means for its record of the leader's position before it looks at any switch or limit. A buy within the band raises the tracked position even if the vault then does not trade. A sale lowers it, in or out of band, down to zero. This is what keeps exits proportional when buys were skipped. The table is on [Safety and risks](/docs/safety-and-risks/).

## The callback and its gas

A mirrored trade runs inside the gas of the callback. The vault receives much less than the watcher requests, because the request is the gas limit of the whole delivery transaction: its base cost (about 25,300), the proxy's own work before the call (about 32,000) and the proxy's reserve (130,000, read from the proxy; its owner can change it) all come out first.

| The watcher requests | The vault receives |
|---|---|
| 800,000 (the deployment) | about 612,700 (replays of live deliveries) |
| 650,000 (the watcher contract's minimum) | about 465,000 (gas probe) |

The watcher's 650,000 minimum is too permissive. The deploy script refuses any request below 800,000. The contract itself still accepts 650,000 to 900,000, so a watcher deployed another way is not protected. The vault keeps 200,000 of what it receives for its own bookkeeping.

## Exits in the vault

An exit asks to sell what is still owed plus the leader's fraction of the rest, carries a price limit from the pool's price just before the swap, may retry once with a stricter limit, and carries what it could not sell (`exitBacklog`) until the leader next sells that token into the same base. After `CapacityExceeded` nothing is carried. When the tracked position reaches zero and the vault still holds the token, it emits `ExitResidual`.

## Delivery, finality and order

Reactive documents no delivery or ordering promise for the logs it passes on. The watcher's logic does not depend on the order of separate transactions, and it ignores an exact repeat of a log. Reactive also documents no finality rule for the chain it watches. Measurements show the callback landing about a second after the leader's block, so the watcher acts on blocks that can still change. That is open.

## Owners

Ownership of each contract moves in two steps. The vault owner and the watcher owner are separate accounts in principle, and the app flags it when they differ.
