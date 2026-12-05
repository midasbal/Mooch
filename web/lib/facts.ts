// Every figure, hash, block number and claim that the landing copy states, each with the file and section it comes from
// and the day it was last compared. Components import values from here and never retype them.
// scripts/check-facts.mjs (1) finds each needle in its source file and (2) fails the build if the built pages contain an
// address, hash, block number, amount or "N of M" figure that is not in this file or in deployments.ts.
// Loaded by plain Node (type stripping): erasable TypeScript only.

import { CHECKED_ON, castReceipt, repoFile, txUrl } from "./deployments.ts";
import type { ChainKey, Source } from "./deployments.ts";

const FULL_LOOP = "docs/evidence/full-loop.md";
const EXAMPLE_1 = "Example 1: a buy (proof 2)";

const src = (file: string, section: string, needle: string | string[]): Source => ({ file, section, needle, checkedOn: CHECKED_ON });

// ---------------------------------------------------------------------------------------------------------------------
// The measured delay (README, What you get). Difference of block timestamps, whole seconds. Never a stopwatch figure.

export const LATENCY = {
  /** callbacks whose event came 1 second after the swap */
  oneSecond: 35,
  delivered: 36,
  /** callbacks whose event came 2 seconds after the swap */
  twoSeconds: 1,
  fastSeconds: 1,
  slowSeconds: 2,
  /** how it is written on the page */
  ratio: "35 of 36",
  source: src("README.md", "What you get", "1 second after the leader's swap in 35 of 36 delivered callbacks, and 2 seconds in one"),
  /** where the per-swap tables are */
  evidence: [
    { label: "Live proofs", file: "docs/evidence/PROOFS-live.md" },
    { label: "Soak report", file: "docs/evidence/soak-report.md" },
  ],
};

/** The recorded buy: from the leader's swap to the vault's event, 1 second (full-loop.md, example 1). */
export const TRADE_GAP = {
  seconds: 1,
  source: src(FULL_LOOP, EXAMPLE_1, "The Base block is 1 second after the Unichain block"),
};

// ---------------------------------------------------------------------------------------------------------------------
// The recorded buy, in order of cause. Block timestamps of three chains are not one clock, so no per-step times exist here.

export interface TradeStep {
  n: number;
  chain: ChainKey;
  block: number;
  hash: string;
  source: Source;
}

const step = (n: number, chain: ChainKey, block: number, hash: string): TradeStep => ({
  n,
  chain,
  block,
  hash,
  source: src(FULL_LOOP, EXAMPLE_1, [`block ${block}`, hash]),
});

export const RECORDED_BUY: TradeStep[] = [
  step(1, "unichain", 69269641, "0x598b58191b66fd57cd2050994708e764127c708f43da32c4b08e75a3d4dd0c7c"),
  step(2, "lasna", 9689415, "0xd23435fa66108b3dc36c9733a29846d8238c58112b8df2116c66f390a1ddab48"),
  step(3, "lasna", 9689415, "0x19701674884f5e09ff68bf7b789b778202417aa3498a9a01753073c6b247b7b7"),
  step(4, "base", 66001007, "0x3a95d1451a6e60924bf14854e647a8d25fbfe2bb49519e471bf2de7a5e49783b"),
];

export const RECORDED_DATE = "2026-12-01";

/** Direction matters: the leader pays SUB and receives SUA; the vault SPENDS SBB and RECEIVES SBA. Mock tokens. */
export const AMOUNTS = {
  leaderPays: "0.004",
  leaderPaysToken: "SUB",
  leaderReceives: "0.003909289343933394",
  leaderReceivesToken: "SUA",
  vaultSpends: "0.004",
  vaultSpendsToken: "SBB",
  vaultReceives: "0.003909289343933394",
  /** rounded to 8 decimals for display; check-facts.mjs verifies the rounding */
  vaultReceivesShort: "0.00390929",
  vaultReceivesToken: "SBA",
  source: src(FULL_LOOP, EXAMPLE_1, [
    "The leader pays 0.004 SUB to the PoolManager and receives 0.003909289343933394 SUA from it",
    "The vault spends 0.004 SBB and receives 0.003909289343933394 SBA",
  ]),
};

/** Example 2, the 40 percent exit: the vault sells SBA for SBB. Used by the /preview state rows. */
export const EXIT_AMOUNTS = {
  sells: "0.001563715737573356",
  sellsToken: "SBA",
  receives: "0.001591358328493572",
  receivesToken: "SBB",
  source: src(FULL_LOOP, "Example 2: a partial exit (proof 3)", "0.001563715737573356 SBA for 0.001591358328493572 SBB"),
};

