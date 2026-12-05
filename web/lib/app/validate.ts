// The contract's own bounds, checked in the form before anything is simulated or signed (APP-plan 3.5), in the contract's words.
// Each rule cites the line of src/ it mirrors. Pure functions, no imports beyond viem's parser and the copied constants, so the same
// rules can be tested with plain Node. The simulation is still the last word: a form can pass and the call can still revert.
import { parseUnits } from "viem";
import { CONTRACT_CONSTANTS } from "../appfacts.ts";

const C = CONTRACT_CONSTANTS;
export const MAX_SLIPPAGE = C.maxSlippageBps.value; // 500: the widest any slippage field may be (src/MoochVault.sol _setLimits, contained)
export const MAX_BAND = C.maxRefBandBps.value; // 5000
export const MIN_EXIT_BAND = C.minExitBandBps.value; // 1000
export const MAX_EXIT_FLOOR = C.maxExitLeaderFloorBps.value; // 5000
export const MIN_TICK_SPACING = C.minTickSpacing.value; // 1000
export const MIN_POOL_FEE = C.minPoolFee.value; // 1190
export const MAX_BASES = C.maxBases.value; // 4
export const INT256_MAX = 2n ** 255n - 1n;
export const UINT16_MAX = 65_535;
export const UINT32_MAX = 4_294_967_295;
export const UINT128_MAX = 2n ** 128n - 1n;
export const UINT96_MAX = 2n ** 96n - 1n;

export type Errors = Record<string, string>;

/** A whole number from text, or null. No signs, no decimals, no exponent. */
export function parseWhole(s: string): bigint | null {
  const t = s.trim().replace(/[,_ ]/g, "");
  return /^\d+$/.test(t) ? BigInt(t) : null;
}

/** A decimal amount in `decimals` places, or an error in words. Never rounds: more places than the token has is refused. */
export function parseAmount(s: string, decimals: number, unit: string): { value: bigint } | { error: string } {
  const t = s.trim().replace(/[,_ ]/g, "");
  if (t === "") return { error: "Enter an amount." };
  if (!/^\d*\.?\d*$/.test(t) || t === ".") return { error: "Use digits and one decimal point." };
  const frac = t.split(".")[1] ?? "";
  if (frac.length > decimals) return { error: `${unit} has ${decimals} decimal places, so this has too many. Nothing is rounded for you.` };
  try {
    return { value: parseUnits(t.startsWith(".") ? `0${t}` : t, decimals) };
  } catch {
    return { error: "That is not a number." };
  }
}

export interface LimitsInput {
  maxSlippageBps: string;
  perTokenMaxSlippageBps: string;
  rollingWindow: string;
  failureStreakThreshold: string;
  exitSlippageBps: string;
  exitLeaderFloorBps: string;
  perTradeCap: string;
  perTokenCap: string;
  maxOpenExposure: string;
  rollingWindowBuyCap: string;
  minBuySize: string;
  maxDrawdown: string;
}
export interface LimitsValue {
  maxSlippageBps: number;
  perTokenMaxSlippageBps: number;
  rollingWindow: number;
  failureStreakThreshold: number;
  exitSlippageBps: number;
  exitLeaderFloorBps: number;
  perTradeCap: bigint;
  perTokenCap: bigint;
  maxOpenExposure: bigint;
  rollingWindowBuyCap: bigint;
  minBuySize: bigint;
  maxDrawdown: bigint;
}

function small(s: string, max: number, name: string, errors: Errors, key: string): number | null {
  const v = parseWhole(s);
  if (v === null) {
    errors[key] = `${name} must be a whole number.`;
    return null;
  }
  if (v > BigInt(max)) {
    errors[key] = `${name} can be at most ${max.toLocaleString("en-US")}.`;
    return null;
  }
  return Number(v);
}

