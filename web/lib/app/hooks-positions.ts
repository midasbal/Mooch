"use client";
import { useQuery } from "@tanstack/react-query";
import { useEffect, useSyncExternalStore } from "react";
import type { Address } from "viem";
import { useBases } from "./hooks.ts";
import { BASE_MS, counted, pollOptions } from "./poll.ts";
import type { ResolvedPair } from "./pairs.ts";

import { readLeaderSide, readPositions } from "./positions.ts";

/** The bases and tokens of a pair: the registry's for a known pair, the vault's configuration events for any other. */
export function useConfigured(pair: ResolvedPair | undefined) {
  const bases = useBases(pair);
  const tokens: Address[] | undefined = !pair ? undefined : pair.registry ? [pair.registry.tokens[0].remote.address as Address, ...pair.registry.tokens.slice(1).map((t) => t.remote.address as Address)] : bases.discovery?.tokens;
  return { bases: bases.bases?.map((b) => b.remote), tokens, discovery: bases.discovery, status: bases.status, error: bases.error, refetch: bases.refetch };
}

export function usePositions(pair: ResolvedPair | undefined, bases: Address[] | undefined, tokens: Address[] | undefined) {
  const key = ["positions", pair?.vault, bases?.join(","), tokens?.join(",")] as const;
  return useQuery({
    queryKey: key,
    enabled: !!pair && !!bases && !!tokens,
    queryFn: counted(key.join("|"), () => readPositions(pair!, bases!, tokens!)),
    ...pollOptions(key.join("|"), BASE_MS.base),
  });
}

export function useLeaderSide(pair: ResolvedPair | undefined, tokens: Address[] | undefined) {
  const key = ["leader-side", pair?.vault, tokens?.join(",")] as const;
  return useQuery({
    queryKey: key,
    enabled: !!pair && !!tokens,
    queryFn: counted(key.join("|"), () => readLeaderSide(pair!, tokens!)),
    ...pollOptions(key.join("|"), BASE_MS.unichain),
  });
}