/** 18 decimals, as the app will print an amount in the base token's units. */
export const padded18 = (amount: string): string => amount.padEnd(20, "0");

export const EQUAL_PRICE = {
  text: "demo pools at equal price",
  source: src(FULL_LOOP, EXAMPLE_1, "the two pools were at the same price"),
};

// ---------------------------------------------------------------------------------------------------------------------
// The commands printed in full-loop.md, "Check it yourself".

export const receiptCommand = (step: TradeStep): string => castReceipt(step.chain, step.hash);
export const receiptUrl = (step: TradeStep): string => txUrl(step.chain, step.hash);

// ---------------------------------------------------------------------------------------------------------------------
// Claims. Each sentence the copy leans on, with the sentence in the repo that supports it. The page wording may be
// shorter than the needle, never stronger.

export interface Claim {
  text: string;
  source: Source;
}

const claim = (text: string, file: string, section: string, needle: string | string[]): Claim => ({ text, source: src(file, section, needle) });

export const CLAIMS = {
  noOffchain: claim(
    "no bot, keeper or server sits between the two chains",
    "README.md",
    "Mooch (introduction)",
    "No bot, keeper, relayer or server run by you or by us sits between the two",
  ),
  onlyOwnerWithdraws: claim("a vault only you can withdraw from", "README.md", "What you get", "Only you can withdraw"),
  demoMarket: claim(
    "mock tokens, pools we created, and a leader wallet we drive with a script",
    "README.md",
    "Status and scope",
    ["The tokens are mocks", "Both pools are test pools that we created", "The leader is a wallet we drive with a script"],
  ),
  notAudited: claim("Not audited, reviewed internally", "README.md", "Status and scope", ["Not audited.", "It was reviewed internally"]),
  runsOncePerTransfer: claim(
    "a contract on the Reactive network runs once for each transfer",
    FULL_LOOP,
    EXAMPLE_1,
    ["The watcher is given one transfer", "The watcher is given the other transfer"],
  ),
  secondRunPairs: claim(
    "the second run finds the pair and requests the callback",
    FULL_LOOP,
    EXAMPLE_1,
    "now has the pair, emits `SwapDetected` with the exact amounts and requests the callback",
  ),
  vaultEnds: claim(
    "every callback ends in Mirrored or Skipped",
    "README.md",
    "What the vault does with a callback",
    "Every callback the vault processes ends in `Mirrored` or `Skipped`",
  ),
  buysCapped: claim("limits bound buys, exits are not capped", "README.md", "Safety model", "The limits bound **buys.** Exits are not capped or rate limited"),
  exitOnly: claim("exit-only: no new buys, sells still follow", "README.md", "Your switches and recoveries", "No new buys. Sells still follow the leader out."),
  freezeStopsExits: claim("freeze stops exits too", "README.md", "Your switches and recoveries", "Nothing trades, **exits included.**"),
  withdrawDoesNotSell: claim(
    "withdrawing moves tokens to you and does not sell them",
    "README.md",
    "Your switches and recoveries",
    "Always available to the owner, in any state. It moves tokens to you; it does not sell them.",
  ),
  exitPartial: claim("an exit can fill in part, or not at all", "README.md", "Exits", "An exit can fill in part, or not at all."),
  exitSandwich: claim(
    "an exit is not protected against a sandwich the way a buy is",
    "README.md",
    "What you get",
    "it is not protected against a sandwich the way a buy is",
  ),
  skippedSilently: claim(
    "native ETH, a router in front of the PoolManager and venues other than Uniswap v4 are skipped without an event",
    "README.md",
    "Detection",
    "are **skipped silently**, with no event",
  ),
  v2v3: claim("Uniswap v2 and v3 are not covered", "README.md", "Uniswap v2 and v3 are not covered", "Uniswap v2 and v3 are not covered"),
  reorgOpen: claim(
    "a leader swap reorganized away after mirroring leaves the vault holding a trade that never happened; this is open",
    "README.md",
    "Finality, delivery and reorgs",
    ["the vault keeps a trade that never happened on the leader's side", "This is **open.**"],
  ),
  ordinaryPoolsRefused: claim(
    "version 1 refuses ordinary pools (tick spacing 1, 10, 60 or 200)",
    "README.md",
    "Ordinary pools are refused",
    "No standard tier (spacing 1, 10, 60 or 200) can be used.",
  ),
  watcherOwnerPowers: claim(
    "the watcher's owner can pause it, retire it, drain its reserve or change the followed tokens",
    "README.md",
    "Your switches and recoveries",
    "whoever owns the watcher can pause or retire it, drain its reserve or change the followed tokens",
  ),
  stopsDelivering: claim(
    "if the Reactive network stops delivering, mirroring stops and you can still withdraw",
    "README.md",
    "What you must trust",
    "if it stops delivering, mirroring stops and you can still withdraw",
  ),
  noStrangers: claim(
    "nothing a stranger does outside the leader's own transactions can cause a mirror",
    "README.md",
    "Detection",
    "Nothing a stranger does outside the leader's own transactions can cause a mirror",
  ),
  strangerCostsNothing: claim(
    "someone else's swap on the leader's pool cost the watcher nothing in four live tries",
    "README.md",
    "Detection",
    "Someone else's swap on the leader's pool costs the watcher nothing: in four live tries its balance did not change by one wei",
  ),
  liquidityLookalike: claim(
    "a leader's own liquidity operation can look like a swap",
    "README.md",
    "Detection",
    "A leader's own liquidity operation that nets to exactly one token out and another in looks the same",
  ),
  hostileHook: claim(
    "a hostile hook on the leader's pool can mis-join the two transfers",
    "README.md",
    "Detection",
    "A hostile hook on the leader's pool can mis-join the two transfers",
  ),
  noDeliveryPromise: claim(
    "Reactive documents no promise of delivery or order",
    "README.md",
    "Finality, delivery and reorgs",
    "Reactive documents no delivery or ordering",
  ),
  missedSale: claim("a missed sale leaves the tracked position too high", "README.md", "Swaps missed during debt are not queued", "A missed **sale** leaves the tracked position too high"),
  compareAfterOutage: claim("after any outage, compare your holdings with the leader's", "README.md", "What you get", "compare your holdings with the leader's"),
  withdrawAnyState: claim("withdraw works in any state", "README.md", "Your switches and recoveries", "Always available to the owner, in any state"),
  followsOwnPrices: claim("the vault follows the leader's direction and proportions at your chain's prices and does not copy fills", "README.md", "What you get", "It does not copy the leader's fills"),
  buyFillRatio: claim(
    "a buy goes through only if it returns at least the leader's own fill ratio less a tolerance",
    "README.md",
    "What you get",
    "A buy goes through only if it returns at least the leader's own fill ratio less a tolerance",
  ),
  boundForLife: claim("one leader, one vault, one watcher, bound for life", "README.md", "Status and scope", "One leader, one vault, one watcher. The pair is bound for life."),
  keepFunded: claim("keeping the watcher and the vault funded, watching their warnings, are your job by hand", "README.md", "The pieces", "Three things are still your job, by hand"),
  vaultPaysFees: claim("the vault pays callback fees from its own ETH", "README.md", "The pieces", "It pays callback fees from its own ETH"),
  internalReviewOnly: claim("the code was reviewed internally", "README.md", "Status and scope", "It was reviewed internally"),
  detectionOnlyLeaderTransfers: claim(
    "the watcher reads only the leader's own two transfers with the PoolManager",
    "README.md",
    "Detection",
    "The watcher reads only the leader's own two transfers with the Uniswap v4 PoolManager",
  ),
  mainnetPlanned: claim("a mainnet version is planned", "README.md", "Roadmap", "A mainnet version is planned."),
  partialMatch: claim(
    "the Sourcify results are a partial match",
    "README.md",
    "The source matches the deployed bytecode",
    "The Sourcify results are a partial match, not an exact one",
  ),
};

