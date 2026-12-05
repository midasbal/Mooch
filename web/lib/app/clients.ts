// Public read clients. Every chain has one or two public endpoints (lib/measured.ts). A read tries them in order and says which
// one answered; if every one fails the error names them all. Reads never depend on the visitor's wallet.
//
// Batching, from the Stage 0 measurements: Base and Unichain have Multicall3, so the clients batch eth_call into it; Lasna has none,
// so concurrent reads go out as one batched JSON-RPC request instead. Both batch within a 10 ms window.
import { createPublicClient, http, type PublicClient } from "viem";
import { RPC } from "../measured.ts";
import type { ChainKey } from "../deployments.ts";
import { VIEM_CHAIN } from "./chains.ts";
import { briefError, recordFail, recordOk } from "./health.ts";

const cache = new Map<string, PublicClient>();

export function hostOf(url: string): string {
  try {
    return new URL(url).host;
  } catch {
    return url;
  }
}

export function endpoints(chain: ChainKey): { url: string; host: string }[] {
  return RPC[chain].map((e) => ({ url: e.url, host: hostOf(e.url) }));
}

function make(chain: ChainKey, index: number): PublicClient {
  const key = `${chain}:${index}`;
  let c = cache.get(key);
  if (!c) {
    const url = RPC[chain][index].url;
    c = createPublicClient({
      chain: VIEM_CHAIN[chain],
      transport: http(url, { batch: { wait: 10 }, retryCount: 0, timeout: 8_000 }),
      batch: { multicall: chain === "lasna" ? false : { wait: 10 } },
    }) as unknown as PublicClient;
    cache.set(key, c);
  }
  return c;
}

/** Runs `run` against the chain's endpoints in order; the first that answers wins. Records the outcome for the health store. */
export async function withRpc<T>(chain: ChainKey, run: (client: PublicClient, host: string) => Promise<T>): Promise<T> {
  const failed: string[] = [];
  let lastError: unknown;
  for (let i = 0; i < RPC[chain].length; i++) {
    const host = hostOf(RPC[chain][i].url);
    try {
      const out = await run(make(chain, i), host);
      recordOk(chain, host, failed);
      return out;
    } catch (e) {
      failed.push(host);
      lastError = e;
    }
  }
  recordFail(chain, briefError(lastError), failed);
  throw new SourceError(chain, failed, briefError(lastError));
}

export class SourceError extends Error {
  source: string;
  hosts: string[];
  constructor(source: string, hosts: string[], detail: string) {
    super(`${source}: ${detail}`);
    this.name = "SourceError";
    this.source = source;
    this.hosts = hosts;
  }
}
