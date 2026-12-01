# The loop, end to end

Two examples from the live proofs of 2026-12-01 ([PROOFS-live.md](PROOFS-live.md)), each followed across the three chains: the leader's swap, the watcher's reactions, and the callback that the vault acts on. The code is not audited; it was reviewed internally.

**How these were checked** (2026-12-01, read only): every transaction below was read from its chain and had succeeded; its events and inputs were decoded to check what its line says; and each explorer's own data showed the same transaction, in the same block, as successful. Reactscan's page loads its data in the browser, so for Lasna the check was against the data service that page reads.

Contracts: watcher `0x688565A4B5ED88b1999305Bdd3B47a290767575c` (Lasna), vault `0xABa540C39e2F78eA4CA2c7dBa5A475099FDb4dc8` (Base Sepolia), leader `0x17a8DC98599cE1f18183EE40215BA8927b7218Cb`. SUB and SUA are the mock base and token on Unichain; SBB and SBA are their counterparts on Base.

**About the times.** They are block timestamps from three different chains, in whole seconds, and the clocks are not one clock. In both examples the Lasna reactions are stamped **earlier** than the leader's swap that caused them. So the timestamps do not show order across chains; the hashes show what caused what. The one-second figure from Unichain to Base is likewise a difference between two chains' block timestamps, not a stopwatch measurement.

## Example 1: a buy (proof 2)

The Base block is **1 second** after the Unichain block (block timestamps, one-second resolution).

