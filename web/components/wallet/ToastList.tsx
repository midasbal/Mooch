"use client";

import { useEffect } from "react";
import { HashChip } from "@/components/ui/Chips";
import { STAGES, closeTx, type Stage, type TxRecord } from "@/lib/wallet/tx";
import styles from "./wallet.module.css";

const NAMES: Record<Stage, string> = { signed: "Signed", submitted: "Sent", included: "Included", readback: "Read back", confirmed: "Confirmed" };

function Toast({ r }: { r: TxRecord }) {
  const done = r.stages.confirmed.state === "done";
  // a finished or failed toast leaves by itself after a while; a pending one stays
  useEffect(() => {
    if (!done && !r.failure) return;
    const t = setTimeout(() => closeTx(r.id), done ? 20_000 : 60_000);
    return () => clearTimeout(t);
  }, [done, r.failure, r.id]);
  return (
    <section className={styles.toast} aria-label={`Transaction: ${r.title}`}>
      <div className={styles.toastHead}>
        <b>
          {r.title}
          <small>{r.chainName}</small>
        </b>
        <button type="button" className={styles.x} style={{ margin: "-10px -10px 0 0" }} onClick={() => closeTx(r.id)} aria-label="Dismiss">
          ×
        </button>
      </div>
      <ol className={styles.steps}>
        {STAGES.map((s) => (
          <li key={s} className={styles.step} data-state={r.stages[s].state}>
            <i className={styles.mark} aria-hidden />
            <span>
              {NAMES[s]}
              <span className="sr">: {r.stages[s].state}</span>
            </span>
            <time>{r.stages[s].at !== undefined ? `${(r.stages[s].at! / 1000).toFixed(1)} s` : " "}</time>
          </li>
        ))}
      </ol>
      <div role="status" aria-live="polite">
        {r.failure && (
          <p className={styles.toastText}>
            <b>It stopped at {NAMES[r.failure.stage].toLowerCase()}.</b> {r.failure.reason}
          </p>
        )}
        {r.readBack && !r.failure && (
          <p className={styles.toastText}>
            <b>{r.readBack}</b>
          </p>
        )}
        {r.fee && <p className={styles.toastText}>{r.fee}</p>}
      </div>
      {r.hash && r.explorerUrl && (
        <div>
          <HashChip hash={r.hash} chain={r.chainName.startsWith("Reactive") ? "lasna" : "base"} />
        </div>
      )}
    </section>
  );
}

/** The transaction toasts, bottom right. Each stage lights when the real event happens. */
export default function ToastList({ txs }: { txs: TxRecord[] }) {
  return (
    <div className={styles.toasts}>
      {txs.map((t) => (
        <Toast key={t.id} r={t} />
      ))}
    </div>
  );
}
