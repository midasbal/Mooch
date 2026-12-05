---
title: Quickstart
summary: Six chores, in order, none of which involves real money. The only exciting part is waiting for a faucet.
group: guide
order: 2
github: docs/evidence/START-guide-sources.md
related: funding-and-costs,your-switches,how-it-works
---

Everything here runs on test networks with test money. You can read the whole app without a wallet. A wallet lets you try owner actions on a pair you own.

## What you need

| What | How much | Why |
|---|---|---|
| Base Sepolia ETH | 0.01 ETH covers it | Gas for the vault, for configuring its token and its ETH warning, plus the vault's own ETH for deliveries |
| lREACT | about 4.2 lREACT, or about 1.2 for a short test | Gas for the watcher, its binding and its warnings, plus the watcher's reserve |
| Test tokens | any amount you like | The vault needs some of the base token to follow with |

[[Measured deploy costs|docs/evidence/START-guide-sources.md]] [[Funding of the demo and test pairs|docs/evidence/START-guide-sources.md]]

## Steps

1. **Get a browser wallet.** Install a browser wallet such as MetaMask or Rabby. There is no QR code option on purpose: connecting needs no third-party account and no project key, only a wallet your browser can talk to.
2. **Add the networks.** Base Sepolia is where the vault lives. Reactive Lasna is where the watcher lives and where lREACT is spent. Unichain Sepolia is where the leader trades, and you only need to know about it. The [Try it yourself](/app/start/) page has buttons that ask your wallet to add each network. Your wallet asks you first, and nothing is sent to any chain.
3. **Get Base Sepolia ETH.** Free test ETH from a faucet. The Coinbase Developer Platform faucet gives up to 0.1 ETH per 24 hours. The others rate-limit in a similar way. [[Base documentation, Get Funds|docs/evidence/START-guide-sources.md]]
4. **Get lREACT.** Reactive's faucet turns test ETH into lREACT: 1 ETH gives 100 lREACT, and the most it pays out is 500 lREACT for 5 ETH. Send at most 5 ETH in one transaction, because anything above is lost. [[Reactive faucet terms|docs/evidence/START-guide-sources.md]]
5. **Get test tokens.** The demo's four test tokens can be minted by anyone: each has a `mint(address,uint256)` that checks nobody, with no cap. They are worth nothing, which is the point. [[How this was checked|docs/evidence/START-guide-sources.md]]
6. **Open a pair, or make your own.** To watch the demo pair, open the [app](/app/). To deploy your own, use the [setup wizard](/app/setup/), which deploys a watcher and a vault, binds them, sets the warnings and switches mirroring on, reading the chain after every step.

:::note
A pair can only use pools that already exist. The wizard does not create pools, and the vault refuses pools outside its containment rules. The demo leader trades only when we run its script, so a new pair that follows it can sit idle for a long time. That is normal, not a fault.
:::

## Fund it

A watcher with no reserve does nothing, and a vault with no ETH cannot pay for a delivery. [Funding and costs](/docs/funding-and-costs/) says how much, and how to tell when it has run out.