/** Every rule of `_setLimits` (src/MoochVault.sol), plus the integer widths of the fields. */
export function validateLimits(i: LimitsInput, decimals: number, unit: string): { value: LimitsValue } | { errors: Errors } {
  const errors: Errors = {};
  const amt = (s: string, key: string, name: string, mustBePositive = false): bigint | null => {
    const r = parseAmount(s === "" ? "0" : s, decimals, unit);
    if ("error" in r) {
      errors[key] = r.error;
      return null;
    }
    if (mustBePositive && r.value === 0n) {
      errors[key] = `${name} cannot be zero: it is the most one buy may spend.`;
      return null;
    }
    if (r.value > 2n ** 256n - 1n) {
      errors[key] = "That is larger than the contract can hold.";
      return null;
    }
    return r.value;
  };
  const maxSlippageBps = small(i.maxSlippageBps, UINT16_MAX, "The buy tolerance", errors, "maxSlippageBps");
  const perToken = small(i.perTokenMaxSlippageBps, MAX_SLIPPAGE, "The per-token buy tolerance", errors, "perTokenMaxSlippageBps");
  const exitSlip = small(i.exitSlippageBps, MAX_SLIPPAGE, "The exit tolerance", errors, "exitSlippageBps");
  const floor = small(i.exitLeaderFloorBps, MAX_EXIT_FLOOR, "The exit floor against the leader", errors, "exitLeaderFloorBps");
  const window = small(i.rollingWindow, UINT32_MAX, "The window length", errors, "rollingWindow");
  const streak = small(i.failureStreakThreshold, UINT16_MAX, "The failure count", errors, "failureStreakThreshold");
  const perTrade = amt(i.perTradeCap, "perTradeCap", "The per-trade limit", true);
  const perTokenCap = amt(i.perTokenCap, "perTokenCap", "The per-token cap");
  const maxOpen = amt(i.maxOpenExposure, "maxOpenExposure", "The exposure limit");
  const windowCap = amt(i.rollingWindowBuyCap, "rollingWindowBuyCap", "The window cap");
  const minBuy = amt(i.minBuySize, "minBuySize", "The minimum buy");
  const drawdown = amt(i.maxDrawdown, "maxDrawdown", "The drawdown limit");

  // cross-field rules, only once the fields themselves parse
  if (maxSlippageBps !== null && exitSlip !== null && maxSlippageBps <= MAX_SLIPPAGE && exitSlip < maxSlippageBps) errors.exitSlippageBps = "Exits are never tighter than buys: the exit tolerance must be at least the buy tolerance.";
  if (maxSlippageBps !== null && exitSlip !== null && maxSlippageBps <= MAX_SLIPPAGE && maxSlippageBps > exitSlip && !errors.maxSlippageBps) errors.maxSlippageBps = "The buy tolerance cannot be wider than the exit tolerance.";
  if (maxSlippageBps !== null && maxSlippageBps > MAX_SLIPPAGE && !errors.maxSlippageBps) errors.maxSlippageBps = `The buy tolerance can be at most ${MAX_SLIPPAGE} bps (5%).`;
  if (drawdown !== null && drawdown > INT256_MAX) errors.maxDrawdown = "That drawdown is too large: it must be below the largest signed 256-bit number.";
  if (window !== null && windowCap !== null && (window === 0) !== (windowCap === 0n)) {
    const msg = "Set both the window length and its cap, or neither: one without the other would do nothing.";
    errors.rollingWindow = msg;
    errors.rollingWindowBuyCap = msg;
  }
  if (minBuy !== null && perTrade !== null && minBuy > perTrade) errors.minBuySize = "The minimum buy cannot be above the per-trade limit: it would skip every buy.";

  if (Object.keys(errors).length) return { errors };
  return {
    value: {
      maxSlippageBps: maxSlippageBps!,
      perTokenMaxSlippageBps: perToken!,
      rollingWindow: window!,
      failureStreakThreshold: streak!,
      exitSlippageBps: exitSlip!,
      exitLeaderFloorBps: floor!,
      perTradeCap: perTrade!,
      perTokenCap: perTokenCap!,
      maxOpenExposure: maxOpen!,
      rollingWindowBuyCap: windowCap!,
      minBuySize: minBuy!,
      maxDrawdown: drawdown!,
    },
  };
}

