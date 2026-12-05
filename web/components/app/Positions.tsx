"use client";

import { useState } from "react";
import type { Address } from "viem";
import { Banner, EmptyState, ErrorState, Panel, Skeleton, StatStrip, StatTile, TileSkeleton, TokenAmount } from "@/components/ui/Kit";
import { LastRead, Live } from "@/components/ui/Live";
import { StatePill } from "@/components/ui/StatePill";
import { amount } from "@/lib/app/format";
import { useConfigured, useLeaderSide, usePositions } from "@/lib/app/hooks-positions";
import { ActionNotice } from "./OwnerSection";
import type { ResolvedPair } from "@/lib/app/pairs";
import { BASE_MS } from "@/lib/app/poll";
import type { BasePosition, LeaderSide, TokenPosition } from "@/lib/app/positions";
import { shortAddr } from "@/lib/css";
import { PageHeader, type HeaderLine } from "./PageHeader";
import { PairGate } from "./PairGate";
import { Unanswered } from "./OverviewParts";
import styles from "./positions.module.css";

const LINES: HeaderLine[] = [{ before: "What the vault ", mark: "holds", after: "." }];

function Cell({ v, d, s }: { v: bigint | undefined; d: number | undefined; s?: string }) {
  if (v === undefined || d === undefined) return <>unknown</>;
  return <TokenAmount value={v} decimals={d} symbol={s} />;
}

function valueIn(base: BasePosition, t: TokenPosition): bigint | undefined {
  // tokens held, priced in the base asset at the pool's spot price: indicative only
  if (t.held === undefined || !t.price?.wad || t.price.wad === 0n) return undefined;
  return (t.held * 10n ** 18n) / t.price.wad;
}

function TokenTable({ base, leader, indicative }: { base: BasePosition; leader: LeaderSide | undefined; indicative: boolean }) {
  const bs = base.symbol ?? shortAddr(base.local ?? base.remote);
  return (
    <table className={styles.table}>
      <caption className="sr">Tokens held against {bs}</caption>
      <thead>
        <tr>
          <th scope="col">Token</th>
          <th scope="col">Vault holds</th>
          <th scope="col">Cost basis</th>
          <th scope="col">Tracked leader position</th>
          <th scope="col">Leader holds</th>
          <th scope="col">Exit backlog</th>
          <th scope="col">Pool price</th>
          {indicative && <th scope="col">Indicative value</th>}
        </tr>
      </thead>
      <tbody>
        {base.tokens.map((t) => {
          const d = t.decimals;
          const real = leader?.balances[t.remote.toLowerCase()];
          const mismatch = t.held !== undefined && t.inventory !== undefined && t.held !== t.inventory;
          const val = valueIn(base, t);
          return (
            <tr key={t.remote}>
              <td data-label="Token">
                <span className={styles.tok}>{t.symbol ?? (t.local ? shortAddr(t.local) : shortAddr(t.remote))}</span>
                <small>{t.active === false ? "Removed from the vault" : `against ${bs}`}</small>
              </td>
              <td data-label="Vault holds">
                <Live text={String(t.held)}>
                  <Cell v={t.held} d={d} s={t.symbol} />
                </Live>
                {mismatch && (
                  <small>
                    <StatePill kind="warn">The vault counts {amount(t.inventory!, d ?? 18, 6).short}</StatePill>
                  </small>
                )}
              </td>
              <td data-label="Cost basis">
                <Cell v={t.costBasis} d={base.decimals} s={bs} />
              </td>
              <td data-label="Tracked leader position">
                <Cell v={t.leaderPosition} d={d} s={t.symbol} />
              </td>
              <td data-label="Leader holds">{leader ? real !== undefined ? <Cell v={real} d={d} s={t.symbol} /> : "unknown" : "reading"}</td>
              <td data-label="Exit backlog">
                {t.backlog === undefined ? "unknown" : t.backlog > 0n ? <StatePill kind="warn">{amount(t.backlog, d ?? 18, 6).short}</StatePill> : "0"}
              </td>
              <td data-label="Pool price">
                {!t.pool || !t.pool.active ? (
                  <StatePill kind="info" muted>No pool configured</StatePill>
                ) : t.price?.tokenPerBase ? (
                  <>
                    {t.price.tokenPerBase}
                    <small>{t.symbol ?? "token"} per {bs}, fee {t.pool.fee.toLocaleString("en-US")}</small>
                  </>
                ) : t.price ? (
                  <StatePill kind="warn">Pool not initialized</StatePill>
                ) : (
                  <span>unavailable</span>
                )}
              </td>
              {indicative && (
                <td data-label="Indicative value">
                  {val === undefined ? "unknown" : <TokenAmount value={val} decimals={base.decimals ?? 18} symbol={bs} />}
                  <small>before slippage and fees</small>
                </td>
              )}
            </tr>
          );
        })}
      </tbody>
    </table>
  );
}

