---
title: Your switches
summary: Four ways to stop the vault doing things, and one way to take your money out. Choosing the right one is most of the skill.
group: guide
order: 4
github: README.md
related: safety-and-risks,limits-and-bands,funding-and-costs
---

Only the owner can use these. You can try each one from the app's [Vault page](/app/vault/) and [Watcher page](/app/watcher/), and every action has a dry run that needs no wallet.

## The controls

| Control | Effect |
|---|---|
| **Exit-only** (`setExitOnly`) | No new buys. Sells still follow the leader out. Buys within the band are still tracked, so exits stay proportional. |
| **Emergency freeze** (`setEnabled(false)`) | Nothing trades, **exits included.** Fills are still classified and tracked. |
| **Withdraw** | Always available to the owner, in any state. It moves tokens to you. It does not sell them. |
| **Resume buys** (`resumeBuys`) | Clears the failed-swap and realized-loss latches. |
| **Position reset** (`resetLeaderPosition`) | Sets the tracked position of one token to zero, the only value it can set. |
| **`coverDebt`**, on both contracts | Anyone may call it, sending the money or not, to pay the contract's whole debt from its balance. |

## Which one, when

- **You want to stop buying but still follow the leader out:** exit-only. This is the polite option, and the one to reach for first.
- **Something looks wrong and you want everything to hold still:** the freeze. Know that it also stops exits, so a position you are holding stays held while the leader sells.
- **You want your money back:** withdraw. It works in any state. It moves tokens to you without selling them, so you get what the vault holds, not what it would have sold it for.
- **Buys stopped after losses or failures:** the vault has a latch (a loss limit or a run of failed swaps). Resume buys clears both once you have looked at why.
- **The tracked position is too high and exits are too small:** the position reset, with care.

:::warning
**The position reset can leave you holding more than without it,** because a larger request can trip the stricter limit or run out of gas. Do not use it while exits report `CapacityExceeded`. Withdraw instead.
:::

## Two owners, not one

Ownership of each contract moves in two steps (propose, then accept). The watcher's first owner is set in one step at deployment. The vault owner and the watcher owner are separate: whoever owns the watcher can pause or retire it, drain its reserve or change the followed tokens, which cuts or changes your exit signals. Hold and transfer both together. The app shows a banner when the two owners differ.

## The watcher's own switches

A paused watcher requests nothing, and swaps seen while paused are never replayed. Retiring a watcher is permanent.
