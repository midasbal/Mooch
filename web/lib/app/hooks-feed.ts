"use client";
import { useEffect, useSyncExternalStore } from "react";
import type { ResolvedPair } from "./pairs.ts";

// The feed hook lives apart from hooks.ts so the code of the event pipeline is only loaded by the pages that use it.

import { feedStore, type FeedState, type FeedStore } from "./events.ts";

/** The event store of a pair, started while the page that uses it is mounted. */
export function useFeed(pair: ResolvedPair | undefined): { state: FeedState | null; store: FeedStore | null } {
  const store = pair ? feedStore(pair.vault, pair.watcher, pair.registry?.creationBlocks) : null;
  const state = useSyncExternalStore(
    (cb) => (store ? store.subscribe(cb) : () => undefined),
    () => (store ? store.getSnapshot() : null),
    () => null,
  );
  useEffect(() => {
    store?.start();
    return () => store?.stop();
  }, [store]);
  return { state, store };
}


import { leaderStore, type LeaderState, type LeaderStore } from "./leader.ts";
import type { Address } from "viem";

/** The leader's transfers (Unichain), started while the page is mounted. `tokens` are the tokens the watcher follows. */
export function useLeaderTxs(pair: ResolvedPair | undefined, tokens: Address[] | undefined): { state: LeaderState | null; store: LeaderStore | null } {
  const store = pair && tokens?.length ? leaderStore(pair.leader, tokens) : null;
  const state = useSyncExternalStore(
    (cb) => (store ? store.subscribe(cb) : () => undefined),
    () => (store ? store.getSnapshot() : null),
    () => null,
  );
  useEffect(() => {
    store?.start();
    return () => store?.stop();
  }, [store]);
  return { state, store };
}
