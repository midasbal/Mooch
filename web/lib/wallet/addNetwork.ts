// "Add to wallet" for the guide: asks a browser wallet to add a network (wallet_addEthereumChain) WITHOUT connecting to the app.
// Wallets are found by EIP-6963 (the wallets announce themselves). Nothing is sent to a chain, and the wallet asks the person first.
import { toHex } from "viem";
import { CHAINS, type ChainKey } from "../deployments.ts";
import { NATIVE } from "../app/chains.ts";

export interface Announced {
  name: string;
  icon?: string;
  rdns: string;
  provider: { request(a: { method: string; params?: unknown[] }): Promise<unknown> };
}

/** The wallets that announce themselves, collected over a short moment after asking. */
export function findWallets(waitMs = 400): Promise<Announced[]> {
  return new Promise((resolve) => {
    const found = new Map<string, Announced>();
    const on = (e: Event) => {
      const d = (e as CustomEvent).detail as { info: { name: string; icon?: string; rdns: string }; provider: Announced["provider"] } | undefined;
      if (d?.info?.rdns && d.provider) found.set(d.info.rdns, { name: d.info.name, icon: d.info.icon, rdns: d.info.rdns, provider: d.provider });
    };
    window.addEventListener("eip6963:announceProvider", on);
    window.dispatchEvent(new Event("eip6963:requestProvider"));
    setTimeout(() => {
      window.removeEventListener("eip6963:announceProvider", on);
      resolve([...found.values()]);
    }, waitMs);
  });
}

export type AddResult = { ok: true } | { ok: false; rejected: boolean; message: string };

export async function addNetwork(w: Announced, chain: ChainKey): Promise<AddResult> {
  const c = CHAINS[chain];
  const n = NATIVE[chain];
  try {
    await w.provider.request({
      method: "wallet_addEthereumChain",
      params: [
        {
          chainId: toHex(c.id),
          chainName: c.name,
          nativeCurrency: { name: n.symbol, symbol: n.symbol, decimals: n.decimals },
          rpcUrls: [c.rpc],
          blockExplorerUrls: [c.explorer],
        },
      ],
    });
    return { ok: true };
  } catch (e) {
    const x = e as { code?: number; message?: string };
    return { ok: false, rejected: x.code === 4001, message: x.code === 4001 ? "You closed the request in your wallet. Nothing was changed." : (x.message ?? "The wallet refused.").split("\n")[0].slice(0, 160) };
  }
}
