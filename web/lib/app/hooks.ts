"use client";
// Hooks that read the app's data. Each poll has its own interval (lib/app/poll.ts) and runs only while the tab is visible.
import { useQuery } from "@tanstack/react-query";
import { useEffect, useSyncExternalStore } from "react";
import type { Address } from "viem";
import { discoverBases, latestOutcomes } from "./history.ts";
import { BASE_MS, counted, pollOptions } from "./poll.ts";
import { readLeaderChain, readTokens, readVault, readWatcher } from "./reads.ts";
import { forget, readRemembered, remember, resolvePair, type Remembered, type ResolvedPair } from "./pairs.ts";

// ---- the URL's ?vault= --------------------------------------------------------------------------------------------------

function subscribeLocation(cb: () => void) {
  window.addEventListener("popstate", cb);
  return () => window.removeEventListener("popstate", cb);
}
/** The raw ?vault= value, or null. On the server (and while hydrating) it is null, so the first paint is always the demo. */
export function useVaultParam(): string | null {
  return useSyncExternalStore(
    subscribeLocation,
    () => new URLSearchParams(window.location.search).get("vault"),
    () => null,
  );
}

/** A path inside the app that keeps the vault being followed. */
export function appHref(path: string, vault: string | null): string {
  return vault ? `${path}?vault=${encodeURIComponent(vault)}` : path;
}

// ---- one shared clock ---------------------------------------------------------------------------------------------------

const clockListeners = new Set<() => void>();
let clockNow = 0;
let clockTimer: ReturnType<typeof setInterval> | null = null;
const tick = () => {
  clockNow = Date.now();
  clockListeners.forEach((l) => l());
};
function subscribeClock(cb: () => void) {
  clockListeners.add(cb);
  if (!clockTimer) {
    clockNow = Date.now();
    clockTimer = setInterval(() => document.visibilityState === "visible" && tick(), 1000);
  }
  return () => {
    clockListeners.delete(cb);
    if (!clockListeners.size && clockTimer) {
      clearInterval(clockTimer);
      clockTimer = null;
    }
  };
}
/** The current time in ms, updated once a second while the tab is visible. 0 on the server. */
export function useNow(): number {
  return useSyncExternalStore(subscribeClock, () => clockNow, () => 0);
}

// ---- the pair ------------------------------------------------------------------------------------------------------------

export function usePair() {
  const param = useVaultParam();
  const q = useQuery({
    queryKey: ["pair", param],
    queryFn: () => resolvePair(param),
    staleTime: 5 * 60_000,
    retry: 0,
    refetchOnWindowFocus: false,
  });
  const resolved = q.data?.state === "ok" ? q.data.pair : undefined;
  useEffect(() => {
    if (resolved && !resolved.isDemo) remember(resolved.vault, resolved.label);
  }, [resolved]);
  return { param, ...q, resolution: q.data };
}

export function useRemembered(): Remembered[] {
  const raw = useSyncExternalStore(
    (cb) => {
      window.addEventListener("mooch:pairs", cb);
      window.addEventListener("storage", cb);
      return () => {
        window.removeEventListener("mooch:pairs", cb);
        window.removeEventListener("storage", cb);
      };
    },
    () => localStorage.getItem("mooch.pairs.v1") ?? "",
    () => "",
  );
  // parse only when the stored text changes
  return raw ? readRemembered() : [];
}
export { forget };

/** The bases of the pair: from the registry for the demo, from the vault's history for any other vault. */
export function useBases(pair: ResolvedPair | undefined) {
  const q = useQuery({
    queryKey: ["bases", pair?.vault],
    enabled: !!pair && pair.bases === null,
    queryFn: () => discoverBases(pair!.vault),
    staleTime: Infinity,
    retry: 0,
    refetchOnWindowFocus: false,
  });
  if (!pair) return { bases: undefined, discovery: undefined, status: "pending" as const, error: null, refetch: q.refetch };
  if (pair.bases) return { bases: pair.bases, discovery: undefined, status: "success" as const, error: null, refetch: q.refetch };
  return {
    bases: q.data?.remotes.map((remote) => ({ remote })),
    discovery: q.data,
    status: q.status,
    error: q.error,
    refetch: q.refetch,
  };
}

// ---- the three chains and the explorer -------------------------------------------------------------------------------

export function useVault(pair: ResolvedPair | undefined, bases: { remote: Address }[] | undefined) {
  const key = ["vault", pair?.vault, bases?.map((b) => b.remote).join(",")] as const;
  return useQuery({
    queryKey: key,
    enabled: !!pair && !!bases,
    queryFn: counted(key.join("|"), () => readVault(pair!.vault, bases!)),
    ...pollOptions(key.join("|"), BASE_MS.base),
  });
}

export function useWatcher(pair: ResolvedPair | undefined) {
  const key = ["watcher", pair?.watcher] as const;
  return useQuery({
    queryKey: key,
    enabled: !!pair,
    queryFn: counted(key.join("|"), () => readWatcher(pair!.watcher)),
    ...pollOptions(key.join("|"), BASE_MS.lasna),
  });
}

export function useLeaderChain(pair: ResolvedPair | undefined) {
  const key = ["leader-chain", pair?.leader] as const;
  return useQuery({
    queryKey: key,
    enabled: !!pair,
    queryFn: counted(key.join("|"), () => readLeaderChain(pair!.leader)),
    ...pollOptions(key.join("|"), BASE_MS.unichain),
  });
}

/** History, read once per page view (and again on request): never polled. */
export function useLatestOutcomes(pair: ResolvedPair | undefined) {
  return useQuery({
    queryKey: ["latest-outcomes", pair?.vault],
    enabled: !!pair,
    queryFn: () => latestOutcomes(pair!.vault),
    staleTime: 5 * 60_000,
    retry: 0,
    refetchOnWindowFocus: false,
  });
}

export function useTokens(tokens: Address[]) {
  const key = tokens.map((t) => t.toLowerCase()).sort().join(",");
  return useQuery({
    queryKey: ["tokens", key],
    enabled: tokens.length > 0,
    queryFn: () => readTokens(tokens),
    staleTime: Infinity,
    retry: 1,
    refetchOnWindowFocus: false,
  });
}
