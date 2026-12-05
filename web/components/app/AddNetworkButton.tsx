"use client";

import { useState } from "react";
import { addNetwork, findWallets, type Announced } from "@/lib/wallet/addNetwork";
import type { ChainKey } from "@/lib/deployments";
import { CHAINS } from "@/lib/deployments";
import styles from "./start.module.css";

type State =
  | { s: "idle" }
  | { s: "looking" }
  | { s: "none" }
  | { s: "choose"; wallets: Announced[] }
  | { s: "asking"; name: string }
  | { s: "done"; name: string }
  | { s: "failed"; message: string };

/** Asks a browser wallet to add the network. Several wallets: the visitor picks one. None: it says so. */
export function AddNetworkButton({ chain }: { chain: ChainKey }) {
  const [st, setSt] = useState<State>({ s: "idle" });

  async function ask(w: Announced) {
    setSt({ s: "asking", name: w.name });
    const r = await addNetwork(w, chain);
    setSt(r.ok ? { s: "done", name: w.name } : { s: "failed", message: r.message });
  }
  async function start() {
    setSt({ s: "looking" });
    const ws = await findWallets();
    if (ws.length === 0) setSt({ s: "none" });
    else if (ws.length === 1) void ask(ws[0]);
    else setSt({ s: "choose", wallets: ws });
  }

  return (
    <div className={styles.add}>
      <button type="button" className="btn btn-ghost" onClick={() => void start()} disabled={st.s === "looking" || st.s === "asking"}>
        {st.s === "asking" ? `Waiting for ${st.name}…` : `Add ${CHAINS[chain].name} to your wallet`}
      </button>
      <div role="status" aria-live="polite" className={styles.addNote}>
        {st.s === "looking" && "Looking for wallets…"}
        {st.s === "none" && "No browser wallet found. Install one such as MetaMask or Rabby, reload this page, and try again."}
        {st.s === "choose" && (
          <>
            Which wallet?{" "}
            {st.wallets.map((w) => (
              <button key={w.rdns} type="button" className="btn btn-ghost" style={{ minHeight: 40, marginRight: 8 }} onClick={() => void ask(w)}>
                {w.name}
              </button>
            ))}
          </>
        )}
        {st.s === "done" && `${st.name} was asked to add ${CHAINS[chain].name}. If it was already there, nothing changed. Nothing was sent to any chain.`}
        {st.s === "failed" && st.message}
      </div>
    </div>
  );
}
