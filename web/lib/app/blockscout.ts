// Blockscout, for HISTORY only (APP-plan 3.9): a rate-limited explorer, never polled. Measured on 2026-12-05 (lib/measured.ts):
// CORS open, 150 requests a window on Base Sepolia, 50 items a page. The app keeps a request budget per page view, an in-memory
// cache, and a rate-limit path that says when to retry. Events are decoded with OUR ABI, never Blockscout's `decoded` field.
import { decodeEventLog, type Abi, type Hex } from "viem";
import type { ChainKey } from "../deployments.ts";
import { BLOCKSCOUT_API } from "../registry.ts";
import { BLOCKSCOUT } from "../measured.ts";
import { briefError, recordFail, recordOk } from "./health.ts";

export class RateLimited extends Error {
  retryAfterMs: number;
  constructor(retryAfterMs: number) {
    super("rate limited");
    this.name = "RateLimited";
    this.retryAfterMs = retryAfterMs;
  }
}
export class BudgetUsed extends Error {
  constructor() {
    super("request budget used");
    this.name = "BudgetUsed";
  }
}

/** Most requests one page view may make. Reloading the page starts a new view. */
export const REQUEST_BUDGET = 10;
let used = 0;
export const budgetLeft = () => REQUEST_BUDGET - used;

const cache = new Map<string, Promise<unknown>>();
let blockedUntil = 0;

export interface RawLog {
  block_number: number;
  block_timestamp: string;
  index: number;
  data: string;
  topics: (string | null)[];
  transaction_hash: string;
  address: { hash: string };
}
export interface LogsPage {
  items: RawLog[];
  next_page_params: Record<string, string | number> | null;
}

async function explorerPage<T>(chain: ChainKey, path: string, next: Record<string, string | number> | null): Promise<T> {
  const base = BLOCKSCOUT_API[chain];
  if (!base) throw new Error(`no explorer API for ${chain}`);
  const qs = next ? `${path.includes("?") ? "&" : "?"}${new URLSearchParams(Object.entries(next).map(([k, v]) => [k, String(v)]))}` : "";
  const url = `${base}/api/v2/addresses/${path}${qs}`;
  const hit = cache.get(url);
  if (hit) return hit as Promise<T>;
  if (Date.now() < blockedUntil) throw new RateLimited(blockedUntil - Date.now());
  if (used >= REQUEST_BUDGET) throw new BudgetUsed();
  used += 1;
  const host = new URL(base).host;
  const p = (async () => {
    try {
      const res = await fetch(url, { headers: { accept: "application/json" } });
      if (res.status === 429) {
        const reset = Number(res.headers.get("x-ratelimit-reset"));
        const wait = Number.isFinite(reset) && reset > 0 ? reset : 60_000;
        blockedUntil = Date.now() + wait;
        throw new RateLimited(wait);
      }
      if (!res.ok) throw new Error(`HTTP ${res.status}`);
      const page = (await res.json()) as T;
      recordOk("blockscout", host);
      return page;
    } catch (e) {
      if (!(e instanceof RateLimited)) recordFail("blockscout", briefError(e), [host]);
      cache.delete(url);
      throw e;
    }
  })();
  cache.set(url, p);
  return p;
}

export function logsPage(chain: ChainKey, address: string, next: LogsPage["next_page_params"] = null): Promise<LogsPage> {
  return explorerPage<LogsPage>(chain, `${address}/logs`, next);
}

/** One ERC-20 transfer as the explorer lists it (the leader's page of transfers). */
export interface RawTransfer {
  transaction_hash: string;
  block_number: number;
  timestamp: string;
  log_index: number;
  from: { hash: string };
  to: { hash: string };
  token: { address_hash: string; symbol?: string; decimals?: string };
  total: { value: string; decimals?: string };
}
export interface TransfersPage {
  items: RawTransfer[];
  next_page_params: Record<string, string | number> | null;
}
export function tokenTransfersPage(chain: ChainKey, address: string, next: TransfersPage["next_page_params"] = null): Promise<TransfersPage> {
  return explorerPage<TransfersPage>(chain, `${address}/token-transfers?type=ERC-20`, next);
}

export interface Decoded<A extends Abi> {
  name: string;
  args: Record<string, unknown>;
  block: number;
  at: number;
  hash: string;
  index: number;
  raw: RawLog;
  abi?: A;
}

/** Decodes one log with our ABI; null for an event the ABI does not know. */
export function decodeLog(abi: Abi, log: RawLog): Decoded<Abi> | null {
  try {
    const topics = log.topics.filter((t): t is string => !!t) as [Hex, ...Hex[]];
    const ev = decodeEventLog({ abi, data: log.data as Hex, topics });
    return {
      name: String(ev.eventName),
      args: (ev.args ?? {}) as unknown as Record<string, unknown>,
      block: Number(log.block_number),
      at: Date.parse(log.block_timestamp),
      hash: log.transaction_hash,
      index: log.index,
      raw: log,
    };
  } catch {
    return null;
  }
}

export const PAGE_SIZE = BLOCKSCOUT.pageSize;
