---
title: Funding and costs
summary: Two tanks, one debt, and the arithmetic of how long they last. Nobody tops them up for you, which is also the feature.
group: guide
order: 6
mark: costs
github: README.md
related: quickstart,your-switches,faq
---

Two balances keep a pair running, and nothing refills them for you.

| Tank | Where | What it pays for |
|---|---|---|
| The watcher's reserve (lREACT) | Reactive Lasna | The watcher's own reactions to the leader's swaps |
| The vault's ETH | Base Sepolia | The callback fee for each delivery from Reactive |

## What a swap costs

- **Watcher: 0.0389 lREACT per leader swap.** In the soak of 25 swaps the mean was 0.038894 and the range 0.038872 to 0.039354. Two reactions per swap, about 190,000 and 119,000 gas, at Lasna's gas price of about 100 gwei. The cost moves with that price. [[Measured figures|README.md#measured-figures]]
- **A swap by someone else on the leader's pool costs the watcher nothing.** The reserve was unchanged to the wei, 4 of 4.
- **Vault: 0.93 to 2.38 µETH per delivery in the soak,** at testnet prices. Skips are the cheaper ones.
- **At the measured cost, 4 lREACT lasts about 100 leader swaps.** Mainnet costs were not measured.

## How to fund

- **Fund the watcher by plain transfer of lREACT to its address.** Do not fund it through the system contract's `depositTo`: that credit is not in the watcher's balance, so the reserve warning cannot see it. (`depositTo` remains a way to revive a contract that is already in debt.)
- **Fund the vault with ETH,** by a plain transfer.
- The app's [Watcher page](/app/watcher/) has a runway gauge that turns a balance into a count of leader swaps at the measured cost.

## Debt

If a contract cannot pay for a reaction or a delivery, it owes a debt, and it stops being served until the debt is paid. Check the debt on the system contract for the watcher and on the callback proxy for the vault, not only the balance: in the live test, one reaction left a debt while the balance stayed untouched, because payment is all or nothing.

`coverDebt` pays the whole debt from the contract's own balance. Anyone may call it, and it was proven live on both contracts.

:::warning
**Swaps missed during debt are not queued.** Live, three buys were never delivered, all in the two deliberate debt proofs (one caused the watcher's debt, two were made while a contract was in debt), and they were still undelivered 17 to 33 minutes later. Reactive's documentation does not say whether such events are dropped or queued. A missed sale leaves your tracked position too high.
:::

## Warnings

- **Reserve warning (watcher):** two thresholds, low and critical, off until set. `ReserveLow` fires once per downward crossing and re-arms after a top-up. The live settings, 1.0 and 0.4 lREACT, are about 25 and 10 leader swaps at the measured cost.
- **ETH warning (vault):** one threshold, off until set. The live setting, 0.0002 ETH, is at least about 70 deliveries at the highest fee seen.

A warning is only an event. Nobody is told unless you watch for it.
