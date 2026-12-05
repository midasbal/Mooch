"use client";

import { lazy, Suspense, useEffect, useState } from "react";
import { loadEngine, rememberedWallet, useWallet } from "@/lib/wallet/store";
import styles from "./wallet.module.css";

// The dialog and the account menu are separate chunks: the pill only carries a button until someone uses it.
// (React.lazy, not next/dynamic: both render only after a click or a restored connection, never on the server, and it is smaller.)
const ConnectDialog = lazy(() => import("./ConnectDialog").then((m) => ({ default: m.ConnectDialog })));
const AccountMenu = lazy(() => import("./AccountMenu"));

/** Loads the wallet code once the page is idle, when a wallet was connected before, so the connection is restored without a click. */
export function useRestoreWallet() {
  useEffect(() => {
    if (!rememberedWallet()) return;
    const w = window as Window & { requestIdleCallback?: (cb: () => void, o?: { timeout: number }) => number };
    const run = () => void loadEngine().catch(() => undefined);
    if (w.requestIdleCallback) w.requestIdleCallback(run, { timeout: 4000 });
    else setTimeout(run, 1500);
  }, []);
}

/** The wallet button of the pill: Connect, or the connected account with its menu. */
export function WalletButton() {
  const w = useWallet();
  const [open, setOpen] = useState(false);
  useRestoreWallet();
  if (w.status === "connected" && w.address)
    return (
      <Suspense fallback={<span className="btn btn-ghost">…</span>}>
        <AccountMenu />
      </Suspense>
    );
  return (
    <>
      <button type="button" className={`btn btn-ghost ${styles.btn}`} onClick={() => setOpen(true)} aria-haspopup="dialog">
        {w.status === "connecting" ? "Connecting…" : "Connect"}
      </button>
      {open && (
        <Suspense fallback={null}>
          <ConnectDialog open={open} onClose={() => setOpen(false)} />
        </Suspense>
      )}
    </>
  );
}
