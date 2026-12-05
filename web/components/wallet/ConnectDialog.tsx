"use client";

import Link from "next/link";
import { useEffect, useRef, useState } from "react";
import { loadEngine, useWallet, type Engine } from "@/lib/wallet/store";
import styles from "./wallet.module.css";

export function ConnectDialog({ open, onClose }: { open: boolean; onClose: () => void }) {
  const ref = useRef<HTMLDialogElement>(null);
  const w = useWallet();
  const [engine, setEngine] = useState<Engine | null>(null);
  const [busy, setBusy] = useState<string | null>(null);

  useEffect(() => {
    const d = ref.current;
    if (!d) return;
    if (open && !d.open) {
      d.showModal();
      void loadEngine().then(setEngine).catch(() => undefined);
    }
    if (!open && d.open) d.close();
  }, [open]);

  // a successful connection closes the dialog
  useEffect(() => {
    if (open && w.status === "connected") onClose();
  }, [open, w.status, onClose]);

  async function connect(id: string) {
    if (!engine) return;
    setBusy(id);
    try {
      await engine.connect(id);
    } catch {
      /* the store carries the message */
    } finally {
      setBusy(null);
    }
  }

  const searching = w.engine === "loading" || (w.engine === "ready" && !engine);
  return (
    <dialog ref={ref} className={styles.dlg} onClose={onClose} aria-labelledby="connect-title">
      <div className={styles.dlgIn}>
        <div className={styles.dlgHead}>
          <h2 id="connect-title">Connect a wallet</h2>
          <button type="button" className={styles.x} onClick={onClose} aria-label="Close">
            ×
          </button>
        </div>
        <p>Reading the app needs no wallet. Connect one to send owner actions. Only browser wallets that announce themselves are listed, and your wallet asks you before anything is signed.</p>
        {searching && <p role="status">Looking for wallets in this browser…</p>}
        {w.engine === "failed" && (
          <div className={styles.msg} data-kind="bad" role="alert">
            {w.error}
          </div>
        )}
        {engine && w.wallets.length > 0 && (
          <ul className={styles.list} aria-label="Wallets found">
            {w.wallets.map((x) => (
              <li key={x.id} className={styles.wallet}>
                {x.icon ? <img src={x.icon} alt="" width={40} height={40} /> : <span className={styles.ph} aria-hidden>{x.name.slice(0, 1)}</span>}
                <span>
                  <b>{x.name}</b>
                  {x.rdns && <small>{x.rdns}</small>}
                </span>
                <button type="button" className="btn btn-ghost" onClick={() => void connect(x.id)} disabled={busy !== null || w.status === "connecting"}>
                  {busy === x.id ? "Waiting…" : "Connect"}
                </button>
              </li>
            ))}
          </ul>
        )}
        {engine && w.wallets.length === 0 && !searching && (
          <div className={styles.msg} role="status">
            <b>No browser wallet found.</b> There is no QR code option on purpose: connecting needs no third-party account or project key. Install a browser wallet such as MetaMask or Rabby, reload this page, and it will appear here.
          </div>
        )}
        {w.error && w.engine !== "failed" && (
          <div className={styles.msg} data-kind="warn" role="alert">
            {w.error}
          </div>
        )}
        <p>
          New to this? <Link href="/app/start/" onClick={onClose}>Try it yourself</Link> explains what you need: the networks, the test tokens and where to get them.
        </p>
      </div>
    </dialog>
  );
}
