"use client";

import { useState } from "react";
import type { Address } from "viem";
import { StatePill } from "@/components/ui/StatePill";
import { ActionCard } from "@/components/wallet/ActionCard";
import { FormGrid, TextField } from "@/components/wallet/Fields";
import { addTokenAction, fundValueAction, pauseAction, removeWatchedTokenAction, retireAction, setThresholdsAction, setVaultAction, unpauseAction, withdrawReserveAction } from "@/lib/app/actions-owner";
import { amount } from "@/lib/app/format";
import type { ResolvedPair } from "@/lib/app/pairs";
import { shortAddress, type Owners } from "@/lib/app/roles";
import type { WatcherSnapshot } from "@/lib/app/reads";
import { parseAmount, validateThresholds } from "@/lib/app/validate";
import { tokenName } from "@/lib/app/describe";
import { parseAddress, toInput } from "./forms.shared";
import { RunwayGauge } from "./RunwayGauge";
import styles from "./vaultforms.module.css";

/** Top the reserve up by a plain transfer of lREACT to the watcher's own address (never through the system contract). */
export function FundReserveCard({ pair, w, owners }: { pair: ResolvedPair; w: WatcherSnapshot; owners: Owners }) {
  const [s, setS] = useState("");
  const p = s.trim() === "" ? null : parseAmount(s, 18, "lREACT");
  const v = p && "value" in p && p.value > 0n ? p.value : null;
  const preview = v !== null && w.balance !== undefined ? w.balance + v : null;
  return (
    <ActionCard action={v !== null ? fundValueAction(pair, "watcher", v) : null} blocked={p && "error" in p ? "Fix the field above first." : "Enter an amount."} owners={owners} title="Top up the reserve" text="A plain transfer of lREACT from your wallet to the watcher's address, which is fixed. Do not fund it through the system contract's depositTo: that credit is not in the watcher's balance, so the reserve warning cannot see it.">
      <TextField label="Amount" unit="lREACT" inputMode="decimal" value={s} onChange={setS} error={p && "error" in p ? p.error : undefined} hint={`To ${shortAddress(pair.watcher)} on Reactive Lasna. The reserve is ${w.balance !== undefined ? amount(w.balance, 18, 6).short : "unknown"} lREACT now.`} />
      {w.balance !== undefined && <RunwayGauge balance={w.balance} low={w.reserveLow} critical={w.reserveCritical} preview={preview} />}
    </ActionCard>
  );
}

export function ThresholdsCard({ pair, w, owners }: { pair: ResolvedPair; w: WatcherSnapshot; owners: Owners }) {
  const [low, setLow] = useState<string | null>(null);
  const [crit, setCrit] = useState<string | null>(null);
  const lv = low ?? (w.reserveLow !== undefined ? toInput(w.reserveLow, 18) : "");
  const cv = crit ?? (w.reserveCritical !== undefined ? toInput(w.reserveCritical, 18) : "");
  const r = validateThresholds(lv, cv);
  const errors = "errors" in r ? r.errors : {};
  const unchanged = "value" in r && r.value.low === w.reserveLow && r.value.critical === w.reserveCritical;
  const action = "value" in r && !unchanged ? setThresholdsAction(pair, r.value.low, r.value.critical) : null;
  return (
    <ActionCard action={action} blocked={"errors" in r ? "Fix the fields marked above first." : "These are the marks already set."} owners={owners} title="Reserve marks" text="Two warning levels for the reserve. The watcher raises a ReserveLow event when its balance falls under a mark, at its next reaction. A warning is only an event: nobody is told unless they watch for it." state={<StatePill kind="info" quiet>{w.reserveLow === undefined ? "Unknown" : w.reserveLow === 0n ? "Not set" : `Low ${amount(w.reserveLow, 18, 6).short}`}</StatePill>}>
      <FormGrid cols={2}>
        <TextField label="Low mark" unit="lREACT" inputMode="decimal" value={lv} onChange={setLow} error={errors.low} hint="0 turns the mark off." />
        <TextField label="Critical mark" unit="lREACT" inputMode="decimal" value={cv} onChange={setCrit} error={errors.critical} hint="Not above the low mark." />
      </FormGrid>
      {w.balance !== undefined && <RunwayGauge balance={w.balance} low={"value" in r ? r.value.low : w.reserveLow} critical={"value" in r ? r.value.critical : w.reserveCritical} />}
    </ActionCard>
  );
}