/** setRefBand: 0 turns the check off, at most 5,000 bps (src/MoochVault.sol setRefBand). */
export function validateRefBand(s: string): { value: number } | { error: string } {
  const v = parseWhole(s);
  if (v === null) return { error: "Enter a whole number of basis points." };
  if (v > BigInt(MAX_BAND)) return { error: `The price band can be at most ${MAX_BAND.toLocaleString("en-US")} bps (50%). 0 turns it off.` };
  return { value: Number(v) };
}

/** setExitBand: 0 (off) or 1,000 to 5,000 bps (src/MoochVault.sol setExitBand). */
export function validateExitBand(s: string): { value: number } | { error: string } {
  const v = parseWhole(s);
  if (v === null) return { error: "Enter a whole number of basis points." };
  if (v !== 0n && v < BigInt(MIN_EXIT_BAND)) return { error: `The exit band is off (0) or at least ${MIN_EXIT_BAND.toLocaleString("en-US")} bps (10%).` };
  if (v > BigInt(MAX_BAND)) return { error: `The exit band can be at most ${MAX_BAND.toLocaleString("en-US")} bps (50%).` };
  return { value: Number(v) };
}

/** configureToken: tick spacing at least 1,000 and fee at least 1,190 (src/MoochVault.sol configureToken, contained). */
export function validatePool(feeS: string, spacingS: string): { value: { fee: number; tickSpacing: number } } | { errors: Errors } {
  const errors: Errors = {};
  const fee = parseWhole(feeS);
  const ts = parseWhole(spacingS);
  if (fee === null) errors.fee = "Enter the pool's fee as a whole number in hundredths of a basis point (3000 is 0.30%).";
  else if (fee < BigInt(MIN_POOL_FEE)) errors.fee = `The pool's fee must be at least ${MIN_POOL_FEE.toLocaleString("en-US")} (0.119%): a cheaper pool is outside the containment rules.`;
  else if (fee > 999_999n) errors.fee = "A pool fee cannot be 100% or more.";
  if (ts === null) errors.tickSpacing = "Enter the pool's tick spacing as a whole number.";
  else if (ts < BigInt(MIN_TICK_SPACING)) errors.tickSpacing = `The tick spacing must be at least ${MIN_TICK_SPACING.toLocaleString("en-US")}: a finer pool is outside the containment rules.`;
  else if (ts > 8_388_607n) errors.tickSpacing = "That tick spacing is larger than the pool format allows.";
  if (Object.keys(errors).length) return { errors };
  return { value: { fee: Number(fee), tickSpacing: Number(ts) } };
}

/** setReserveThresholds: the critical mark may not be above the low mark (src/MoochWatcher.sol). Amounts are lREACT. */
export function validateThresholds(lowS: string, critS: string): { value: { low: bigint; critical: bigint } } | { errors: Errors } {
  const errors: Errors = {};
  const low = parseAmount(lowS === "" ? "0" : lowS, 18, "lREACT");
  const crit = parseAmount(critS === "" ? "0" : critS, 18, "lREACT");
  if ("error" in low) errors.low = low.error;
  else if (low.value > UINT96_MAX) errors.low = "That is larger than the contract can hold.";
  if ("error" in crit) errors.critical = crit.error;
  else if (crit.value > UINT96_MAX) errors.critical = "That is larger than the contract can hold.";
  if (!errors.low && !errors.critical && (crit as { value: bigint }).value > (low as { value: bigint }).value) errors.critical = "The critical mark cannot be above the low mark.";
  if (Object.keys(errors).length) return { errors };
  return { value: { low: (low as { value: bigint }).value, critical: (crit as { value: bigint }).value } };
}