// ---------------------------------------------------------------------------------------------------------------------
// Figures the FAQ uses.

/** Leader swaps in the live runs that were never delivered. There is no total in the repository (any total would be derived), so the
 *  site states the two counts the README gives: 36 delivered callbacks (LATENCY) and 3 swaps never delivered, all in the two deliberate
 *  debt proofs: one caused the watcher's debt, two were made while a contract was in debt. */
export const UNDELIVERED = {
  count: 3,
  delivered: LATENCY.delivered,
  /** one sentence, the exact claim; the sources below carry every part of it */
  sentence: `${LATENCY.delivered} callbacks were delivered and 3 leader swaps were never delivered, all in the two deliberate debt proofs: one caused the watcher's debt, and two were made while a contract was in debt`,
  source: src("README.md", "Swaps missed during debt are not queued", [
    "three buys were never delivered,",
    "the one whose charge put the watcher into debt, one made while the watcher was in debt, and one made while the vault was",
    "Three of them are swaps that were deliberately missed during debt",
  ]),
};

/** The 7-day November 2026 sample of 23 leader-like wallets on Unichain mainnet (README, Uniswap v2 and v3 are not covered). */
export const SAMPLE = {
  wallets: 23,
  mirrorable: 154,
  swaps: 518,
  ratio: "154 of 518",
  source: src("README.md", "Uniswap v2 and v3 are not covered", ["23 leader-like wallets on Unichain mainnet, 518 swaps", "29.7 percent (154 of 518)"]),
};

