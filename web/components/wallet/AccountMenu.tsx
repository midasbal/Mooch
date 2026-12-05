"use client";

import { useEffect, useState } from "react";
import { CopyButton } from "@/components/CopyButton";
import { Popover } from "@/components/ui/Popover";
import { StatePill } from "@/components/ui/StatePill";
import { shortAddress } from "@/lib/app/roles";
import { CHAINS, addressUrl, type ChainKey } from "@/lib/deployments";
import { loadEngine, useWallet, type Engine } from "@/lib/wallet/store";
import styles from "./wallet.module.css";

const chainOf = (id?: number): ChainKey | undefined => (Object.keys(CHAINS) as ChainKey[]).find((k) => CHAINS[k].id === id);

/** The connected wallet in the pill: its address, and a menu with its chain, the switch actions and Disconnect. */
export default function AccountMenu() {
  const w = useWallet();
  const [engine, setEngine] = useState<Engine | null>(null);
  const [busy, setBusy] = useState(false);
  useEffect(() => {
    if (w.engine === "ready") void loadEngine().then(setEngine);
  }, [w.engine]);
  if (!w.address) return null;
  const here = chainOf(w.chainId);
  const known = !!here;
  async function switchTo(c: ChainKey) {
    if (!engine) return;
    setBusy(true);
    try {
      await engine.switchTo(c);
    } catch {
      /* the wallet refused or closed the prompt: nothing changed */
    } finally {
      setBusy(false);
    }
  }
  return (
    <Popover
      panelLabel="Your wallet"
      align="right"
      buttonClassName={`btn btn-ghost ${styles.btn}`}
      button={
        <>
          <i className={styles.dot} data-wrong={known ? undefined : "true"} aria-hidden />
          <span className={styles.addr}>{shortAddress(w.address)}</span>
        </>
      }
      buttonLabel={`Wallet menu, connected as ${w.address}`}
    >
      <div className={styles.account}>
        <h3>{w.walletName ?? "Your wallet"}</h3>
        <dl className={styles.kv}>
          <div>
            <dt>Account</dt>
            <dd>
              <a href={addressUrl("base", w.address)} target="_blank" rel="noopener noreferrer" className={styles.addr}>
                {shortAddress(w.address)}
              </a>{" "}
              <CopyButton value={w.address} label="Copy" ariaLabel={`Copy your address ${w.address}`} />
            </dd>
          </div>
          <div>
            <dt>Your wallet is on</dt>
            <dd>{here ? CHAINS[here].name : `an unlisted chain (${w.chainId ?? "unknown"})`}</dd>
          </div>
        </dl>
        <div style={{ display: "grid", gap: 8 }}>
          {(["base", "lasna"] as ChainKey[]).map((c) => (
            <button key={c} type="button" className="btn btn-ghost" disabled={busy || here === c || !engine} onClick={() => void switchTo(c)}>
              {here === c ? `On ${CHAINS[c].name}` : `Switch to ${CHAINS[c].name}`}
            </button>
          ))}
          <p style={{ margin: 0, fontSize: 12.5, color: "var(--muted-small)" }}>
            If your wallet does not know Reactive Lasna, it is asked to add the network first. The app's numbers do not depend on which chain your wallet is on.
          </p>
          <button type="button" className="btn btn-ghost" onClick={() => void engine?.disconnect()}>
            Disconnect
          </button>
        </div>
        {!known && <StatePill kind="warn">This chain is not one the app uses</StatePill>}
      </div>
    </Popover>
  );
}
