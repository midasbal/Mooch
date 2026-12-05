---
title: Safety and risks
summary: What the vault will not do, what you must trust, and the list of ways this can still go wrong. We wrote the list ourselves, which seemed fairer than waiting for you to find it.
group: guide
order: 5
mark: risks
github: README.md
related: your-switches,limits-and-bands,faq
---

The limits bound **buys.** Exits are not capped or rate limited, so that a limit never keeps you in a position. What bounds an exit is what you hold and the checks below.

## What you must trust

The Reactive network (if it stops delivering, mirroring stops and you can still withdraw), the callback proxy, and the two contracts. The code is not audited. It was reviewed internally, and that review did not cover everything: [Testing](/docs/testing/) lists what it left out.

## What the vault does not do

- **It does not copy the leader's fills.** Your prices will differ from the leader's.
- **It does not complete every exit.** An exit can fill in part, or not at all. What is left waits for the leader's next sale into the same base, if one comes.
- **It does not protect an exit against a sandwich.** The exit tolerance is measured against your pool at the moment of the sale, not against the leader's price. Someone who moves your pool just before an exit can make you sell at a worse price: the 5 percent tolerance does not bound a sandwich.
- **It does not follow native ETH, Uniswap v2 or v3, or routes through a router.** If the leader sells a token you hold for native ETH, the vault keeps it.
- **It does not queue swaps missed during debt.** If either contract owes a debt, it stops being served. Live, three buys were never delivered, all in the two deliberate debt proofs (one caused the watcher's debt, two were made while a contract was in debt), and they stayed undelivered after the debts were paid.
- **It does not verify that an exchange was a swap.** A leader's own liquidity operation that nets to exactly one token out and another in looks the same. Only the leader can produce this, which is why the choice of leader matters.

:::warning
**Reorgs are an open risk.** The watcher acts on blocks that can still change. If a leader swap is reorganized away after the vault has mirrored it, the vault keeps a trade that never happened on the leader's side. Per-trade and exposure caps bound the size of such a buy. They do not remove the risk.
:::

## Classify first

Before any switch or limit, the vault decides what the leader's fill means for its record of the leader's position. Sells are sized from that record.

| Leader fill | Tracked position |
|---|---|
| Buy in a configured pool, within the buy band | rises, even if the vault then does not trade (frozen, exit-only, a latch, a cap, no funds) |
| Buy outside the band | unchanged, and `Skipped(RatioOutOfBand)` |
| Buy with no configured pool, or one that cannot be judged | unchanged |
| Any attributable sale, in or out of band | falls, not below zero |
| One token swapped for another | the token sold falls, and the token received is not tracked |

## The record of the leader's position can be wrong

- **Holdings the leader already had are not tracked.** A sale from them is measured against the smaller tracked position, so a small sale can be a full exit for you.
- **With a tracked position of zero, any leader sale of the token, however small, asks for your whole holding.**
- **The position can be too high,** which makes your exits too small. Causes include fake buys within the band, sales the watcher cannot see, and sales that are lost (a paused watcher, either contract in debt, a callback that reverts or runs short of gas). After any outage, compare your holdings with the leader's.
- **It can be too low,** if someone pushes your pool outside the buy band just before a callback.

## Warnings are only events

The reserve warning and the ETH warning are events. Nobody is told unless you watch for them. Balances are checked only when a contract is called, so a contract already in debt may get no call that could warn you.

## Choosing a leader

Do not follow a wallet that adds or removes liquidity in a pool of any configured pair: a leader who also provides liquidity to your pool can move it around your buys and sells and collect your fees. The coverage tool in the repository answers GO, CAUTION or NO-GO, and it never says GO on partial data. [[Choosing a leader|README.md#choosing-a-leader]]