1. **Leader's swap,** Unichain Sepolia, block 69269641, 10:47:49 UTC. The leader pays 0.004 SUB to the PoolManager and receives 0.003909289343933394 SUA from it: the two transfers the watcher watches.
   `0x598b58191b66fd57cd2050994708e764127c708f43da32c4b08e75a3d4dd0c7c`
   [View on the explorer](https://unichain-sepolia.blockscout.com/tx/0x598b58191b66fd57cd2050994708e764127c708f43da32c4b08e75a3d4dd0c7c)

2. **Watcher reaction,** Reactive Lasna, block 9689415, 10:47:48 UTC. The watcher is given one transfer (the leader to the PoolManager, 0.004 SUB).
   `0xd23435fa66108b3dc36c9733a29846d8238c58112b8df2116c66f390a1ddab48`
   [View on the explorer](https://lasna.reactscan.net/tx/0xd23435fa66108b3dc36c9733a29846d8238c58112b8df2116c66f390a1ddab48)

3. **Watcher reaction that detects the swap,** Reactive Lasna, block 9689415, 10:47:48 UTC. The watcher is given the other transfer (the PoolManager to the leader, 0.003909289343933394 SUA), now has the pair, emits `SwapDetected` with the exact amounts and requests the callback.
   `0x19701674884f5e09ff68bf7b789b778202417aa3498a9a01753073c6b247b7b7`
   [View on the explorer](https://lasna.reactscan.net/tx/0x19701674884f5e09ff68bf7b789b778202417aa3498a9a01753073c6b247b7b7)

4. **Callback delivery,** Base Sepolia, block 66001007, 10:47:50 UTC. The vault spends 0.004 SBB and receives 0.003909289343933394 SBA, the same amounts as the leader (the two pools were at the same price). It now tracks the leader's position: 0.003909289343933394.
   `0x3a95d1451a6e60924bf14854e647a8d25fbfe2bb49519e471bf2de7a5e49783b`
   [View on the explorer](https://base-sepolia.blockscout.com/tx/0x3a95d1451a6e60924bf14854e647a8d25fbfe2bb49519e471bf2de7a5e49783b)

## Example 2: a partial exit (proof 3)

The Base block is **1 second** after the Unichain block (block timestamps, one-second resolution).

1. **Leader's swap,** Unichain Sepolia, block 69269710, 10:48:58 UTC. The leader pays 0.001563715737573357 SUA to the PoolManager and receives 0.001591358328493573 SUB from it: the two transfers the watcher watches.
   `0x2e3dd55ba520da943d8400f6f9ece141ee24349d5ad60ec4616f141aca3ddef6`
   [View on the explorer](https://unichain-sepolia.blockscout.com/tx/0x2e3dd55ba520da943d8400f6f9ece141ee24349d5ad60ec4616f141aca3ddef6)

2. **Watcher reaction,** Reactive Lasna, block 9689478, 10:48:57 UTC. The watcher is given one transfer (the leader to the PoolManager, 0.001563715737573357 SUA).
   `0xaf7988e5895b18795503f00a327ad23c281c2787ee83dda41c66597c373c1348`
   [View on the explorer](https://lasna.reactscan.net/tx/0xaf7988e5895b18795503f00a327ad23c281c2787ee83dda41c66597c373c1348)

3. **Watcher reaction that detects the swap,** Reactive Lasna, block 9689478, 10:48:57 UTC. The watcher is given the other transfer (the PoolManager to the leader, 0.001591358328493573 SUB), now has the pair, emits `SwapDetected` with the exact amounts and requests the callback.
   `0xccf10e67ad1948d7edc7caa6c8deb7e04b527376193edf883ebe0e43682c7262`
   [View on the explorer](https://lasna.reactscan.net/tx/0xccf10e67ad1948d7edc7caa6c8deb7e04b527376193edf883ebe0e43682c7262)

4. **Callback delivery,** Base Sepolia, block 66001352, 10:48:59 UTC. The leader sold 40.0 percent of its tracked position, and the vault sells the same share of its holding: 0.001563715737573356 SBA for 0.001591358328493572 SBB. The tracked position falls from 0.003909289343933394 to 0.002345573606360037.
   `0xaff5c3e9f41cf7b6a1aa4e8febf00f95b92c283522c846de7b4498e7c2caf760`
   [View on the explorer](https://base-sepolia.blockscout.com/tx/0xaff5c3e9f41cf7b6a1aa4e8febf00f95b92c283522c846de7b4498e7c2caf760)

## What links the three

The Unichain transaction hash. Each reaction's input carries it, `SwapDetected` and the vault's `Mirrored` event both index it, and the delivery's payload contains it. The reaction that detects the swap is the one that was given the second of the two transfers.

## Check it yourself

These only read. They need [Foundry](https://getfoundry.sh).

```bash
# Example 1: a buy
cast receipt 0x598b58191b66fd57cd2050994708e764127c708f43da32c4b08e75a3d4dd0c7c --rpc-url https://sepolia.unichain.org
cast receipt 0xd23435fa66108b3dc36c9733a29846d8238c58112b8df2116c66f390a1ddab48 --rpc-url https://lasna-rpc.rnk.dev/
cast receipt 0x19701674884f5e09ff68bf7b789b778202417aa3498a9a01753073c6b247b7b7 --rpc-url https://lasna-rpc.rnk.dev/
cast receipt 0x3a95d1451a6e60924bf14854e647a8d25fbfe2bb49519e471bf2de7a5e49783b --rpc-url https://sepolia.base.org
# Example 2: a partial exit
cast receipt 0x2e3dd55ba520da943d8400f6f9ece141ee24349d5ad60ec4616f141aca3ddef6 --rpc-url https://sepolia.unichain.org
cast receipt 0xaf7988e5895b18795503f00a327ad23c281c2787ee83dda41c66597c373c1348 --rpc-url https://lasna-rpc.rnk.dev/
cast receipt 0xccf10e67ad1948d7edc7caa6c8deb7e04b527376193edf883ebe0e43682c7262 --rpc-url https://lasna-rpc.rnk.dev/
cast receipt 0xaff5c3e9f41cf7b6a1aa4e8febf00f95b92c283522c846de7b4498e7c2caf760 --rpc-url https://sepolia.base.org
```

In the Base receipts, the vault's `Mirrored` log has the Unichain hash as its second topic.
