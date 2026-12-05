// The fee a transaction paid, from its receipt (APP-plan 3.10 step 9, corrected after the first live tests).
//
// Why not only the sender's balance change: on Base Sepolia the first live tests showed "Fee paid: 0 ETH" on every action. The balance
// read at the receipt's block and at the block before it came back equal, a stale or not-yet-sealed read of a chain whose blocks are
// 0.2 s apart, so the difference was 0 although the fee is not. A receipt does not go stale: on an OP-stack chain the fee is
//   gasUsed x effectiveGasPrice   (the L2 execution fee)
//   + l1Fee                       (the L1 data fee, reported on the receipt)
// Checked against two real Base Sepolia transactions: the receipt formula equals the sender's balance change to the wei.
//
// On Lasna a receipt reports a gas price of 0 (the redeploy record), so there the balance change is the only source.
export interface ReceiptLike {
  gasUsed: bigint;
  effectiveGasPrice?: bigint | null;
  l1Fee?: bigint | null;
}

export interface Fee {
  wei: bigint;
  /** where the figure comes from, in words, shown next to it */
  how: "receipt" | "balance";
}

/** gas used times the price, plus the L1 data fee when the receipt has one. Null when the receipt carries no price (Lasna). */
export function receiptFee(r: ReceiptLike): bigint | null {
  if (!r.effectiveGasPrice || r.effectiveGasPrice === 0n) return null;
  return r.gasUsed * r.effectiveGasPrice + (r.l1Fee ?? 0n);
}

/**
 * The fee to show. With a priced receipt: the receipt's figure, or the balance change if that is larger (it also holds any fee the
 * receipt does not list). A balance change of 0 beside a priced receipt is a stale read and is ignored. With no price on the receipt
 * (Lasna): the balance change, or nothing if it could not be read or is not positive.
 */
export function feeOf(r: ReceiptLike, balanceChange: bigint | null): Fee | null {
  const fromReceipt = receiptFee(r);
  if (fromReceipt !== null) {
    if (balanceChange !== null && balanceChange > fromReceipt) return { wei: balanceChange, how: "balance" };
    return { wei: fromReceipt, how: "receipt" };
  }
  if (balanceChange !== null && balanceChange > 0n) return { wei: balanceChange, how: "balance" };
  return null;
}

export const feeSource = (f: Fee, chain: "base" | "lasna" | "unichain") =>
  f.how === "receipt"
    ? chain === "lasna"
      ? "from the receipt"
      : "gas used times the gas price, plus the L1 data fee, from the receipt"
    : "the sender's balance change, not the receipt's gas price";
