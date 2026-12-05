---
title: FAQ for developers
summary: Eight things you will ask on the second day, answered by the contracts and not by us.
group: dev
order: 15
mark: developers
github: README.md
related: contract-reference,deploy-your-own,architecture
---

## Why is a request of 800,000 gas only 612,700 inside the vault?

Because the request is the gas limit of the whole delivery transaction. Its base cost, the proxy's own work before the call and the proxy's reserve come out first. Earlier versions of this project said 670,000 and 520,000, which left out the first two costs, and the README records the correction.

## Why can't I use a standard pool tier?

v1 trades only pools with tick spacing at least 1,000 and fee at least 0.119 percent. A swap pays gas for every initialized tick it crosses, and in an internal review a few extra liquidity boundaries on an exit's path made a large exit run out of the callback's gas, so that it sold nothing. Bounded tick crossing is first on the roadmap. It does not fit the current vault: prototypes added 1,801 to 2,310 bytes, and the vault is 460 bytes under the contract size limit.

## Why does the watcher subscribe to transfers and not to `Swap` logs?

It reads only the leader's own two transfers with the PoolManager, and makes two subscriptions per followed token: leader to PoolManager, and PoolManager to leader. Nothing a stranger does outside the leader's own transactions can cause a mirror, and someone else's swap on the leader's pool cost the watcher nothing in four live tries. The price of that choice is the list of things it cannot see, which [Architecture](/docs/architecture/) spells out.

## What happens if the watcher is in debt?

It stops being served. Live, one reaction left a debt of 0.022994 lREACT, and two swaps were never delivered. After `coverDebt` and a top-up, the next swap was mirrored. Reactive's documentation does not say whether such events are dropped or queued.

## Can one watcher serve many vaults?

Not today. One leader, one vault, one watcher, bound for life. Fan-out is on the roadmap and is not built: it rewrites how a vault trusts a watcher, and the open question is who pays the shared watcher's lREACT.

## Which parts of `src/` are unchanged from the deployed contracts?

All of it, apart from line 1 of each file: on 2026-12-05 the SPDX identifier changed from `UNLICENSED` to `MIT`. The compiled bytecode is unchanged and was re-proven byte for byte. The stale gas comments are left on purpose, for the reason given on the verification page.

## How do I add a token safely?

Run the gas probe with `--candidate`, and allowlist the token only if every case fits. Do not allowlist fee-on-transfer or rebasing tokens: a fee-on-transfer token can be bought but not sold, and a token that rebases down leaves the vault's ledger above its balance. Only `withdraw` recovers either. The tools do not detect them.

## Where is the roadmap?

At the end of the README, and none of it is built: mainnet, bounded tick crossing, fan-out, a leader-goes-dark switch using Reactive's Cron events, a stale-signal guard, a copy ratio, an owner unwind and an on-chain leader track record. The [landing page FAQ](/#faq) has the user-facing version of the same caution.
