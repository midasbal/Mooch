import type { CSSProperties } from "react";

// Typed helper for inline CSS custom properties, such as style={vars({ "--i": 1 })}.
export function vars(v: Record<string, string | number>): CSSProperties {
  return v as CSSProperties;
}

// Thousands separators without Intl, so the server and the browser always print the same text.
export function fmtInt(n: number): string {
  return String(n).replace(/\B(?=(\d{3})+(?!\d))/g, ",");
}

export function shortHash(h: string, head = 8, tail = 6): string {
  return h.length <= head + tail + 1 ? h : `${h.slice(0, head)}…${h.slice(-tail)}`;
}

export function shortAddr(a: string): string {
  return shortHash(a, 6, 4);
}
