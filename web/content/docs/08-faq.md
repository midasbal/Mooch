---
title: FAQ for users
summary: Eight questions the landing page's FAQ did not ask. It is a different list on purpose, so you do not read the same answers twice.
group: guide
order: 8
mark: users
github: README.md
related: safety-and-risks,funding-and-costs,quickstart
---

The landing page has its own [FAQ](/#faq), which covers who can move your funds and what you are trusting. These are the questions that come up after that.

## Why did my vault do nothing when the leader traded?

Several honest reasons. The swap went through a router, used native ETH or a venue other than Uniswap v4, in which case the watcher sees one leg and does nothing, with no event. Or the vault skipped it, and the `Skipped` reason says why. Or the swap never reached the vault: a paused watcher, or either contract in debt. The [Leader page](/app/leader/) shows each swap as a timeline from the leader to the vault's answer.

## What is the difference between a skip and a swap that never arrived?

A skip has an event. Every callback the vault processes ends in `Mirrored` or `Skipped`. A swap that never reaches the vault leaves no event there, and the app will not call it a missed delivery, because a missed delivery and a swap that was never eligible look the same from outside.

## Will I get the leader's prices?

No. The vault follows the leader's direction and proportions on your chain, at your chain's prices. The leader trades in another market, so your entry and exit prices will differ.

## Can the leader take my money?

Not by trading. The vault can only trade on its own pool, and only the owner can withdraw. What the leader can do is trade badly, trade in ways Mooch cannot follow, or be a poor choice. The vault's limits bound what a buy can cost you. They do not bound what the leader does.

## I froze the vault and my position did not exit. Is that a bug?

No, that is the freeze doing what it says. The emergency freeze stops everything, exits included. If you want to stop buying and still follow the leader out, use exit-only instead.

## How long does the watcher's reserve last?

At the measured cost, 4 lREACT lasts about 100 leader swaps. The app's runway gauge does the arithmetic for your balance. Mainnet costs were not measured.

## Do I need to run anything?

No. No bot, keeper, relayer or server is in the operating path. You do need to keep the two balances funded, watch the warnings, and check that your pool stays deep enough, by hand.

## Is there a mainnet version?

Not yet. A mainnet version is planned, along with bounded tick crossing, which would lift the v1 pool restriction. None of it is built. The roadmap in the README is explicit about that.
