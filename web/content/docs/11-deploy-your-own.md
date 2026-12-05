---
title: Deploy your own
summary: Two ways to make a pair: a script that does it with a key, and a browser wizard that does it without ever seeing one. Both end by checking each other's work.
group: dev
order: 11
mark: own
github: README.md
related: verification-and-evidence,contract-reference,developer-faq
---

The script does not create pools, and the vault starts disabled. A pair can only use pools that already exist.

## With the script

Follow the order and variables in `.env.example`. The dependencies are git submodules, so after cloning run `git submodule update --init` (not `--recursive`) before `forge build`.

```bash
forge build
forge test                                      # fork tests are skipped unless their RPC variables are set
python3 -m unittest discover tools/tests        # offline
```

Foundry 1.9.0. The first full build is slow: about 13 minutes on our machine. The deploy script refuses any callback gas request below 800,000, in every live step including `check()`.

### `check()`

`check()` reads all three chains and prints GO or stops with the first NO-GO reason. It needs no key: give the deployer's public address as `DEPLOYER_ADDRESS`.

```bash
DEPLOYER_ADDRESS=<deployer public address> LEADER=<leader> WATCHER=<watcher> VAULT=<vault> \
ORIGIN_CHAIN_ID=1301 DEST_CHAIN_ID=84532 REACTIVE_CHAIN_ID=5318007 TOKEN_DECIMALS=18 \
ORIGIN_POOL_MANAGER=0x00B036B58a818B1BC34d502D3fE730Db729e62AC \
POOL_MANAGER=0x05E73354cFDd6745C338b50BcFDfA3Aa6fA03408 \
CALLBACK_PROXY=0x476F44b11F5C942c58f4c8E3d0300E5710743585 \
forge script script/MoochDeploy.s.sol:Live --sig "check()" --ffi   # plus the pool and RPC variables in .env.example
```

It checks the binding and the owner on both sides; the leader, chain ids and callback gas; that the watcher follows exactly the declared bases and the token; every declared base with every limit equal to the deploy defaults; the vault's own list of bases; that each local pool meets the containment, depth and fee rules; that each origin pool exists; and each pair of pools' price gap. It does not check the bands, the on/off and exit-only switches, the vault's ETH and warnings, the watcher's warnings, pending owners, the version or the bytecode.

:::note
The deploy script takes up to four bases. `check()` over four bases has been tested locally only, and the deploy steps themselves have not been run with more than one base. Rehearse on forks first.
:::

## The containment rules

The vault refuses pools and settings outside these, and nothing can switch them off after deployment: tick spacing at least 1,000, pool fee at least 0.119 percent, slippage at most 5 percent, at most 4 base assets over the vault's life. The deploy script and `check()` also test depth: your own liquidity should give a base-side virtual reserve of at least 40 times your exposure cap, down to 10 percent below the price, in a pool with a fee of at most 1 percent. The vault enforces neither the depth nor the fee ceiling.

## With the browser wizard

[`/app/setup/`](/app/setup/) deploys a watcher on Reactive Lasna and a vault on Base Sepolia from your wallet, in seven steps: the market, the watcher, the vault, the token, the permanent bind, warnings and funding, and switching mirroring on. Each step is simulated before you sign, goes through the same pipeline as the owner actions, and is read back from the chain. A refresh resumes from what the chain says.

**The bytecode proof.** The creation bytecode of both contracts is built into a chunk only the wizard loads. Before a deploy button turns on, your browser reads the demo vault's and watcher's deployment transactions and checks that each input starts with exactly those bytes. The demo contracts are the ones Sourcify matches to the published source, so a match means the code you are about to deploy is the code of the demo. It is not an audit. The page prints the keccak256 of each, and the commands to reproduce them are under [Verification and evidence](/docs/verification-and-evidence/).

The wizard does not create or seed a pool, run leader coverage, mint tokens, deploy to mainnet or set the bands. It never holds a key.

## Choose the leader first

Run the coverage report on a wallet before you follow it. The tool prints counts by kind of transaction, missed exits, liquidity operations, hooked pools, cadence, trade size against the origin pool and a verdict. It exits 0 for GO, 1 for CAUTION, 2 for NO-GO and 3 if it could not run. It judges the shape of each swap, not whether Mooch would have delivered or filled it. Seven days is about 1,800 log queries on the public RPC.

```bash
python3 tools/leader_coverage.py --network unichain --leader 0xWALLET --base 0xBASE --token 0xTOKEN --days 7
```

Before you allowlist a new token, run `tools/gas_probe.py --candidate <token>` and allowlist it only if every case fits.
