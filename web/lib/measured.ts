// Measurements made against the live public endpoints on 2026-12-05 (Stage 0 of the app build, read-only requests). These are
// not facts about the contracts: they describe services we do not control, so they can change. The app treats every one as a
// starting value and degrades gracefully when it is wrong (see lib/app/clients.ts). Re-measure before relying on one.
//
// Method: eth_getLogs over a growing window on the vault, the leader's token and the watcher; eth_getCode for Multicall3;
// OPTIONS preflights with four different origins; 70 sequential eth_blockNumber reads per endpoint, each followed by an
// eth_call at the block just seen, looking for a head that goes backwards or a block that is not found (none was).

export const MEASURED_ON = "2026-12-05";

export interface EndpointLimits {
  url: string;
  /** the largest eth_getLogs window accepted, in blocks; null if the request failed even at 200 */
  maxLogWindow: number | null;
  /** the window we use for tails and scans: comfortably below the limit */
  logSlice: number;
  /** CORS: every endpoint answered the preflight for every origin tried (github previews, localhost, a foreign origin) */
  cors: "any origin";
  multicall3: boolean;
}

export const RPC = {
  base: [
    { url: "https://sepolia.base.org", maxLogWindow: 200, logSlice: 150, cors: "any origin", multicall3: true },
    { url: "https://base-sepolia-rpc.publicnode.com", maxLogWindow: 10000, logSlice: 5000, cors: "any origin", multicall3: true },
  ],
  unichain: [
    { url: "https://sepolia.unichain.org", maxLogWindow: 1000, logSlice: 900, cors: "any origin", multicall3: true },
    { url: "https://unichain-sepolia-rpc.publicnode.com", maxLogWindow: 10000, logSlice: 5000, cors: "any origin", multicall3: true },
  ],
  lasna: [{ url: "https://lasna-rpc.rnk.dev/", maxLogWindow: 29843, logSlice: 5000, cors: "any origin", multicall3: false }],
} satisfies Record<string, EndpointLimits[]>;

/** Two other candidates were tried and are not used: drpc answered HTTP 400 to eth_getLogs without a key, tenderly's gateway HTTP 429. */

export const BLOCKSCOUT = {
  /** requests allowed per window; the reset header counts down in milliseconds, and was between 83 s and 232 s in the samples */
  rateLimit: { base: 150, unichain: 180 },
  windowNote: "The reset header counts down in milliseconds; samples showed 93 s, 90 s, 87 s and 84 s left over 9 seconds, so the window is at most 5 minutes. The exact length was not documented.",
  corsOrigin: "*",
  pageSize: 50,
} as const;

/** Observed block times, seconds per block, from head movement during the 70-read samples. */
export const BLOCK_TIME_SECONDS = { base: 0.2, unichain: 1, lasna: 1 } as const;
