// The app's registry: everything the vault cannot list for itself (it has no getter for its bases or tokens), the infrastructure
// addresses, the creation blocks and the pool keys. Source: docs/evidence/DEPLOY-record.md (the live deployment of 2026-12-01).
//
// This is a separate file from lib/deployments.ts on purpose: the landing imports deployments.ts and facts.ts, and a registry this
// size would add to its bundle even if the landing never used it. Plain Node loads this file too (scripts/check-facts.mjs).

import { CHECKED_ON, CONTRACTS } from "./deployments.ts";
import type { ChainKey, Source } from "./deployments.ts";

const DEPLOY: Pick<Source, "file" | "section" | "checkedOn"> = {
  file: "docs/evidence/DEPLOY-record.md",
  section: "Addresses and ids",
  checkedOn: CHECKED_ON,
};

/** the account that deployed and owns the demo contracts and pool positions */
export const DEPLOYER = {
  address: "0x4E913316596C819bb4b95F4432739bb63BDCe422",
  source: { ...DEPLOY, needle: "0x4E913316596C819bb4b95F4432739bb63BDCe422" } as Source,
};

export interface Infra {
  name: string;
  chain: ChainKey;
  address: string;
  source: Source;
}
const infra = (name: string, chain: ChainKey, address: string): Infra => ({ name, chain, address, source: { ...DEPLOY, needle: address } });

export const INFRA = {
  callbackProxyBase: infra("Reactive callback proxy", "base", "0x476F44b11F5C942c58f4c8E3d0300E5710743585"),
  systemContractLasna: infra("Reactive system contract", "lasna", "0x8888888888888888888888888888888888888888"),
  poolManagerUnichain: infra("Uniswap v4 PoolManager", "unichain", "0x00B036B58a818B1BC34d502D3fE730Db729e62AC"),
  poolManagerBase: infra("Uniswap v4 PoolManager", "base", "0x05E73354cFDd6745C338b50BcFDfA3Aa6fA03408"),
  positionManagerUnichain: infra("Uniswap v4 PositionManager", "unichain", "0xf969Aee60879C54bAAed9F3eD26147Db216Fd664"),
  positionManagerBase: infra("Uniswap v4 PositionManager", "base", "0x4B2C77d209D3405F41a037Ec6c77F7F5b8e2ca80"),
};

/** The standard Multicall3. Present on Base and Unichain, absent on Lasna (eth_getCode returned empty on 2026-12-05). */
export const MULTICALL3 = "0xcA11bde05977b3631167028862bE2a173976CA11";
export const MULTICALL3_CHAINS: ChainKey[] = ["base", "unichain"];

export interface Token {
  symbol: string;
  chain: ChainKey;
  address: string;
  decimals: number;
  source: Source;
}
const token = (symbol: string, chain: ChainKey, address: string): Token => ({ symbol, chain, address, decimals: 18, source: { ...DEPLOY, needle: address } });

/** Mock tokens of the demo market. SUB and SUA live on Unichain (the leader's pool); SBB and SBA on Base (the vault's pool). */
export const TOKENS = {
  SUB: token("SUB", "unichain", "0x7Fa0E1eE620A88dE5b52c7D8c0f1C022D2D5b213"),
  SUA: token("SUA", "unichain", "0xe5dCdD46D3AbB8e79405eB356e62926fdb6a94B2"),
  SBB: token("SBB", "base", "0x5E0D986Ea61693b394f16D2344F0d23bA25b697d"),
  SBA: token("SBA", "base", "0x7c0b807dCfA364b26AA9ADa1EAd6F048b2A1da03"),
};

export interface PoolInfo {
  chain: ChainKey;
  fee: number;
  tickSpacing: number;
  /** the pool id, the keccak256 of the pool key */
  id: string;
  source: Source;
}
export const POOLS = {
  vaultPool: { chain: "base", fee: 3000, tickSpacing: 1000, id: "0xe5e4c34abeece89b1960fa9435e400d58beae59cec78c61595a85dbfc4e38ce8", source: { ...DEPLOY, needle: "0xe5e4c34abeece89b1960fa9435e400d58beae59cec78c61595a85dbfc4e38ce8" } },
  leaderPool: { chain: "unichain", fee: 3000, tickSpacing: 60, id: "0xc39fd0d143c229075897b333560531f3c9d8b7619bf4c0975a43cc3d509e518a", source: { ...DEPLOY, needle: "0xc39fd0d143c229075897b333560531f3c9d8b7619bf4c0975a43cc3d509e518a" } },
} satisfies Record<string, PoolInfo>;

/** The transactions that created and bound the demo pair (DEPLOY-record.md, steps D1, D2 and D4). */
export const DEPLOYMENT_TXS = {
  watcherCreation: { chain: "lasna", hash: "0x201b2c862a877675555b048b2569e487bcfee9bbe3e2100f8efcbab0888474a9", block: 9688354 },
  vaultCreation: { chain: "base", hash: "0x7e3bd9a284d62cc5fadb9a41b8c0890def264affe08330ce3bbfdb3afd77f50a", block: 65995444 },
  bind: { chain: "lasna", hash: "0x38e43c428d3c78dfe9e6e77387efb07d22b3ff2156ae5e341b4f0fbc099b14bd", block: 9688449 },
};

/** The demo pair: the vault, its watcher and leader, the owner, the base and token, and the blocks event scans start from. */
export interface Pair {
  key: string;
  label: string;
  vault: string;
  watcher: string;
  leader: string;
  owner: string;
  /** the base asset: its address on the leader's chain (the key the vault uses) and on the vault's chain */
  base: { remote: Token; local: Token };
  tokens: { remote: Token; local: Token }[];
  creationBlocks: { vault: number; watcher: number };
}

export const DEMO_PAIR: Pair = {
  key: "demo",
  label: "Demo pair",
  vault: CONTRACTS.vault.address,
  watcher: CONTRACTS.watcher.address,
  leader: CONTRACTS.leader.address,
  owner: DEPLOYER.address,
  base: { remote: TOKENS.SUB, local: TOKENS.SBB },
  tokens: [{ remote: TOKENS.SUA, local: TOKENS.SBA }],
  creationBlocks: { vault: DEPLOYMENT_TXS.vaultCreation.block, watcher: DEPLOYMENT_TXS.watcherCreation.block },
};

/** The retired first pair (emptied and retired on 2026-12-01). Shown on the Deployments page, never read as live. */
export const RETIRED = {
  watcher: "0x223ab1deF23D14f4AF30A56D5fD808d069A38c03",
  vault: "0xF46Ff6F5C74F37aE7FD10f2E739F9d4dD61395eD",
  source: { ...DEPLOY, needle: "0x223ab1deF23D14f4AF30A56D5fD808d069A38c03" } as Source,
};

/** Blockscout, for history only (it is rate limited). Lasna has none: Reactscan is a page, not an API the app uses. */
export const BLOCKSCOUT_API: Partial<Record<ChainKey, string>> = {
  base: "https://base-sepolia.blockscout.com",
  unichain: "https://unichain-sepolia.blockscout.com",
};

/** every address this registry holds, for check-facts */
export const REGISTRY_ADDRESSES: string[] = [
  DEPLOYER.address,
  ...Object.values(INFRA).map((i) => i.address),
  ...Object.values(TOKENS).map((x) => x.address),
  MULTICALL3,
  RETIRED.watcher,
  RETIRED.vault,
];
