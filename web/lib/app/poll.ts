// One place for how often things are read (APP-plan 3.9).
//  - TanStack Query only runs a refetch interval while the tab is visible (refetchIntervalInBackground is false) and refetches
//    at once when the tab becomes visible again (refetchOnWindowFocus, with staleTime 0).
//  - After a failed read the interval doubles (4 s, 8 s, 16 s) up to 30 s, and returns to normal after a success.
//  - A read that fails is not retried inside the query (retry 0): the next scheduled read is the retry, so the backoff is the only one.

export const BASE_MS = { base: 4_000, lasna: 6_000, unichain: 8_000 } as const;
export const BACKOFF_CAP_MS = 30_000;

const failures = new Map<string, number>();

export function backoff(baseMs: number, failed: number): number {
  return Math.min(BACKOFF_CAP_MS, baseMs * 2 ** Math.min(failed, 5));
}

/** Wraps a query function so consecutive failures are counted for this key. */
export function counted<T>(id: string, fn: () => Promise<T>): () => Promise<T> {
  return async () => {
    try {
      const v = await fn();
      failures.set(id, 0);
      return v;
    } catch (e) {
      failures.set(id, (failures.get(id) ?? 0) + 1);
      throw e;
    }
  };
}

export function pollOptions(id: string, baseMs: number) {
  return {
    refetchInterval: () => backoff(baseMs, failures.get(id) ?? 0),
    refetchIntervalInBackground: false,
    refetchOnWindowFocus: true,
    staleTime: 0,
    retry: 0,
  } as const;
}

/** A read is stale when it is older than three of its own intervals. */
export function isStale(updatedAt: number, baseMs: number, now: number): boolean {
  return updatedAt > 0 && now - updatedAt > baseMs * 3;
}
