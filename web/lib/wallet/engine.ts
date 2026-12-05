// The wallet engine: @wagmi/core with EIP-6963 discovery (mipd) and the three chains. A lazy chunk (APP-plan 4, 9.1).
// Injected wallets only: no WalletConnect, no project id, no third-party account. The engine never signs anything by itself: every
// transaction is requested from the wallet, which asks the person.
import { connect, createConfig, disconnect, getAccount, getConnectors, http, reconnect, sendTransaction, switchChain, watchAccount, watchConnectors, writeContract } from "@wagmi/core";
import type { Address } from "viem";
import { CHAINS, type ChainKey } from "../deployments.ts";
import { VIEM_CHAIN } from "../app/chains.ts";
import { setWallet, remember, rememberedWallet, type Engine, type WriteRequest } from "./store.ts";

const ORDER: ChainKey[] = ["base", "lasna", "unichain"];

/** The parts of a wagmi connector this file uses (a discovered wallet). */
interface Conn {
  uid: string;
  id: string;
  name: string;
  icon?: string;
}

export function createEngine(): Engine {
  const chains = ORDER.map((k) => VIEM_CHAIN[k]) as unknown as readonly [(typeof VIEM_CHAIN)["base"], ...(typeof VIEM_CHAIN)["base"][]];
  const config = createConfig({
    chains,
    // reads never go through the wallet's RPC; these transports are only the ones wagmi needs to know a chain
    transports: Object.fromEntries(ORDER.map((k) => [CHAINS[k].id, http(CHAINS[k].rpc)])),
    multiInjectedProviderDiscovery: true,
    connectors: [],
  });

  const publish = () => {
    const wallets = (getConnectors(config) as unknown as Conn[]).map((c) => ({ id: c.uid, name: c.name, icon: c.icon, rdns: c.id }));
    setWallet({ wallets });
  };
  const sync = () => {
    const a = getAccount(config);
    setWallet({
      status: a.status === "connected" ? "connected" : a.status === "connecting" || a.status === "reconnecting" ? "connecting" : "disconnected",
      address: a.address,
      chainId: a.chainId,
      walletName: a.connector?.name,
      walletIcon: a.connector?.icon,
    });
  };
  publish();
  sync();
  watchConnectors(config, { onChange: publish });
  watchAccount(config, { onChange: sync });

  // a wallet that was connected before comes back without a prompt, if it still allows this site
  const before = rememberedWallet();
  if (before) {
    setWallet({ status: "connecting" });
    void reconnect(config).then((r) => {
      if (!r.length) remember(null);
      sync();
    });
  }

  return {
    async connect(id) {
      const connector = (getConnectors(config) as unknown as Conn[]).find((c) => c.uid === id);
      if (!connector) throw new Error("That wallet is no longer available.");
      setWallet({ status: "connecting", error: undefined });
      try {
        await connect(config, { connector } as never);
        remember(connector.id);
      } catch (e) {
        setWallet({ status: "disconnected", error: rejected(e) ? "You closed the request in your wallet. Nothing was connected." : "The wallet did not connect. Nothing was sent." });
        throw e;
      } finally {
        sync();
      }
    },
    async disconnect() {
      await disconnect(config);
      remember(null);
      sync();
    },
    async reauthorize() {
      const connector = getAccount(config).connector;
      if (!connector) throw new Error("No wallet is connected.");
      // the app still believes it is connected, so it is disconnected first: connecting again makes the wallet ask for its accounts
      try {
        await disconnect(config);
      } catch {
        /* a wallet that cannot revoke is connected again anyway */
      }
      await connect(config, { connector } as never);
      remember(connector.id);
      sync();
    },
    async switchTo(chain) {
      // wagmi asks the wallet to switch, and to add the network first (wallet_addEthereumChain) if the wallet does not know it
      await switchChain(config, { chainId: CHAINS[chain].id as never });
      sync();
    },
    async write(req: WriteRequest) {
      return writeContract(config, {
        chainId: CHAINS[req.chain].id as never,
        address: req.address,
        abi: req.abi as never,
        functionName: req.functionName as never,
        args: req.args as never,
        value: req.value,
        gas: req.gas,
      } as never);
    },
    async sendValue(req) {
      return sendTransaction(config, { chainId: CHAINS[req.chain].id as never, to: req.to, value: req.value, gas: req.gas } as never);
    },
    async sendData(req) {
      return sendTransaction(config, { chainId: CHAINS[req.chain].id as never, to: req.to, data: req.data, value: req.value, gas: req.gas } as never);
    },
    async provider() {
      const a = getAccount(config);
      return a.connector?.getProvider?.();
    },
  };
}

export function rejected(e: unknown): boolean {
  const x = e as { code?: number; name?: string; cause?: { code?: number; name?: string } } | null;
  return x?.code === 4001 || x?.cause?.code === 4001 || x?.name === "UserRejectedRequestError" || x?.cause?.name === "UserRejectedRequestError";
}

export type { Address };
