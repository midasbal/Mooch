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

