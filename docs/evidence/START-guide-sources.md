# Sources for the app's "Try it yourself" guide (checked 2026-12-05)

What the guide at `/app/start` states, and where each figure comes from. Figures about the costs of a deployment are the measured ones in
`DEPLOY-record.md`. Figures about services we do not run were read from their own pages on 2026-12-05, quoted here.

## Reactive faucet (the official Reactive Network documentation, "Reactive Mainnet / Lasna Testnet", https://dev.reactive.network/kopli-testnet)

> To obtain testnet lREACT, send Sepolia ETH to one of the faucet contracts: Ethereum Sepolia: 0x9b9BB25f1A81078C544C829c5EB7822d747Cf434. Base Sepolia: 0x2afaFD298b23b62760711756088F75B7409f5967. Exchange rate: 1 ETH → 100 lREACT.
> Don't send more than 5 ETH per transaction. Maximum sent: 5 ETH. Maximum received: 500 lREACT. Amounts above 5 ETH are lost and will not generate additional lREACT.
> You can request lREACT by calling request(address) on a faucet contract.

The faucet contract on Base Sepolia holds code and about 31.47 ETH (read from the chain on 2026-12-05). The same page gives the Lasna network
parameters: network name Reactive Lasna, RPC https://lasna-rpc.rnk.dev/, chain ID 5318007, currency lREACT, explorer https://lasna.reactscan.net/.

## Base Sepolia ETH (Base documentation, "Get Funds", https://docs.base.org/chain/network-faucets)

Free test ETH from faucets that rate-limit claims, usually to one per 24 hours. The Coinbase Developer Platform faucet gives up to 0.1 ETH per 24 hours
(https://portal.cdp.coinbase.com/onchain-tools/faucet). Bridging from Ethereum is covered by Base's "Bridge to Base" page
(https://docs.base.org/chain/bridges-mainnet), which points to Superbridge for Ethereum to Base.

## The demo test tokens can be minted by anyone

SBB and SBA (Base Sepolia), SUB and SUA (Unichain Sepolia) are the same contract (identical runtime code hash on 2026-12-05). Each has
`mint(address,uint256)` with no access check: a call from an address with no role simulated successfully on all four, and on a local fork of Base Sepolia
a call from a stranger minted 100 SBB and then 1,000,000,000 SBB to that stranger's address. There is no cap. So "get test tokens" is a real step.

## Cost of deploying and starting a pair (measured, from DEPLOY-record.md, redeploy of 2026-12-01)

Gas on Base Sepolia: the vault 49.618 µETH, configureToken 0.831 µETH, the ETH warning 0.400 µETH. On Lasna: the watcher 0.204192 lREACT, the bind
0.004742 lREACT, the reserve warnings 0.004836 lREACT. Starting funds of the demo pair: 1 SBB and 0.003 ETH in the vault, 4 lREACT as the watcher's
reserve. The test pair of 2026-12-05 used a 1 lREACT reserve (TEST-PAIR-record.md). At the measured cost of 0.0389 lREACT per leader swap (README, Measured
figures), 4 lREACT lasts about 100 swaps.
