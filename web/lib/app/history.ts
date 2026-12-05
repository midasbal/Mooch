// History from the explorer (lib/app/blockscout.ts): the latest outcome of the vault, and the bases a vault has configured.
// Both walk the same pages, which are cached, so a page view that needs both pays for them once.
import type { Address } from "viem";
import { vaultAbi } from "../abi/vault.ts";
import { decodeLog, logsPage, budgetLeft, type Decoded } from "./blockscout.ts";
import type { Abi } from "viem";

const abi = vaultAbi as unknown as Abi;

export interface Outcome {
  kind: "Mirrored" | "Skipped";
  at: number;
  block: number;
  hash: string;
  args: Record<string, unknown>;
}
export interface LatestOutcomes {
  /** the newest Mirrored or Skipped */
  outcome: Outcome | null;
  /** the newest Mirrored, which can be older than `outcome` */
  mirrored: Outcome | null;
  /** how many events were looked at, and whether that was every event the vault has emitted */
  scanned: number;
  complete: boolean;
}

const toOutcome = (d: Decoded<Abi>): Outcome => ({ kind: d.name as Outcome["kind"], at: d.at, block: d.block, hash: d.hash, args: d.args });

const MAX_OUTCOME_PAGES = 3;

export async function latestOutcomes(vault: Address): Promise<LatestOutcomes> {
  let next: Parameters<typeof logsPage>[2] = null;
  let outcome: Outcome | null = null;
  let mirrored: Outcome | null = null;
  let scanned = 0;
  let complete = false;
  for (let page = 0; page < MAX_OUTCOME_PAGES; page++) {
    const res = await logsPage("base", vault, next);
    scanned += res.items.length;
    for (const log of res.items) {
      const d = decodeLog(abi, log);
      if (!d) continue;
      if (d.name === "Mirrored" || d.name === "Skipped") {
        const o = toOutcome(d);
        outcome ??= o;
        if (d.name === "Mirrored") mirrored ??= o;
      }
    }
    next = res.next_page_params;
    if (!next) {
      complete = true;
      break;
    }
    if ((outcome && mirrored) || budgetLeft() <= 3) break;
  }
  return { outcome, mirrored, scanned, complete };
}

export interface Discovered {
  remotes: Address[];
  /** the tokens configured and not removed, on the leader's chain */
  tokens: Address[];
  /** false when the vault has more history than was read */
  complete: boolean;
  scanned: number;
}

const MAX_CONFIG_PAGES = 6;

/** The bases a vault has configured and not removed, from its BaseConfigured and BaseRemoved events. */
export async function discoverBases(vault: Address): Promise<Discovered> {
  const events: Decoded<Abi>[] = [];
  let next: Parameters<typeof logsPage>[2] = null;
  let complete = false;
  let scanned = 0;
  for (let page = 0; page < MAX_CONFIG_PAGES; page++) {
    const res = await logsPage("base", vault, next);
    scanned += res.items.length;
    for (const log of res.items) {
      const d = decodeLog(abi, log);
      if (d && (d.name === "BaseConfigured" || d.name === "BaseRemoved" || d.name === "TokenConfigured" || d.name === "TokenRemoved")) events.push(d);
    }
    next = res.next_page_params;
    if (!next) {
      complete = true;
      break;
    }
    if (budgetLeft() <= 4) break;
  }
  events.sort((a, b) => a.block - b.block || a.index - b.index);
  const set = new Map<string, Address>();
  const toks = new Map<string, Address>();
  for (const ev of events) {
    const remote = ev.args.remote as Address | undefined;
    if (!remote) continue;
    const key = remote.toLowerCase();
    if (ev.name === "BaseConfigured") set.set(key, remote);
    else if (ev.name === "BaseRemoved") set.delete(key);
    else if (ev.name === "TokenConfigured") toks.set(key, remote);
    else toks.delete(key);
  }
  return { remotes: [...set.values()], tokens: [...toks.values()], complete, scanned };
}
