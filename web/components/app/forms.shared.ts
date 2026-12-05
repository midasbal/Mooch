import { formatUnits, getAddress, isAddress, type Address } from "viem";

/** A decimal string for an input from an amount: every digit the chain holds, no trailing zeros. */
export const toInput = (v: bigint, decimals: number): string => formatUnits(v, decimals);

/** An address from text. A mixed-case address must carry a valid checksum (a typo is likely otherwise); all lower or all upper case is accepted. */
export function parseAddress(s: string): { value: Address } | { error: string } | null {
  const t = s.trim();
  if (t === "") return null;
  if (!/^0x[0-9a-fA-F]{40}$/.test(t)) return { error: "An address is 0x followed by 40 letters and digits." };
  const mixed = /[a-f]/.test(t.slice(2)) && /[A-F]/.test(t.slice(2));
  if (mixed && !isAddress(t, { strict: true })) return { error: "The capitals in this address do not match its checksum, so there is probably a typo. Copy it again." };
  if (/^0x0{40}$/.test(t)) return { error: "That is the zero address." };
  return { value: getAddress(t.toLowerCase()) };
}
