"use client";

import { lazy, Suspense } from "react";
import { useTxs } from "@/lib/wallet/tx";

// The toast itself is fetched when the first transaction starts; until then the shell carries only this check.
const ToastList = lazy(() => import("./ToastList"));

export function TxToastHost() {
  const txs = useTxs().filter((t) => !t.closed);
  return txs.length ? (
    <Suspense fallback={null}>
      <ToastList txs={txs} />
    </Suspense>
  ) : null;
}
