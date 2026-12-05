// Facts about the contracts that only the app needs, each with the file and section it comes from (scripts/check-facts.mjs finds
// every needle). Separate from lib/facts.ts so the landing's bundle does not carry them. Plain Node loads this file too.

import { CHECKED_ON } from "./deployments.ts";
import type { Source } from "./deployments.ts";

const src = (file: string, section: string, needle: string | string[]): Source => ({ file, section, needle, checkedOn: CHECKED_ON });

const VAULT_SRC = "src/MoochVault.sol";
const WATCHER_SRC = "src/MoochWatcher.sol";
const constant = (file: string, name: string, value: number, line: string): { name: string; value: number; source: Source } => ({
  name,
  value,
  source: src(file, `constant ${name}`, line),
});

export const CONTRACT_CONSTANTS = {
  /** at most this many base assets over the vault's life (internal) */
  maxBases: constant(VAULT_SRC, "MAX_BASES", 4, "uint256 internal constant MAX_BASES = 4;"),
  /** a pool's tick spacing must be at least this (internal) */
  minTickSpacing: constant(VAULT_SRC, "MIN_TICK_SPACING", 1000, "int24 internal constant MIN_TICK_SPACING = 1_000;"),
  /** a pool's fee must be at least this, in hundredths of a basis point (internal) */
  minPoolFee: constant(VAULT_SRC, "MIN_POOL_FEE", 1190, "uint24 internal constant MIN_POOL_FEE = 1_190;"),
  /** the widest any slippage field may be, in basis points (public) */
  maxSlippageBps: constant(VAULT_SRC, "MAX_SLIPPAGE_BPS", 500, "uint16 public constant MAX_SLIPPAGE_BPS = 500;"),
  refBandDefaultBps: constant(VAULT_SRC, "REF_BAND_DEFAULT_BPS", 2000, "uint16 public constant REF_BAND_DEFAULT_BPS = 2_000;"),
  exitBandDefaultBps: constant(VAULT_SRC, "EXIT_BAND_DEFAULT_BPS", 2000, "uint16 public constant EXIT_BAND_DEFAULT_BPS = 2_000;"),
  /** the exit band is off (0) or at least this */
  minExitBandBps: constant(VAULT_SRC, "MIN_EXIT_BAND_BPS", 1000, "uint16 public constant MIN_EXIT_BAND_BPS = 1_000;"),
  /** neither band may be wider than this */
  maxRefBandBps: constant(VAULT_SRC, "MAX_REF_BAND_BPS", 5000, "uint16 public constant MAX_REF_BAND_BPS = 5_000;"),
  maxExitLeaderFloorBps: constant(VAULT_SRC, "MAX_EXIT_LEADER_FLOOR_BPS", 5000, "uint16 public constant MAX_EXIT_LEADER_FLOOR_BPS = 5_000;"),
  /** the callback gas the watcher may request, at least and at most (public) */
  minCallbackGas: constant(WATCHER_SRC, "MIN_CALLBACK_GAS", 650000, "uint64 public constant MIN_CALLBACK_GAS = 650_000;"),
  maxCallbackGas: constant(WATCHER_SRC, "MAX_CALLBACK_GAS", 900000, "uint64 public constant MAX_CALLBACK_GAS = 900_000;"),
};

/** The vault's deploy defaults (README, Vault settings). In the base asset's units; the owner can change them. */
export const DEPLOY_DEFAULTS = {
  perTrade: "0.01",
  openExposure: "0.05",
  boughtPerRollingHour: "0.05",
  minBuy: "0.0001",
  haltAfterLoss: "0.01",
  haltAfterFailures: 3,
  buyTolerancePercent: 3,
  exitTolerancePercent: 5,
  bandPercent: 20,
  watcherCallbackGas: 800000,
  source: src("README.md", "Live deployment, Vault settings", [
    "at most 0.01 per buy; 0.05 open exposure; 0.05 bought per rolling hour; no buy under 0.0001",
    "buys halt after 0.01 of realized loss or 3 failed swaps in a row; buy tolerance 3 percent; exit tolerance 5 percent; both price bands 20 percent",
    "callback gas request 800,000",
  ]),
};

