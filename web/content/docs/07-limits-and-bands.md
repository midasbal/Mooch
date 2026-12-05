---
title: Limits and bands
summary: Buys are capped six ways. Exits are not capped at all, on purpose, which is the part people argue about.
group: guide
order: 7
mark: bands
github: README.md
related: safety-and-risks,your-switches,contract-reference
---

The limits bound buys. A limit never keeps you in a position, so exits are not capped. What bounds an exit is what you hold, the exit band and the exit tolerance.

## The deploy defaults

Per base, in the base's units. The owner can change all of them on the [Vault page](/app/vault/).

| Limit | Default |
|---|---|
| Per buy | at most 0.01 |
| Open exposure | 0.05 |
| Bought per rolling hour | 0.05 |
| Smallest buy | no buy under 0.0001 |
| Realized loss | buys halt after 0.01 |
| Failed swaps | buys halt after 3 in a row |
| Buy tolerance | 3 percent |
| Exit tolerance | 5 percent |
| Both price bands | 20 percent |

[[Vault settings|README.md#live-deployment]]

## The two bands

- **Buy band** (20 percent by default, per base, at most 50 percent, 0 switches it off): the leader's implied price for the whole fill must be within this distance of your pool's current price.
- **Exit band** (20 percent by default; 0, or 10 to 50 percent): an exit is refused if the leader's implied price differs from your pool's current price by more than that.
- **A buy must clear two floors:** the leader's own fill ratio less your buy tolerance, and a fixed floor 25 percent under what your pool's current price implies. A buy is all or nothing.

The bands are backstops against fake or badly priced fills. A fake fill near the market price passes them.

## Why exits are not capped

A cap on exits would be a cap on getting out, and a vault that cannot leave a position the leader has left is a worse vault. So an exit asks to sell what is still owed from earlier exits, plus the leader's fraction of the rest.

The swap carries a price limit taken from your pool's price just before it, so that the average price is no worse than your exit tolerance. It sells what fits. With uneven liquidity it can retry once with a stricter limit, so asking for more can sell less. What could not be sold is carried and asked for again only when the leader next sells that token into the same base.

:::note
The tolerances are at most 5 percent, whatever the owner types. An exit tolerance at or below the pool's total swap fee means no exit can fill.
:::

## Rules the contract enforces for you

The vault refuses pools and settings outside these, and nothing can switch the rules off after deployment.

| Rule | Value |
|---|---|
| Pool tick spacing | at least 1,000 |
| Pool fee | at least 0.119 percent |
| Slippage: exit, buy and per-token | at most 5 percent |
| Base assets over the vault's life, removed ones included | at most 4 |

With these, one exit attempt crosses at most one initialized tick, whatever the liquidity or the price. That is why ordinary pools (tick spacing 1, 10, 60 or 200) cannot be used in v1: a swap pays gas for every initialized tick it crosses, and in a review a few extra liquidity boundaries made a large exit run out of gas and sell nothing.

## Keep the loss limit above zero

A leader who also provides liquidity in your pool can otherwise cycle the vault through trades and collect its fees. A very large per-trade cap, used to switch the cap off, makes every banded buy untracked and skipped. Every cap is per base: with two bases, the vault can hold twice one exposure cap.
