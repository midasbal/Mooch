// One place for chains, addresses and explorer links.
// Every 0x address on the site must come from this file or from facts.ts. scripts/check-facts.mjs fails the build otherwise.
// This file is also loaded by plain Node (type stripping), so it uses only erasable TypeScript and no imports.

export interface Source {
  /** path from the repository root, for example README.md */
  file: string;
  /** the heading in that file */
  section: string;
  /** a phrase, or several, that must appear in the file; check-facts.mjs looks for each */
  needle: string | string[];
  /** the day this was last compared with the file */
  checkedOn: string;
}

export const CHECKED_ON = "2026-12-05";

export const REPO_URL = "https://github.com/midasbal/Mooch";
export const REPO_EVIDENCE_URL = `${REPO_URL}/tree/main/docs/evidence`;
export const repoFile = (path: string, anchor?: string): string =>
  `${REPO_URL}/blob/main/${path}${anchor ? `#${anchor}` : ""}`;

export type ChainKey = "unichain" | "lasna" | "base";

export interface Chain {
  key: ChainKey;
  name: string;
  id: number;
  rpc: string;
  explorer: string;
  explorerName: string;
}

export const CHAINS: Record<ChainKey, Chain> = {
  unichain: {
    key: "unichain",
    name: "Unichain Sepolia",
    id: 1301,
    rpc: "https://sepolia.unichain.org",
    explorer: "https://unichain-sepolia.blockscout.com",
    explorerName: "Blockscout",
  },
  lasna: {
    key: "lasna",
    name: "Reactive Lasna",
    id: 5318007,
    rpc: "https://lasna-rpc.rnk.dev/",
    explorer: "https://lasna.reactscan.net",
    explorerName: "Reactscan",
  },
  base: {
    key: "base",
    name: "Base Sepolia",
    id: 84532,
    rpc: "https://sepolia.base.org",
    explorer: "https://base-sepolia.blockscout.com",
    explorerName: "Blockscout",
  },
};

export const txUrl = (chain: ChainKey, hash: string): string => `${CHAINS[chain].explorer}/tx/${hash}`;
export const addressUrl = (chain: ChainKey, address: string): string => `${CHAINS[chain].explorer}/address/${address}`;
/** the read-only command printed in docs/evidence/full-loop.md, "Check it yourself" */
export const castReceipt = (chain: ChainKey, hash: string): string => `cast receipt ${hash} --rpc-url ${CHAINS[chain].rpc}`;

const LIVE: Pick<Source, "file" | "section" | "checkedOn"> = {
  file: "README.md",
  section: "Live deployment",
  checkedOn: CHECKED_ON,
};

export interface Contract {
  name: string;
  chain: ChainKey;
  address: string;
  source: Source;
}

export const CONTRACTS = {
  watcher: {
    name: "MoochWatcher",
    chain: "lasna",
    address: "0x688565A4B5ED88b1999305Bdd3B47a290767575c",
    source: { ...LIVE, needle: "0x688565A4B5ED88b1999305Bdd3B47a290767575c" },
  },
  vault: {
    name: "MoochVault",
    chain: "base",
    address: "0xABa540C39e2F78eA4CA2c7dBa5A475099FDb4dc8",
    source: { ...LIVE, needle: "0xABa540C39e2F78eA4CA2c7dBa5A475099FDb4dc8" },
  },
  leader: {
    name: "Leader wallet",
    chain: "unichain",
    address: "0x17a8DC98599cE1f18183EE40215BA8927b7218Cb",
    source: { ...LIVE, needle: "0x17a8DC98599cE1f18183EE40215BA8927b7218Cb" },
  },
} satisfies Record<string, Contract>;

// Verification links exactly as README.md prints them, section "The source matches the deployed bytecode".
const VERIFY_SOURCE: Source = {
  file: "README.md",
  section: "The source matches the deployed bytecode",
  needle: "The Sourcify results are a partial match, not an exact one",
  checkedOn: CHECKED_ON,
};

const VERIFICATION_EXPLORERS = {
  vault: `https://base-sepolia.blockscout.com/address/${CONTRACTS.vault.address}?tab=contract`,
  watcher: `https://lasna.reactscan.net/address/${CONTRACTS.watcher.address}`,
};

export const VERIFICATION = {
  vault: {
    sourcify: `https://sourcify.dev/#/lookup/${CONTRACTS.vault.address}`,
    explorer: VERIFICATION_EXPLORERS.vault,
    explorerName: "Blockscout",
    source: VERIFY_SOURCE,
  },
  watcher: {
    sourcify: `https://sourcify.dev/#/lookup/${CONTRACTS.watcher.address}`,
    explorer: VERIFICATION_EXPLORERS.watcher,
    explorerName: "Reactscan",
    source: VERIFY_SOURCE,
  },
};

export const LICENSE_URL = repoFile("LICENSE");

// ---------------------------------------------------------------------------------------------------------------------
// The footer's links, in one list. Internal targets are root-relative so the same footer works from any page.
// scripts/check-facts.mjs checks that each external target starts with a known base and each anchor exists on the landing.

export interface FooterLink {
  label: string;
  href: string;
  external?: boolean;
}
export interface FooterColumn {
  label: string;
  /** small dot bullets, for the networks column */
  dots?: boolean;
  links: FooterLink[];
}

export const FOOTER_COLUMNS: FooterColumn[] = [
  {
    label: "Product",
    links: [
      { label: "Open App", href: "/app/" },
      { label: "How it works", href: "/#how-it-works" },
      { label: "What it does not do", href: "/#limits" },
      { label: "A recorded trade", href: "/#recorded-trade" },
    ],
  },
  {
    label: "Learn",
    links: [
      { label: "Docs", href: REPO_URL, external: true },
      { label: "What you\u2019re trusting", href: "/#faq-who-can-move-funds" },
      { label: "Evidence", href: REPO_EVIDENCE_URL, external: true },
    ],
  },
  {
    label: "Build",
    links: [
      { label: "GitHub", href: REPO_URL, external: true },
      { label: "MoochVault on Blockscout", href: VERIFICATION_EXPLORERS.vault, external: true },
      { label: "MoochWatcher on Reactscan", href: VERIFICATION_EXPLORERS.watcher, external: true },
      { label: "Verify it yourself", href: repoFile("README.md", "verify-it-yourself"), external: true },
    ],
  },
  {
    label: "Networks",
    dots: true,
    links: [
      { label: CHAINS.unichain.name, href: CHAINS.unichain.explorer, external: true },
      { label: CHAINS.lasna.name, href: CHAINS.lasna.explorer, external: true },
      { label: CHAINS.base.name, href: CHAINS.base.explorer, external: true },
    ],
  },
];

/** every address this site may print */
export const ALL_ADDRESSES: string[] = Object.values(CONTRACTS).map((c) => c.address);
