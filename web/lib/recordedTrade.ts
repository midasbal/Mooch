// The recorded buy used by the lanes backdrop: example 1 in docs/evidence/full-loop.md (live proof 2, 2026-12-01).
// Order is by cause. Block timestamps from three chains are not one clock, so no timings are shown.

export type LaneKey = "unichain" | "lasna" | "base";

export interface TradeStep {
  n: number;
  lane: LaneKey;
  chain: string;
  what: string;
  block: number;
  hash: string;
  href: string;
}

export const LANES: { key: LaneKey; label: string }[] = [
  { key: "unichain", label: "Unichain Sepolia" },
  { key: "lasna", label: "Reactive Lasna" },
  { key: "base", label: "Base Sepolia" },
];

export const RECORDED_BUY: TradeStep[] = [
  {
    n: 1,
    lane: "unichain",
    chain: "Unichain Sepolia",
    what: "Leader swaps 0.004 SUB for 0.003909289343933394 SUA",
    block: 69269641,
    hash: "0x598b58191b66fd57cd2050994708e764127c708f43da32c4b08e75a3d4dd0c7c",
    href: "https://unichain-sepolia.blockscout.com/tx/0x598b58191b66fd57cd2050994708e764127c708f43da32c4b08e75a3d4dd0c7c",
  },
  {
    n: 2,
    lane: "lasna",
    chain: "Reactive Lasna",
    what: "Watcher is given the first transfer",
    block: 9689415,
    hash: "0xd23435fa66108b3dc36c9733a29846d8238c58112b8df2116c66f390a1ddab48",
    href: "https://lasna.reactscan.net/tx/0xd23435fa66108b3dc36c9733a29846d8238c58112b8df2116c66f390a1ddab48",
  },
  {
    n: 3,
    lane: "lasna",
    chain: "Reactive Lasna",
    what: "Watcher is given the second transfer, finds the pair, requests the callback",
    block: 9689415,
    hash: "0x19701674884f5e09ff68bf7b789b778202417aa3498a9a01753073c6b247b7b7",
    href: "https://lasna.reactscan.net/tx/0x19701674884f5e09ff68bf7b789b778202417aa3498a9a01753073c6b247b7b7",
  },
  {
    n: 4,
    lane: "base",
    chain: "Base Sepolia",
    what: "Vault buys 0.004 SBB for 0.003909289343933394 SBA",
    block: 66001007,
    hash: "0x3a95d1451a6e60924bf14854e647a8d25fbfe2bb49519e471bf2de7a5e49783b",
    href: "https://base-sepolia.blockscout.com/tx/0x3a95d1451a6e60924bf14854e647a8d25fbfe2bb49519e471bf2de7a5e49783b",
  },
];

export const VAULT_ADDRESS = "0xABa540C39e2F78eA4CA2c7dBa5A475099FDb4dc8";
export const SAMPLE_HASH = "0x598b58191b66fd57cd2050994708e764127c708f43da32c4b08e75a3d4dd0c7c";
export const SAMPLE_AMOUNT = "0.003909289343933394";
