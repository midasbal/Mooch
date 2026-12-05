"use client";

import { AddressChip } from "@/components/ui/Chips";
import { Banner, ErrorState, Panel, Row, Rows, Skeleton, TokenAmount } from "@/components/ui/Kit";
import { Live } from "@/components/ui/Live";
import { StatePill } from "@/components/ui/StatePill";
import { ActionCard } from "@/components/wallet/ActionCard";
import { RoleBanners } from "@/components/wallet/RoleBanners";
import { coverDebtAction } from "@/lib/app/actions";
import { useVault, useBases, useWatcher } from "@/lib/app/hooks";
import { reserveState } from "@/lib/app/overview";
import { isSet } from "@/lib/app/roles";
import type { ResolvedPair } from "@/lib/app/pairs";
import { PageHeader, type HeaderLine } from "./PageHeader";
import { PairGate } from "./PairGate";
import { Unanswered } from "./OverviewParts";
import { OwnersDiffer } from "./OwnersDiffer";
import { OwnershipCards } from "./VaultForms";
import { RunwayGauge } from "./RunwayGauge";
import { FundReserveCard, PauseRetireCards, SetVaultCard, ThresholdsCard, TokensCard, WithdrawReserveCard } from "./WatcherForms";
import forms from "./vaultforms.module.css";
import styles from "./ownerpages.module.css";

const LINES: HeaderLine[] = ["The watcher runs on a", { before: "", mark: "reserve", after: "." }];

function Body({ pair }: { pair: ResolvedPair }) {
  const basesQ = useBases(pair);
  const vaultQ = useVault(pair, basesQ.bases);
  const watcherQ = useWatcher(pair);
  const w = watcherQ.data;
  if (watcherQ.isPending) return <Skeleton h={300} r={14} />;
  if (!w)
    return (
      <ErrorState title="Reactive Lasna did not answer" actions={<button type="button" className="btn btn-ghost" onClick={() => watcherQ.refetch()}>Retry now</button>}>
        <Unanswered source="lasna" />
        <br />
        The watcher's reserve and switches are read from the watcher itself, so none of its controls are shown until it answers.
      </ErrorState>
    );
  const owners = { owner: w.owner, pending: w.pendingOwner };
  const vOwners = { owner: vaultQ.data?.owner, pending: vaultQ.data?.pendingOwner };
  const s = reserveState(w);
  const pending = isSet(w.pendingOwner);
  return (
    <>
      <RoleBanners pair={pair} vault={vOwners} watcher={owners} />
      <OwnersDiffer vault={vOwners.owner} watcher={owners.owner} />
      {w.retired && <Banner kind="bad" title="The watcher is retired">Retiring is permanent. A retired watcher never reacts again, so nothing is mirrored. Only its reserve can be withdrawn.</Banner>}
      {w.paused && !w.retired && <Banner kind="warn" title="The watcher is paused">Leader swaps seen while it is paused are never replayed.</Banner>}
      <div className={styles.cols}>
        <Panel title="Reserve" note="The balance the system contract pays each reaction from">
          <div className={styles.stack}>
            <Rows>
              <Row label="Balance">{w.balance === undefined ? "unknown" : <Live text={String(w.balance)}><TokenAmount value={w.balance} decimals={18} symbol="lREACT" /></Live>}</Row>
              <Row label="Low mark">{w.reserveLow === undefined ? "unknown" : w.reserveLow === 0n ? "not set" : <TokenAmount value={w.reserveLow} decimals={18} symbol="lREACT" />}</Row>
              <Row label="Critical mark">{w.reserveCritical === undefined ? "unknown" : w.reserveCritical === 0n ? "not set" : <TokenAmount value={w.reserveCritical} decimals={18} symbol="lREACT" />}</Row>
            </Rows>
            {w.balance !== undefined && <RunwayGauge balance={w.balance} low={w.reserveLow} critical={w.reserveCritical} />}
            {s && <StatePill kind={s.kind}>{s.text}</StatePill>}
            <p className={styles.note}>The bar's right end is the larger of the balance and three times the low mark.</p>
          </div>
        </Panel>
        <Panel title="State" note="Read from the watcher">
          <Rows>
            <Row label="Running">{w.retired ? <StatePill kind="bad">Retired</StatePill> : w.paused ? <StatePill kind="warn">Paused</StatePill> : <StatePill kind="ok">Running</StatePill>}</Row>
            <Row label="Bound to the vault">{w.vault && !/^0x0+$/.test(w.vault) ? <span className={styles.addr}><AddressChip address={w.vault} chain="base" /></span> : "not bound"}</Row>
            <Row label="Follows the leader">{w.leader ? <span className={styles.addr}><AddressChip address={w.leader} chain="unichain" /></span> : "unknown"}</Row>
            <Row label="Callback gas request">{w.callbackGas === undefined ? "unknown" : w.callbackGas.toLocaleString("en-US")}</Row>
            <Row label="Watched tokens">{w.tokens ? `${w.tokens.length}` : "unknown"}</Row>
            <Row label="Owner">{w.owner ? <span className={styles.addr}><AddressChip address={w.owner} chain="lasna" /></span> : "unknown"}</Row>
            <Row label="Offered to">{pending ? <span className={styles.addr}><AddressChip address={w.pendingOwner!} chain="lasna" /></span> : "no offer is pending"}</Row>
          </Rows>
        </Panel>
      </div>
      <div className={styles.cols}>
        <Panel title="Fund the reserve" note="A plain transfer to the watcher's address">
          <div className={forms.stack}>
            <FundReserveCard pair={pair} w={w} owners={owners} />
            <WithdrawReserveCard pair={pair} w={w} owners={owners} />
          </div>
        </Panel>
        <Panel title="Marks and debt" note="Warnings, and the system contract's debt">
          <div className={forms.stack}>
            <ThresholdsCard pair={pair} w={w} owners={owners} />
            <ActionCard
              action={coverDebtAction(pair, "watcher")}
              owners={owners}
              title="System contract debt"
              state={<StatePill kind={w.systemDebt === undefined ? "warn" : w.systemDebt > 0n ? "bad" : "ok"}>{w.systemDebt === undefined ? "Unknown" : w.systemDebt > 0n ? "Debt owed" : "No debt"}</StatePill>}
              text="Payment is all or nothing, so a balance can look fine while swaps are not delivered. Covering the debt pays the whole of it from the watcher's own reserve."
              unavailable={w.systemDebt === 0n ? "There is no debt to cover." : undefined}
            >
              <Rows>
                <Row label="Debt">{w.systemDebt === undefined ? "unknown" : <TokenAmount value={w.systemDebt} decimals={18} symbol="lREACT" />}</Row>
              </Rows>
            </ActionCard>
          </div>
        </Panel>
      </div>
      <div className={styles.cols}>
        <Panel title="Pause and retire" note="The watcher's own switches">
          <PauseRetireCards pair={pair} w={w} owners={owners} />
        </Panel>
        <Panel title="Ownership" note="A transfer takes two steps: the owner offers, the new owner accepts">
          <OwnershipCards pair={pair} contract="watcher" owners={owners} />
        </Panel>
      </div>
      <Panel title="Watched tokens" note="The leader's tokens the watcher subscribes to">
        <TokensCard pair={pair} w={w} owners={owners} />
      </Panel>
      <SetVaultCard pair={pair} w={w} owners={owners} />
    </>
  );
}

export function Watcher() {
  return (
    <>
      <PageHeader label="the reserve" lines={LINES} />
      <div className={styles.body}>
        <PairGate>{(pair) => <Body pair={pair} />}</PairGate>
      </div>
    </>
  );
}
