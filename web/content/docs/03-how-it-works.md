---
title: How it works
summary: One swap, three chains, no server. The loop in plain words, including the parts where it quietly does nothing.
group: guide
order: 3
mark: works
github: README.md
related: your-switches,limits-and-bands,architecture
---

## The cast

| Piece | Where | What it does |
|---|---|---|
| The watcher | Reactive Lasna | A contract that subscribes to the leader's token transfers on Unichain, recognises a swap and requests a callback. It pays for its own work from its lREACT balance, called its reserve. |
| The Reactive network and callback proxy | Lasna to Base | Runs the watcher when a subscribed log appears, and delivers the callback to Base through the proxy. |
| Your vault | Base Sepolia | Holds your funds and your limits. It accepts callbacks only from that proxy and only for that watcher, handles each leader transaction once, and trades on a Uniswap v4 pool. It pays callback fees from its own ETH. |

No off-chain infrastructure is in the operating path. The scripts in the repository deploy, check and measure, and none of them has to run for a trade to be mirrored. Three things are still your job, by hand: keeping the watcher and the vault funded, watching their warnings, and checking that your pool stays deep enough.

## What counts as a swap

The watcher reads only the leader's own two transfers with the Uniswap v4 PoolManager: tokens going from the leader to the PoolManager, and tokens coming back. It does not subscribe to any pool's `Swap` log.

> Mooch mirrors a leader's net exchange of one followed token for another against the Uniswap v4 PoolManager within a single transaction.

Two consequences, one comforting and one not.

- **Comforting:** nothing a stranger does outside the leader's own transactions can cause a mirror. A gift, dust or trading on the same pool matches no subscription. Someone else's swap on the leader's pool cost the watcher nothing in four live tries: its balance did not change by one wei.
- **Not comforting:** a route through a router or custody contract, a native ETH leg, and any venue other than Uniswap v4 are skipped silently, with no event. If the leader sells a token you hold by a route Mooch cannot see, your vault keeps it.

## What the vault does with the callback

1. **Classifies first.** Before any switch or limit, it decides what the leader's fill means for its record of the leader's position, and updates that record.
2. **Applies your switches and limits.**
3. **Trades on its own hookless pool, or emits `Skipped` with a reason.** Every callback the vault processes ends in `Mirrored` or `Skipped`. A swap that never reaches the vault leaves no event there.

That last sentence is the one to remember. A missing event is a different thing from a skip, and the [Leader page of the app](/app/leader/) shows the difference as a timeline.

## Buys and sells

A buy spends what the leader spent, cut down by your limits, and goes through only if it returns at least the leader's own fill ratio less a tolerance. Someone on your chain cannot move that reference, because it comes from the leader's chain. A sell is proportional to what the leader sold of the position the vault has been told about.

The vault's record of the leader's position can be wrong, and the [safety page](/docs/safety-and-risks/) says how. It is the one piece of bookkeeping you should not take on faith.
