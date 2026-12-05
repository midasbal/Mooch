// The three chains as viem sees them. Base Sepolia and Unichain Sepolia come from viem's own list (viem 2.58.8 has both, checked
// in the Stage 0 spike: ids 84532 and 1301); Reactive Lasna is defined here. scripts/check-facts.mjs checks that the ids
// agree with lib/deployments.ts.
import { defineChain, type Chain } from "viem";
import { baseSepolia, unichainSepolia } from "viem/chains";
import { CHAINS, type ChainKey } from "../deployments.ts";

export const lasnaChain = defineChain({
  id: CHAINS.lasna.id,
  name: CHAINS.lasna.name,
  nativeCurrency: { name: "lREACT", symbol: "lREACT", decimals: 18 },
  rpcUrls: { default: { http: [CHAINS.lasna.rpc] } },
  blockExplorers: { default: { name: CHAINS.lasna.explorerName, url: CHAINS.lasna.explorer } },
});

export const VIEM_CHAIN: Record<ChainKey, Chain> = {
  base: baseSepolia as Chain,
  unichain: unichainSepolia as Chain,
  lasna: lasnaChain,
};

export const NATIVE: Record<ChainKey, { symbol: string; decimals: number }> = {
  base: { symbol: "ETH", decimals: 18 },
  unichain: { symbol: "ETH", decimals: 18 },
  lasna: { symbol: "lREACT", decimals: 18 },
};

export const CHAIN_ORDER: ChainKey[] = ["unichain", "lasna", "base"];