export function WithdrawReserveCard({ pair, w, owners }: { pair: ResolvedPair; w: WatcherSnapshot; owners: Owners }) {
  const [s, setS] = useState("");
  const bal = w.balance ?? 0n;
  const p = s.trim() === "" ? null : parseAmount(s, 18, "lREACT");
  const over = p && "value" in p && p.value > bal;
  const err = p && "error" in p ? p.error : over ? `The reserve holds only ${amount(bal, 18, 18).full} lREACT.` : p && "value" in p && p.value === 0n ? "Enter more than zero." : undefined;
  const v = p && "value" in p && p.value > 0n && !over ? p.value : null;
  return (
    <ActionCard action={v !== null ? withdrawReserveAction(pair, v, bal) : null} blocked={err ? "Fix the field above first." : "Enter an amount."} owners={owners} title="Withdraw from the reserve" text="Sends lREACT from the watcher to the owner. The reserve is what each reaction is paid from, so taking it out shortens how long the watcher can follow.">
      <TextField label="Amount" unit="lREACT" inputMode="decimal" value={s} onChange={setS} error={err} hint={`The reserve holds ${amount(bal, 18, 6).short} lREACT.`} action={<button type="button" className="btn btn-ghost" style={{ minHeight: 44 }} onClick={() => setS(toInput(bal, 18))}>All of it</button>} />
      {w.balance !== undefined && <RunwayGauge balance={bal} low={w.reserveLow} critical={w.reserveCritical} preview={v !== null ? bal - v : null} />}
    </ActionCard>
  );
}

export function PauseRetireCards({ pair, w, owners }: { pair: ResolvedPair; w: WatcherSnapshot; owners: Owners }) {
  return (
    <div className={styles.stack}>
      {w.paused ? (
        <ActionCard action={unpauseAction(pair)} owners={owners} title="Paused" state={<StatePill kind="warn">Paused</StatePill>} text="While paused the watcher requests no callbacks. Unpausing lets it follow the leader again from here." unavailable={w.retired ? "The watcher is retired, so it cannot be unpaused." : undefined} />
      ) : (
        <ActionCard action={pauseAction(pair)} owners={owners} title="Running" state={<StatePill kind={w.retired ? "bad" : "ok"}>{w.retired ? "Retired" : "Running"}</StatePill>} text="Pausing stops the watcher requesting callbacks. Swaps the leader makes while it is paused are never replayed." unavailable={w.retired ? "The watcher is retired: it cannot be paused or unpaused." : undefined} />
      )}
      <ActionCard action={retireAction(pair)} owners={owners} title="Retire the watcher" state={<StatePill kind={w.retired ? "bad" : "info"} quiet={!w.retired}>{w.retired ? "Retired, permanently" : "Not retired"}</StatePill>} text="Retiring is permanent. A retired watcher unsubscribes from everything and never reacts again, and only its reserve can be withdrawn." unavailable={w.retired ? "The watcher is already retired. That is permanent." : undefined} />
    </div>
  );
}

export function TokensCard({ pair, w, owners }: { pair: ResolvedPair; w: WatcherSnapshot; owners: Owners }) {
  const [s, setS] = useState("");
  const a = parseAddress(s);
  const v = a && "value" in a ? a.value : undefined;
  const watched = (w.tokens ?? []) as readonly Address[];
  const already = !!v && watched.some((t) => t.toLowerCase() === v.toLowerCase());
  const err = a && "error" in a ? a.error : already ? "That token is already watched." : undefined;
  return (
    <div className={styles.stack}>
      <ul className={styles.list}>
        {watched.map((t) => (
          <li key={t} className={styles.item}>
            <div>
              <h4>{tokenName(t)}</h4>
              <p>{t}</p>
            </div>
            <ActionCard action={watched.length > 1 ? removeWatchedTokenAction(pair, t, tokenName(t)) : null} blocked="The watcher must watch at least one token." owners={owners} title={`Stop watching ${tokenName(t)}`} text="The leader's swaps of this token are no longer seen." unavailable={w.retired ? "The watcher is retired." : undefined} />
          </li>
        ))}
        {watched.length === 0 && <li className={styles.small}>No token is watched.</li>}
      </ul>
      <ActionCard action={v && !err && !w.retired ? addTokenAction(pair, v) : null} blocked={w.retired ? "The watcher is retired." : err ? "Fix the field above first." : "Enter the token's address."} owners={owners} title="Watch another token" text="Subscribes to the leader's transfers of a token on Unichain. Each swap that touches it costs reserve, and the vault must also be configured for it.">
        <TextField label="Token on the leader's chain (Unichain Sepolia)" value={s} onChange={setS} placeholder="0x…" error={err} />
      </ActionCard>
    </div>
  );
}

/** Binding is shown only on a watcher that has no vault yet: a bound watcher cannot be re-bound. */
export function SetVaultCard({ pair, w, owners }: { pair: ResolvedPair; w: WatcherSnapshot; owners: Owners }) {
  const [s, setS] = useState("");
  const a = parseAddress(s);
  const v = a && "value" in a ? a.value : undefined;
  if (w.vault && !/^0x0+$/.test(w.vault)) return null;
  return (
    <ActionCard action={v ? setVaultAction(pair, v) : null} blocked={a && "error" in a ? "Fix the field above first." : "Enter the vault's address."} owners={owners} title="Bind to a vault" state={<StatePill kind="warn">Not bound</StatePill>} text="This watcher has no vault, so it requests no callbacks. Binding is permanent and can be done once. The vault must already accept this watcher as its callback sender.">
      <TextField label="Vault on Base Sepolia" value={s} onChange={setS} placeholder="0x…" error={a && "error" in a ? a.error : undefined} hint="The address cannot be changed after this." />
    </ActionCard>
  );
}