/** Size of each creation bytecode (without constructor arguments) in the clean build of 2026-12-01. lib/abi/header.ts must agree. */
export const CREATION_BYTES = {
  vault: 26580,
  watcher: 9791,
  source: src("docs/evidence/REPORT-scripts.md", "The current src/ reproduces both deployed contracts", ["26,580 + 640 bytes", "9,791 + 320 bytes"]),
};


// ---- the "Try it yourself" guide (docs/evidence/START-guide-sources.md) ----

const GUIDE = "docs/evidence/START-guide-sources.md";
const DEPLOYREC = "docs/evidence/DEPLOY-record.md";

/** Gas of the redeploy of 2026-12-01, as measured (DEPLOY-record.md, the steps table). µETH on Base Sepolia, lREACT on Lasna. */
export const START_COSTS = {
  vaultDeployMicroEth: "49.618",
  configureTokenMicroEth: "0.831",
  ethWarningMicroEth: "0.400",
  watcherDeployLreact: "0.204192",
  bindLreact: "0.004742",
  reserveWarningsLreact: "0.004836",
  sources: [
    src(DEPLOYREC, "Steps table, D2", ["5,618,119 | 49.618 µETH", "113,234 | 0.831 µETH"]),
    src(DEPLOYREC, "Steps table, E1", "49,128 | 0.400"),
    src(DEPLOYREC, "Steps table, D1, D4 and E2", ["2,041,920 | 0.204192 lREACT", "47,423 | 0.004742", "48,356 | 0.004836"]),
  ],
};

/** What the demo pair was started with, and what the test pair used for its reserve. */
export const START_FUNDING = {
  demoVaultEth: "0.003",
  demoVaultBase: "1",
  demoWatcherReserveLreact: "4",
  testWatcherReserveLreact: "1",
  source: src(GUIDE, "Cost of deploying and starting a pair", ["1 SBB and 0.003 ETH in the vault, 4 lREACT as the watcher's reserve", "used a 1 lREACT reserve"]),
};

/** Reactive's faucet, quoted from its documentation on 2026-12-05. */
export const REACTIVE_FAUCET = {
  rate: "1 ETH = 100 lREACT",
  lreactPerEth: 100,
  maxEthPerTx: 5,
  maxLreactPerTx: 500,
  docsUrl: "https://dev.reactive.network/kopli-testnet",
  source: src(GUIDE, "Reactive faucet", ["Exchange rate: 1 ETH → 100 lREACT", "Maximum sent: 5 ETH. Maximum received: 500 lREACT", "request(address)"]),
};

export const BASE_FAUCETS = {
  cdpFaucetUrl: "https://portal.cdp.coinbase.com/onchain-tools/faucet",
  cdpLimit: "0.1",
  docsUrl: "https://docs.base.org/chain/network-faucets",
  bridgeDocsUrl: "https://docs.base.org/chain/bridges-mainnet",
  source: src(GUIDE, "Base Sepolia ETH", ["up to 0.1 ETH per 24 hours", "https://docs.base.org/chain/bridges-mainnet"]),
};

/** The demo tokens have an open mint (checked 2026-12-05 on all four). */
export const OPEN_MINT = {
  open: true,
  source: src(GUIDE, "The demo test tokens can be minted by anyone", ["mint(address,uint256)", "There is no cap"]),
};

/** Decimal figures the guide may print (check-facts allows these, with the ones in facts.ts). */
export const ALLOWED_APP_AMOUNTS: string[] = [
  START_COSTS.vaultDeployMicroEth,
  START_COSTS.configureTokenMicroEth,
  START_COSTS.ethWarningMicroEth,
  START_COSTS.watcherDeployLreact,
  START_COSTS.bindLreact,
  START_COSTS.reserveWarningsLreact,
  START_FUNDING.demoVaultEth,
  "0.213770",
  "0.0389",
  "0.003",
];
