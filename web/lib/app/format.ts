// Number and time wording for the app. Figures never round silently: a short form always has the full value beside it.
import { formatUnits } from "viem";

export const UINT256_MAX = 2n ** 256n - 1n;
/** the contract's "no limit": type(uint256).max, shown as "Unlimited" */
export const isUnlimited = (v: bigint) => v === UINT256_MAX;

export interface Amount {
  /** what to print */
  short: string;
  /** every digit the chain holds */
  full: string;
  /** true when `short` is not exactly `full` */
  trimmed: boolean;
}

const group = (int: string) => int.replace(/\B(?=(\d{3})+(?!\d))/g, ",");

/** An amount with at most `maxFraction` decimals, cut (not rounded) and with trailing zeros removed. */
export function amount(value: bigint, decimals: number, maxFraction = 6): Amount {
  const neg = value < 0n;
  const full0 = formatUnits(neg ? -value : value, decimals);
  const [int, frac = ""] = full0.split(".");
  const cut = frac.slice(0, maxFraction).replace(/0+$/, "");
  const sign = neg ? "-" : "";
  const short = `${sign}${group(int)}${cut ? `.${cut}` : ""}`;
  const full = `${sign}${group(int)}${frac ? `.${frac}` : ""}`;
  // "0" for a non-zero value that is smaller than the cut would mislead: say "less than"
  const tiny = value !== 0n && short.replace(/[-.,0]/g, "") === "";
  return { short: tiny ? `${neg ? "-" : ""}<${(10 ** -maxFraction).toFixed(maxFraction)}` : short, full, trimmed: tiny || short !== full };
}

export function bpsText(bps: number): string {
  const pct = bps / 100;
  return `${Number.isInteger(pct) ? pct : pct.toFixed(2)}%`;
}

export function fmtBlock(n: bigint | number): string {
  return group(String(n));
}

/** "4 s ago", "3 min ago", "2 h ago", "5 d ago" */
export function ago(ms: number): string {
  const s = Math.max(0, Math.round(ms / 1000));
  if (s < 2) return "just now";
  if (s < 90) return `${s} s ago`;
  const m = Math.round(s / 60);
  if (m < 90) return `${m} min ago`;
  const h = Math.round(m / 60);
  if (h < 48) return `${h} h ago`;
  return `${Math.round(h / 24)} d ago`;
}

/** The same without "ago", for "last read 40 s ago" style lines. */
export function span(ms: number): string {
  return ago(ms).replace(" ago", "");
}

/** UTC time of day for a timestamp, as the explorers show it. */
export function utcTime(ms: number): string {
  const d = new Date(ms);
  const p = (n: number) => String(n).padStart(2, "0");
  return `${d.getUTCFullYear()}-${p(d.getUTCMonth() + 1)}-${p(d.getUTCDate())} ${p(d.getUTCHours())}:${p(d.getUTCMinutes())} UTC`;
}
