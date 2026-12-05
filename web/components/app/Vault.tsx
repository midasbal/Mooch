"use client";

import { AddressChip } from "@/components/ui/Chips";
import { Banner, EmptyState, ErrorState, Panel, Row, Rows, Skeleton, TokenAmount } from "@/components/ui/Kit";
import { Live } from "@/components/ui/Live";
import { StatePill } from "@/components/ui/StatePill";
import { ActionCard } from "@/components/wallet/ActionCard";
import { RoleBanners } from "@/components/wallet/RoleBanners";
import { acceptOwnershipAction, coverDebtAction, setEnabledAction, setExitOnlyAction } from "@/lib/app/actions";
import { useBases, useVault, useWatcher } from "@/lib/app/hooks";
import { isSet } from "@/lib/app/roles";
import type { ResolvedPair } from "@/lib/app/pairs";
import { PageHeader, type HeaderLine } from "./PageHeader";
import { PairGate } from "./PairGate";
import { BasePanel, Unanswered } from "./OverviewParts";
import { useTokens } from "@/lib/app/hooks";
import styles from "./ownerpages.module.css";

const LINES: HeaderLine[] = ["The vault does what", { before: "", mark: "you", after: " set." }];

function Body({ pair }: { pair: ResolvedPair }) {
  const basesQ = useBases(pair);
  const vaultQ = useVault(pair, basesQ.bases);
  const watcherQ = useWatcher(pair);
  const locals = (vaultQ.data?.bases ?? []).map((b) => b.local).filter((x): x is NonNullable<typeof x> => !!x);
  const tokensQ = useTokens(locals);
  const v = vaultQ.data;
  const owners = { owner: v?.owner, pending: v?.pendingOwner };
  const wOwners = { owner: watcherQ.data?.owner, pending: watcherQ.data?.pendingOwner };

  if (vaultQ.isPending && basesQ.status !== "error") return <Skeleton h={300} r={14} />;
  if (!v)
    return (
      <ErrorState title="Base Sepolia did not answer" actions={<button type="button" className="btn btn-ghost" onClick={() => vaultQ.refetch()}>Retry now</button>}>
        <Unanswered source="base" />
        <br />
        The vault's switches and owner are read from the vault itself, so none of its controls are shown until it answers.
      </ErrorState>
    );
  const pending = isSet(v.pendingOwner);
  return (
    <>
      <RoleBanners pair={pair} vault={owners} watcher={wOwners} />
      {v.enabled === false && <Banner kind="warn" title="The vault is switched off">Nothing follows the leader, and exits are stopped too. Every control below stays usable.</Banner>}
      <div className={styles.cols}>
        <Panel title="Switches" note="Only the vault's owner can change them">
          <div className={styles.stack}>
            {v.enabled === undefined ? (
              <EmptyState title="The vault did not report its switch">Try again in a moment.</EmptyState>
            ) : (
              <ActionCard
                action={setEnabledAction(pair, !v.enabled)}
                owners={owners}
                title="Mirroring"
                state={<StatePill kind={v.enabled ? "ok" : "bad"}>{v.enabled ? "On" : "Frozen"}</StatePill>}
                text={v.enabled ? "The vault follows the leader's buys and sells. Freezing stops it, and stops exits too." : "The vault is switched off. Resuming lets it follow the leader again."}
              />
            )}
            {v.exitOnly === undefined ? null : (
              <ActionCard
                action={setExitOnlyAction(pair, !v.exitOnly)}
                owners={owners}
                title="Exit-only"
                state={<StatePill kind="info" quiet={!v.exitOnly}>{v.exitOnly ? "On" : "Off"}</StatePill>}
                text={v.exitOnly ? "No new buys. Sells still follow the leader." : "In exit-only mode the vault stops buying and keeps selling what the leader sells."}
                unavailable={v.enabled === false ? "The vault is frozen, so this has no effect until it is on." : undefined}
              />
            )}
          </div>
        </Panel>
        <Panel title="Debt" note="Anyone may pay it">
          <div className={styles.stack}>
            <ActionCard
              action={coverDebtAction(pair, "vault")}
              owners={owners}
              title="Callback proxy debt"
              state={<StatePill kind={v.proxyDebt === undefined ? "warn" : v.proxyDebt > 0n ? "bad" : "ok"}>{v.proxyDebt === undefined ? "Unknown" : v.proxyDebt > 0n ? "Debt owed" : "No debt"}</StatePill>}
              text="A delivery from Reactive that finds the vault without ETH leaves a debt, and the next delivery may not arrive until it is paid. Covering it pays the whole debt from the vault's own ETH."
              unavailable={v.proxyDebt === 0n ? "There is no debt to cover." : undefined}
            >
              <Rows>
                <Row label="Debt">{v.proxyDebt === undefined ? "unknown" : <Live text={String(v.proxyDebt)}><TokenAmount value={v.proxyDebt} decimals={18} symbol="ETH" /></Live>}</Row>
                <Row label="The vault's ETH">{v.ethBalance === undefined ? "unknown" : <Live text={String(v.ethBalance)}><TokenAmount value={v.ethBalance} decimals={18} symbol="ETH" /></Live>}</Row>
              </Rows>
            </ActionCard>
          </div>
        </Panel>
      </div>
      <Panel title="Ownership" note="A transfer takes two steps: the owner offers, the new owner accepts">
        <div className={styles.stack}>
          <Rows>
            <Row label="Owner"><span className={styles.addr}>{v.owner ? <AddressChip address={v.owner} chain="base" /> : "unknown"}</span></Row>
            <Row label="Offered to">{pending ? <span className={styles.addr}><AddressChip address={v.pendingOwner!} chain="base" /></span> : "no offer is pending"}</Row>
          </Rows>
          <ActionCard
            action={acceptOwnershipAction(pair, "vault")}
            owners={owners}
            title="Accept ownership"
            state={<StatePill kind={pending ? "info" : "info"} quiet={!pending}>{pending ? "An offer is waiting" : "No offer"}</StatePill>}
            text="Only the account that was offered ownership can accept. The watcher has its own owner and is accepted separately, on Reactive Lasna."
          />
        </div>
      </Panel>
      <p className={styles.note}>Limits, bands, bases, tokens and withdrawals are read below and become editable in the next release. Today the owner can switch mirroring and exit-only mode, pay a debt, and take over an offered ownership.</p>
      {basesQ.bases && basesQ.bases.length === 0 ? (
        <EmptyState title="No base asset is configured">Nothing can be mirrored until the owner configures one.</EmptyState>
      ) : (
        v.bases.map((b) => <BasePanel key={b.remote} b={b} tokens={tokensQ.data ?? {}} />)
      )}
    </>
  );
}

export function Vault() {
  return (
    <>
      <PageHeader label="your limits" lines={LINES} />
      <div className={styles.body}>
        <PairGate>{(pair) => <Body pair={pair} />}</PairGate>
      </div>
    </>
  );
}
