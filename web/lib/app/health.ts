// What the app knows about each data source: when it last answered, and what went wrong when it did not. A tiny external store
// (no library) read with useSyncExternalStore. Every query goes through lib/app/clients.ts or lib/app/blockscout.ts, which
// report here, so a page can say "Lasna did not answer" with the endpoint host and the last good read.
import { useSyncExternalStore } from "react";

export type SourceId = "base" | "unichain" | "lasna" | "blockscout";

export interface SourceHealth {
  /** ms since epoch of the last successful read, null before the first */
  lastOkAt: number | null;
  /** the host that answered the last successful read */
  lastHost: string | null;
  /** the failure of the latest attempt, null when the latest attempt worked */
  error: string | null;
  /** the hosts that were tried and failed in the latest attempt */
  triedHosts: string[];
  failedAt: number | null;
  /** consecutive failed attempts (resets on a success) */
  failures: number;
}

const empty: SourceHealth = { lastOkAt: null, lastHost: null, error: null, triedHosts: [], failedAt: null, failures: 0 };
let state: Record<SourceId, SourceHealth> = { base: empty, unichain: empty, lasna: empty, blockscout: empty };
const listeners = new Set<() => void>();
const emit = () => listeners.forEach((l) => l());

export function recordOk(id: SourceId, host: string, triedFailed: string[] = []) {
  state = { ...state, [id]: { lastOkAt: Date.now(), lastHost: host, error: null, triedHosts: triedFailed, failedAt: null, failures: 0 } };
  emit();
}
export function recordFail(id: SourceId, message: string, hosts: string[]) {
  const prev = state[id];
  state = { ...state, [id]: { ...prev, error: message, triedHosts: hosts, failedAt: Date.now(), failures: prev.failures + 1 } };
  emit();
}

export function useSourceHealth(id: SourceId): SourceHealth {
  return useSyncExternalStore(
    (cb) => {
      listeners.add(cb);
      return () => listeners.delete(cb);
    },
    () => state[id],
    () => empty,
  );
}

/** A short, honest line for an error: never the whole viem message, which can carry request bodies. */
export function briefError(e: unknown): string {
  const m = e instanceof Error ? (e as Error & { shortMessage?: string }).shortMessage || e.message : String(e);
  return m.split("\n")[0].slice(0, 160);
}