/** What the watcher and the vault cost on testnet (README, Measured figures and Funding and debt). Mainnet costs were not measured. */
export const COST = {
  watcherLreactPerSwap: "0.0389",
  fundLreact: 4,
  fundSwaps: "about 100",
  source: src("README.md", "Measured figures", ["0.0389 lREACT", "4 lREACT lasts about 100 leader swaps", "Mainnet costs were not measured"]),
};

/** README anchors (GitHub heading slugs) for the "read more" links. */
export const README_LINKS = {
  whatYouGet: repoFile("README.md", "what-you-get"),
  exits: repoFile("README.md", "exits"),
  native: repoFile("README.md", "native-eth-is-not-followed-in-either-direction"),
  reorgs: repoFile("README.md", "finality-delivery-and-reorgs"),
  ordinaryPools: repoFile("README.md", "ordinary-pools-are-refused"),
  caveats: repoFile("README.md", "operating-caveats"),
  measured: repoFile("README.md", "measured-figures"),
  fullLoop: repoFile(FULL_LOOP),
  status: repoFile("README.md", "status-and-scope"),
  pieces: repoFile("README.md", "the-pieces"),
  mustTrust: repoFile("README.md", "what-you-must-trust"),
  detection: repoFile("README.md", "detection-what-the-watcher-claims-and-no-more"),
  missedDebt: repoFile("README.md", "swaps-missed-during-debt-are-not-queued"),
  switches: repoFile("README.md", "your-switches-and-recoveries"),
  safety: repoFile("README.md", "safety-model"),
  funding: repoFile("README.md", "funding-and-debt"),
  testing: repoFile("README.md", "testing-and-review"),
  bands: repoFile("README.md", "the-two-bands-and-the-buy-floors"),
  v2v3: repoFile("README.md", "uniswap-v2-and-v3-are-not-covered"),
  roadmap: repoFile("README.md", "roadmap"),
};

// ---------------------------------------------------------------------------------------------------------------------
// What the built pages may contain. check-facts.mjs compares the HTML against these sets.

const commas = (n: number): string => String(n).replace(/\B(?=(\d{3})+(?!\d))/g, ",");

export const ALLOWED_HASHES: string[] = RECORDED_BUY.map((s) => s.hash);

export const ALLOWED_BLOCKS: string[] = RECORDED_BUY.flatMap((s) => [String(s.block), commas(s.block)]);

/**
 * The numeric column in the /preview type specimen. Not a claim. The first two are amounts printed in full-loop.md
 * (example 1 and example 2); the rest only test digit widths.
 */
export const SPECIMEN_COLUMN: string[] = ["0.003909289343933394", "0.001563715737573356", "1111.1111", "8888.8888", "0.000000000000000001"];

/** decimals that may appear in text */
export const ALLOWED_AMOUNTS: string[] = [
  AMOUNTS.leaderPays,
  AMOUNTS.leaderReceives,
  AMOUNTS.vaultSpends,
  AMOUNTS.vaultReceives,
  AMOUNTS.vaultReceivesShort,
  padded18(AMOUNTS.vaultSpends),
  COST.watcherLreactPerSwap,
  EXIT_AMOUNTS.sells,
  EXIT_AMOUNTS.receives,
  ...SPECIMEN_COLUMN,
];


/** "N of M" figures and "N second(s)" phrases that may appear in text */
export const ALLOWED_PHRASES: string[] = [
  LATENCY.ratio,
  SAMPLE.ratio,
  `${LATENCY.fastSeconds} second`,
  `${LATENCY.slowSeconds} seconds`,
];

export const CHECKED = CHECKED_ON;
