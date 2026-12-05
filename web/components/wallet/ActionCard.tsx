"use client";

import { useEffect, useRef, useState, type ReactNode } from "react";
import { StatePill } from "@/components/ui/StatePill";
import type { ActionDef } from "@/lib/app/actions";
import { dryRunAs, gateFor, shortAddress, type Owners } from "@/lib/app/roles";
import { simulate, type SimResult } from "@/lib/app/write";
import { CHAINS } from "@/lib/deployments";
import { loadEngine, useWallet, type Engine } from "@/lib/wallet/store";
import { ConfirmDialog } from "./ConfirmDialog";
import { ConnectDialog } from "./ConnectDialog";
import styles from "./wallet.module.css";

/**
 * One owner action as a card: what it does, who may do it, why it is disabled when it is, a dry run that works without a wallet
 * ("simulated as the owner, nothing sent"), and the button that opens the confirm step. The dry run is eth_call through the app's own
 * RPC: it cannot send anything, and it is labelled that way.
 */
export function ActionCard({
  action,
  blocked,
  owners,
  title,
  state,
  text,
  unavailable,
  children,
}: {
  /** null while a form is not valid: the buttons say why they are off */
  action: ActionDef | null;
  owners: Owners;
  /** why there is no action yet (a form to fix) */
  blocked?: string;
  title: string;
  /** the current state of the thing this changes, as a pill */
  state?: ReactNode;
  text: string;
  /** a reason the action makes no sense right now (for example: there is no debt), beyond who may send it */
  unavailable?: string;
  children?: ReactNode;
}) {
  const w = useWallet();
  const [confirm, setConfirm] = useState(false);
  // a reconnect disconnects for a moment: the open confirm dialog keeps the account it was opened with, so it is not torn down and its message is not lost
  const lastAddress = useRef(w.address);
  if (w.address) lastAddress.current = w.address;
  const dialogAccount = w.address ?? (confirm ? lastAddress.current : undefined);
  const [connect, setConnect] = useState(false);
  const [engine, setEngine] = useState<Engine | null>(null);
  const [dry, setDry] = useState<{ label: string; res: SimResult } | { running: true } | { why: string } | null>(null);
  const [busy, setBusy] = useState(false);
  useEffect(() => {
    if (w.engine === "ready") void loadEngine().then(setEngine);
  }, [w.engine]);
  // a result belongs to the state it was run against: when the action itself changes, it goes
  useEffect(() => setDry(null), [action?.id, owners.owner, owners.pending, action?.args.length ? JSON.stringify(action.args, (_k, v) => (typeof v === "bigint" ? v.toString() : v)) : ""]);

  const gate = action ? gateFor(action, w, owners) : ({ state: "blocked", text: blocked ?? "Fill in the fields above." } as const);
  const chain = CHAINS[action?.chain ?? "base"];

  async function runDry() {
    if (!action) return;
    const who = dryRunAs(action, owners, w);
    if (!who.account) return setDry({ why: who.why ?? "Nothing to simulate." });
    setDry({ running: true });
    const res = await simulate(action, who.account);
    setDry({ label: who.label, res });
  }
  async function switchChain() {
    if (!engine) return;
    setBusy(true);
    try {
      await engine.switchTo((action?.chain ?? "base") as "base" | "lasna");
    } catch {
      /* refused: nothing changed */
    } finally {
      setBusy(false);
    }
  }

  const canSend = !!action && gate.state === "ok" && !unavailable;
  return (
    <div className={styles.card}>
      <div className={styles.cardHead}>
        <h3>{title}</h3>
        {state}
      </div>
      <p className={styles.cardText}>{text}</p>
      {children}
      <div className={styles.gate} role="status">
        {unavailable ? (
          <StatePill kind="info" quiet>
            {unavailable}
          </StatePill>
        ) : gate.state === "connect" ? (
          <>
            <StatePill kind="info" quiet>
              {action?.who === "owner" ? "Connect the owner's wallet to do this." : action?.who === "pendingOwner" ? "Connect the wallet that was offered ownership." : "Connect a wallet to do this."}
            </StatePill>
            <button type="button" className="btn btn-ghost" style={{ minHeight: 40 }} onClick={() => setConnect(true)}>
              Connect
            </button>
          </>
        ) : gate.state === "wrong-chain" ? (
          <>
            <StatePill kind="warn">
              This action needs {chain.name}. Your wallet is on {w.chainId === CHAINS.base.id ? CHAINS.base.name : w.chainId === CHAINS.lasna.id ? CHAINS.lasna.name : w.chainId === CHAINS.unichain.id ? CHAINS.unichain.name : `chain ${w.chainId ?? "unknown"}`}.
            </StatePill>
            {action?.chain === "lasna" && <span className="small">If your wallet does not know Reactive Lasna, we will ask it to add the network.</span>}
            <button type="button" className="btn btn-ghost" style={{ minHeight: 40 }} disabled={busy || !engine} onClick={() => void switchChain()}>
              Switch to {chain.name}
            </button>
          </>
        ) : gate.state === "blocked" ? (
          <StatePill kind="info" quiet>
            {gate.text}
          </StatePill>
        ) : (
          <StatePill kind="ok">Your wallet ({shortAddress(w.address)}) may do this.</StatePill>
        )}
      </div>
      <div className={styles.btns}>
        <button type="button" className="btn btn-accent" disabled={!canSend} aria-disabled={!canSend} onClick={() => setConfirm(true)}>
          {action?.button ?? "Review"}
        </button>
        <button type="button" className="btn btn-ghost" onClick={() => void runDry()} disabled={!action || "running" in (dry ?? {})}>
          Dry run
        </button>
      </div>
      {dry && (
        <div className={styles.result} data-kind={"res" in dry && !dry.res.ok ? "bad" : undefined} role="status" aria-live="polite">
          {"running" in dry ? (
            <span>Simulating…</span>
          ) : "why" in dry ? (
            <span>{dry.why}</span>
          ) : (
            <>
              <StatePill kind="info">Simulated {dry.label}. Nothing sent.</StatePill>
              {dry.res.ok ? (
                <span>It would succeed right now. Gas about {dry.res.gas.toLocaleString("en-US")}. {action?.effect}.</span>
              ) : (
                <>
                  <span>
                    It would revert: <b style={{ fontWeight: 500 }}>{dry.res.error.text}</b>
                  </span>
                  {dry.res.error.raw && (
                    <details>
                      <summary>Raw revert data</summary>
                      <small>{dry.res.error.raw}</small>
                    </details>
                  )}
                </>
              )}
              <span className="small">An eth_call through the app's own RPC against the current state. It cannot send anything, and the real result can differ if the state moves.</span>
            </>
          )}
        </div>
      )}
      {dialogAccount && action && <ConfirmDialog action={action} account={dialogAccount} open={confirm} onClose={() => setConfirm(false)} />}
      <ConnectDialog open={connect} onClose={() => setConnect(false)} />
    </div>
  );
}
