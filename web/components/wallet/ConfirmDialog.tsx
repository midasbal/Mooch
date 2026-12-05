"use client";

import { useEffect, useId, useRef, useState } from "react";
import { AddressChip } from "@/components/ui/Chips";
import { Skeleton } from "@/components/ui/Kit";
import { StatePill } from "@/components/ui/StatePill";
import type { ActionDef } from "@/lib/app/actions";
import type { DecodedError } from "@/lib/app/errors";
import { estimateFee, feeText, simulate, submit, type FeeEstimate } from "@/lib/app/write";
import { CHAINS } from "@/lib/deployments";
import { loadEngine } from "@/lib/wallet/store";
import type { Address } from "viem";
import styles from "./wallet.module.css";

type Sim = { state: "running" } | { state: "ok"; gas: bigint; fee?: FeeEstimate } | { state: "revert"; error: DecodedError };

/**
 * The confirm step (APP-plan 3.10 step 4): what is about to happen, to which contract on which chain, the arguments in plain words and
 * raw, what the simulation says right now, the estimated fee, and for a dangerous action the confirmation it needs. A native dialog.
 * The wallet then asks for the signature; if it is refused, this dialog stays open and says so.
 */
export function ConfirmDialog({ action, account, open, onClose }: { action: ActionDef; account: Address; open: boolean; onClose: () => void }) {
  const ref = useRef<HTMLDialogElement>(null);
  // the page rebuilds `action` on every poll; the dialog keeps the one it was opened with, and restarts only for another action or account
  const actionRef = useRef(action);
  actionRef.current = action;
  const uid = useId();
  const [sim, setSim] = useState<Sim>({ state: "running" });
  const [checked, setChecked] = useState(false);
  const [typed, setTyped] = useState("");
  const [sending, setSending] = useState(false);
  const [refusal, setRefusal] = useState<{ text: string; unauthorized: boolean } | null>(null);
  const [reconnecting, setReconnecting] = useState(false);

  // the dialog opens and closes with `open`
  useEffect(() => {
    const d = ref.current;
    if (!d) return;
    if (open && !d.open) {
      d.showModal();
      setChecked(false);
      setTyped("");
      setRefusal(null);
      setSending(false);
    }
    if (!open && d.open) d.close();
  }, [open]);

  // the simulation runs when it opens, and again for another action or another account (a reconnect can change the account)
  useEffect(() => {
    if (!open) return;
    setSim({ state: "running" });
    let live = true;
    void (async () => {
      const act = actionRef.current;
      const r = await simulate(act, account);
      if (!live) return;
      if (!r.ok) return setSim({ state: "revert", error: r.error });
      setSim({ state: "ok", gas: r.gas });
      try {
        const fee = await estimateFee(act, r.gas);
        if (live) setSim({ state: "ok", gas: r.gas, fee });
      } catch {
        /* the fee line says it could not be estimated */
      }
    })();
    return () => {
      live = false;
    };
  }, [open, action.id, account]);

  const confirmed = action.danger === "plain" || (action.danger === "checkbox" && checked) || (action.danger === "typed" && typed.trim().toLowerCase() === action.typed);
  const canSend = sim.state === "ok" && confirmed && !sending;

  async function reconnect() {
    setReconnecting(true);
    try {
      const engine = await loadEngine();
      await engine.reauthorize();
      setRefusal({ text: "Your wallet is connected again. Nothing was sent yet: confirm to try again.", unauthorized: false });
    } catch {
      setRefusal({ text: "The wallet did not reconnect. Nothing was sent. You can try again, or close this and connect from the pill.", unauthorized: true });
    } finally {
      setReconnecting(false);
    }
  }

  async function send() {
    setSending(true);
    setRefusal(null);
    try {
      const engine = await loadEngine();
      const gas = sim.state === "ok" ? (sim.gas * 12n) / 10n : undefined; // 20 percent headroom over the estimate
      const r = await submit(action, engine, account, gas);
      if (r.ok) onClose();
      else setRefusal({ text: r.message, unauthorized: r.unauthorized });
    } catch {
      setRefusal({ text: "The wallet could not be reached. Nothing was sent.", unauthorized: false });
    } finally {
      setSending(false);
    }
  }

  const chain = CHAINS[action.chain];
  return (
    <dialog ref={ref} className={styles.dlg} onClose={onClose} aria-labelledby={`${uid}-t`}>
      <div className={styles.dlgIn}>
        <div className={styles.dlgHead}>
          <h2 id={`${uid}-t`}>{action.title}</h2>
          <button type="button" className={styles.x} onClick={onClose} aria-label="Close">
            ×
          </button>
        </div>
        <p>{action.consequence}</p>
        <dl className={styles.kv}>
          <div>
            <dt>Contract</dt>
            <dd>
              {action.kind === "create" ? <span>A new {action.contract}, created by this transaction on {chain.name}</span> : <AddressChip address={action.address} chain={action.chain} label={`${action.contract} on ${chain.name}`} />}
            </dd>
          </div>
          <div>
            <dt>Call</dt>
            <dd>
              {action.kind === "create" ? <span className={styles.code}>constructor, then the creation code</span> : <span className={styles.code}>{action.fn}({action.args.map(String).join(", ")})</span>}
              <br />
              {action.argsText.map((t) => (
                <span key={t} className="small">
                  {t}
                </span>
              ))}
            </dd>
          </div>
          <div>
            <dt>What changes</dt>
            <dd>{action.effect}</dd>
          </div>
          <div>
            <dt>Simulation</dt>
            <dd>
              {sim.state === "running" ? (
                <Skeleton w="70%" h={16} />
              ) : sim.state === "ok" ? (
                <StatePill kind="ok">It would succeed now (gas about {sim.gas.toLocaleString("en-US")})</StatePill>
              ) : (
                <>
                  <StatePill kind="bad">It would revert. Nothing will be sent.</StatePill>
                  <br />
                  <span>{sim.error.text}</span>
                  {sim.error.raw && <small className="small"> {sim.error.raw.slice(0, 74)}</small>}
                </>
              )}
            </dd>
          </div>
          <div>
            <dt>Estimated fee</dt>
            <dd>
              {sim.state === "ok" && sim.fee ? (
                <>
                  {feeText(sim.fee)} <small className="small">(estimate: gas estimate times the node's gas price{action.chain === "lasna" ? "; your wallet's own preview for Lasna may differ" : ""})</small>
                </>
              ) : sim.state === "ok" ? (
                "reading the gas price…"
              ) : (
                "not estimated"
              )}
            </dd>
          </div>
        </dl>

        {action.danger === "checkbox" && (
          <div className={styles.confirmRow}>
            <label>
              <input type="checkbox" checked={checked} onChange={(e) => setChecked(e.target.checked)} />
              <span>I understand: {action.consequence}</span>
            </label>
          </div>
        )}
        {action.danger === "typed" && (
          <div className={styles.confirmRow}>
            <label htmlFor={`${uid}-typed`} style={{ minHeight: 0 }}>
              Type <b>&nbsp;{action.typed}&nbsp;</b> to confirm
            </label>
            <input id={`${uid}-typed`} type="text" value={typed} onChange={(e) => setTyped(e.target.value)} autoComplete="off" spellCheck={false} autoCapitalize="off" />
          </div>
        )}
        {refusal && (
          <div className={styles.msg} data-kind="warn" role="alert">
            {refusal.text}
            {refusal.unauthorized && (
              <div style={{ marginTop: 10 }}>
                <button type="button" className="btn btn-ghost" style={{ minHeight: 44 }} disabled={reconnecting} onClick={() => void reconnect()}>
                  {reconnecting ? "Waiting for your wallet…" : "Reconnect your wallet"}
                </button>
              </div>
            )}
          </div>
        )}
        {sending && !refusal && <p role="status">Waiting for your wallet. Check it for a signature request.</p>}
        <div className={styles.actions}>
          <button type="button" className="btn btn-ghost" onClick={onClose}>
            Cancel
          </button>
          <button type="button" className="btn btn-accent" onClick={() => void send()} disabled={!canSend}>
            {sending ? "Waiting for your wallet…" : "Confirm and sign"}
          </button>
        </div>
        <p style={{ fontSize: 12.5 }}>Your wallet asks for the signature next. Nothing is sent until you sign.</p>
      </div>
    </dialog>
  );
}
