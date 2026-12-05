"use client";
// The wallet's state as the rest of the app sees it. This file is in the first load and knows nothing about wallets: the wallet
// library (lib/wallet/engine.ts, @wagmi/core) is a lazy chunk, loaded when the visitor presses Connect, or after the page is idle when a
// wallet was connected before. Until then the app reads everything and every owner action says "Connect the owner's wallet".
import { useSyncExternalStore } from "react";
import type { Address } from "viem";
import type { ChainKey } from "../deployments.ts";

export interface DiscoveredWallet {
  id: string;
  name: string;
  icon?: string;
  rdns?: string;
}

export interface WalletState {
  /** the engine's load state */
  engine: "none" | "loading" | "ready" | "failed";
  status: "disconnected" | "connecting" | "connected";
  address?: Address;
  chainId?: number;
  walletName?: string;
  walletIcon?: string;
  wallets: DiscoveredWallet[];
  /** what went wrong the last time, in words */
  error?: string;
}

let state: WalletState = { engine: "none", status: "disconnected", wallets: [] };
const listeners = new Set<() => void>();

export const getWallet = () => state;
export function setWallet(patch: Partial<WalletState>) {
  state = { ...state, ...patch };
  listeners.forEach((l) => l());
}
export function useWallet(): WalletState {
  return useSyncExternalStore(
    (cb) => {
      listeners.add(cb);
      return () => listeners.delete(cb);
    },
    () => state,
    () => state,
  );
}

/** The functions the lazy engine provides. */
export interface Engine {
  connect(id: string): Promise<void>;
  disconnect(): Promise<void>;
  /** asks the wallet for this site's accounts again (eth_requestAccounts), for a wallet that answered 4100 */
  reauthorize(): Promise<void>;
  /** switches the wallet to a chain, asking it to add the network first if it does not know it */
  switchTo(chain: ChainKey): Promise<void>;
  /** sends a contract call from the connected account; resolves with the transaction hash */
  write(req: WriteRequest): Promise<`0x${string}`>;
  /** sends the chain's own currency from the connected account to `to`; resolves with the transaction hash */
  sendValue(req: { chain: ChainKey; to: Address; value: bigint; gas?: bigint }): Promise<`0x${string}`>;
  /** sends a transaction with data and, if `to` is missing, creates a contract; resolves with the hash */
  sendData(req: { chain: ChainKey; to?: Address; data: `0x${string}`; value?: bigint; gas?: bigint }): Promise<`0x${string}`>;
  /** a read-only view of the wallet's own provider, for the first read-back */
  provider(): Promise<unknown | undefined>;
}

export interface WriteRequest {
  chain: ChainKey;
  address: Address;
  abi: readonly unknown[];
  functionName: string;
  args: readonly unknown[];
  value?: bigint;
  gas?: bigint;
}

const REMEMBER = "mooch.wallet.v1";
export const rememberedWallet = (): string | null => {
  try {
    return localStorage.getItem(REMEMBER);
  } catch {
    return null;
  }
};
export const remember = (rdns: string | null) => {
  try {
    if (rdns) localStorage.setItem(REMEMBER, rdns);
    else localStorage.removeItem(REMEMBER);
  } catch {
    /* storage can be blocked: the wallet is simply not remembered */
  }
};

let engine: Promise<Engine> | null = null;
/** Loads the wallet engine once. Safe to call again. */
export function loadEngine(): Promise<Engine> {
  if (!engine) {
    setWallet({ engine: "loading", error: undefined });
    engine = import("./engine").then(
      (m) => {
        setWallet({ engine: "ready" });
        return m.createEngine();
      },
      (e) => {
        engine = null;
        setWallet({ engine: "failed", error: "The wallet code did not load. Check your connection and try again." });
        throw e;
      },
    );
  }
  return engine;
}