function Body({ pair }: { pair: ResolvedPair }) {
  const cfg = useConfigured(pair);
  const pos = usePositions(pair, cfg.bases, cfg.tokens);
  const lead = useLeaderSide(pair, cfg.tokens);
  const [indicative, setIndicative] = useState(false);

  if (cfg.error)
    return (
      <ErrorState title="Could not read this vault's configuration" actions={<button type="button" className="btn btn-ghost" onClick={() => cfg.refetch()}>Try again</button>}>
        The bases and tokens of this vault come from its history on Blockscout, which did not answer.
      </ErrorState>
    );
  if (cfg.bases && cfg.bases.length === 0)
    return (
      <EmptyState title="No base asset is configured">The vault holds nothing it can trade until the owner configures a base asset and a token.</EmptyState>
    );
  if (pos.isPending || !cfg.bases)
    return (
      <>
        <StatStrip label="Loading the positions">
          <TileSkeleton label="Realized result" />
          <TileSkeleton label="Cost basis" />
          <TileSkeleton label="Base asset held" />
        </StatStrip>
        <Skeleton h={220} r={14} />
      </>
    );
  if (!pos.data)
    return (
      <ErrorState title="Base Sepolia did not answer" actions={<button type="button" className="btn btn-ghost" onClick={() => pos.refetch()}>Retry now</button>}>
        <Unanswered source="base" />
      </ErrorState>
    );
  const d = pos.data;
  const empty = d.bases.every((b) => (b.held ?? 0n) === 0n && b.tokens.every((t) => (t.held ?? 0n) === 0n));
  const backlog = d.bases.some((b) => b.tokens.some((t) => (t.backlog ?? 0n) > 0n));
  const untracked = d.bases.some((b) => b.tokens.some((t) => t.leaderPosition !== undefined && lead.data?.balances[t.remote.toLowerCase()] !== undefined && lead.data.balances[t.remote.toLowerCase()]! > t.leaderPosition));
  return (
    <>
      {lead.isError && !lead.data && (
        <Banner kind="warn" title="The leader's side did not answer" action={<button type="button" className="btn btn-ghost" onClick={() => lead.refetch()}>Retry now</button>}>
          <Unanswered source="unichain" />
        </Banner>
      )}
      {backlog && <Banner kind="warn" title="An exit could not complete">The vault has a backlog of tokens it tried to sell and could not. Check the Activity page for the skip that explains it.</Banner>}
      {d.bases.map((b) => {
        const bs = b.symbol ?? shortAddr(b.local ?? b.remote);
        const pnl = b.realizedPnl;
        return (
          <section key={b.remote} className={styles.body} style={{ marginTop: 0 }} aria-label={`Positions against ${bs}`}>
            <StatStrip label={`Result against ${bs}`}>
              <StatTile
                label="Realized result"
                value={pnl === undefined ? "Unknown" : <Live text={String(pnl)}><TokenAmount value={pnl} decimals={b.decimals ?? 18} symbol={bs} /></Live>}
                state={pnl === undefined ? undefined : <StatePill kind="info" quiet>{pnl === 0n ? "Nothing realized" : pnl < 0n ? "A loss" : "A gain"}</StatePill>}
                sub="From the vault's own accounting. A loss includes swap fees."
                foot={<LastRead at={d.readAt} everyMs={BASE_MS.base} failing={pos.isError} />}
              />
              <StatTile label="Cost basis" value={<Cell v={b.totalCostBasis} d={b.decimals} s={bs} />} sub="What the tokens still held were bought for." />
              <StatTile label={`${bs} held`} value={<Live text={String(b.held)}><Cell v={b.held} d={b.decimals} s={bs} /></Live>} sub="The vault's real balance of the base asset." />
            </StatStrip>
            {b.active === false ? (
              <EmptyState title="This base is not active">The vault lists it as removed, so no new position is opened against it.</EmptyState>
            ) : b.tokens.length === 0 ? (
              <EmptyState title="No token is configured against this base">Nothing can be mirrored until the owner configures one.</EmptyState>
            ) : (
              <Panel title={`Tokens against ${bs}`} note={`Read at Base block ${d.block.toString()}`}>
                <div className={styles.tableWrap}>
                  <TokenTable base={b} leader={lead.data} indicative={indicative} />
                </div>
                <label className={styles.toggle}>
                  <input type="checkbox" checked={indicative} onChange={(e) => setIndicative(e.target.checked)} />
                  Show an indicative value (before slippage and fees)
                </label>
              </Panel>
            )}
          </section>
        );
      })}
      {empty && <EmptyState title="The vault holds nothing yet">Fund it with the base asset to let it follow the leader. Funding is a plain transfer to the vault's address.</EmptyState>}
      <ActionNotice pair={pair} bases={d.bases} remotes={d.bases.map((b) => b.remote)} />
      <Panel title="What to keep in mind">
        <ul className={styles.note} style={{ paddingLeft: 18, display: "grid", gap: 6 }}>
          <li>Holdings the leader had before the vault existed are not tracked, so a 1 percent sale by the leader can be a full exit for the vault.{untracked ? " The leader holds more than the vault tracks here, which is how that happens." : ""}</li>
          <li>The tracked position can be wrong. The vault counts what it saw; the leader's real balance is shown beside it.</li>
          <li>Tokens that charge a fee on transfer, or change their own balances, are not detected. A difference between what the vault holds and what it counts is flagged above.</li>
          <li>The pool price is read from the PoolManager's storage and is indicative. It is not a quote.</li>
        </ul>
      </Panel>
    </>
  );
}

export function Positions() {
  return (
    <>
      <PageHeader label="what it holds" lines={LINES} />
      <div className={styles.body}>
        <PairGate>{(pair) => <Body pair={pair} />}</PairGate>
      </div>
    </>
  );
}

export type { Address };
