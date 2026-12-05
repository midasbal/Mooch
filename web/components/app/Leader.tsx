"use client";

import Link from "next/link";
import { useEffect, useMemo, useRef, useState } from "react";
import type { Address } from "viem";
import { CopyButton } from "@/components/CopyButton";
import { HashChip } from "@/components/ui/Chips";
import { Banner, EmptyState, ErrorState, Skeleton, StatStrip, StatTile } from "@/components/ui/Kit";
import { StatePill } from "@/components/ui/StatePill";
import { blockTimes, buildRows } from "@/lib/app/events";
import { useQuery } from "@tanstack/react-query";
import { fmtBlock, utcTime } from "@/lib/app/format";
import { useVault, useWatcher, useNow, useBases, appHref, useVaultParam } from "@/lib/app/hooks";
import { useFeed, useLeaderTxs } from "@/lib/app/hooks-feed";
import { buildTimeline, counts, type Item, type Mark } from "@/lib/app/timeline";
import type { ResolvedPair } from "@/lib/app/pairs";
import { CHAINS, castReceipt } from "@/lib/deployments";
import { LoopFigure } from "./LoopFigure";
import { PageHeader, type HeaderLine } from "./PageHeader";
import { PairGate } from "./PairGate";
import { Unanswered } from "./OverviewParts";
import styles from "./leader.module.css";

const LINES: HeaderLine[] = ["What the leader did,", { before: "and what ", mark: "we", after: " did." }];
const SHOWN = 20;

const outcomeOf = (m: Mark, item: Item) =>
  m === "mirrored" ? (item.row?.outcome?.args.isBuy ? ("bought" as const) : ("sold" as const)) : m === "skipped" ? ("skipped" as const) : m === "watcher-skipped" ? ("watcher-skipped" as const) : m === "no-event" ? ("no-event" as const) : ("waiting" as const);

function Row({ item, seen }: { item: Item; seen: React.MutableRefObject<Set<string>> }) {
  const isNew = !!item.tx.arrivedAt && !seen.current.has(item.tx.hash);
  useEffect(() => {
    seen.current.add(item.tx.hash);
  }, [item.tx.hash, seen]);
  const { tx, row } = item;
  const swap = tx.kind === "swap";
  return (
    <li className={styles.item}>
      <div className={styles.rail}>
        <i key={item.mark} className={styles.mk} data-mark={item.mark} data-muted={item.muted ? "true" : undefined} aria-hidden />
      </div>
      <div className={styles.card} data-muted={item.mark === "not-followable" || item.mark === "before-pair" ? "true" : undefined} data-new={isNew ? "true" : undefined}>
        <div>
          <div className={styles.head}>
            <h3 className={styles.title}>{item.headline}</h3>
            <StatePill kind={item.kind} muted={item.muted}>
              {item.mark === "before-pair" ? "Before this pair" : item.mark === "mirrored" ? "The vault followed" : item.mark === "waiting" ? "Waiting" : item.mark === "reached-reactive" ? "In progress" : item.mark === "no-event" ? "No event" : item.mark === "not-followable" ? "Not a swap" : "Not followed"}
            </StatePill>
          </div>
          {item.said && <p className={styles.said}>{item.said}</p>}
          <p className={styles.text}>{item.detail}</p>
          <div className={styles.meta}>
            {item.lag !== undefined && <span className={styles.lag}>Base block time minus Unichain block time: {item.lag} s</span>}
            {tx.at && <span>{utcTime(tx.at)}</span>}
            <span>Unichain block {fmtBlock(tx.block)}</span>
            <HashChip hash={tx.hash} chain="unichain" />
            <CopyButton value={castReceipt("unichain", tx.hash)} label="Copy command" ariaLabel="Copy the cast receipt command for the leader's transaction" />
          </div>
          {item.hints.length > 0 && (
            <details className={styles.hints}>
              <summary>What a missing event can mean</summary>
              <ul>
                {item.hints.map((h) => (
                  <li key={h}>{h}</li>
                ))}
              </ul>
            </details>
          )}
        </div>
        {swap && item.mark !== "before-pair" && (
          <LoopFigure
            compact
            outcome={outcomeOf(item.mark, item)}
            unichain={{ block: tx.block }}
            lasna={row?.swap ? { block: row.swap.block } : row?.watcherSkip ? { block: row.watcherSkip.block } : undefined}
            base={row?.outcome ? { block: row.outcome.block } : undefined}
            caption={`The three steps for the leader's swap in block ${tx.block}`}
          />
        )}
      </div>
    </li>
  );
}

function Body({ pair }: { pair: ResolvedPair }) {
  const vaultParam = useVaultParam();
  const basesQ = useBases(pair);
  const vaultQ = useVault(pair, basesQ.bases);
  const watcherQ = useWatcher(pair);
  const tokens = (watcherQ.data?.tokens as Address[] | undefined) ?? (pair.registry ? [pair.registry.base.remote.address as Address, ...pair.registry.tokens.map((t) => t.remote.address as Address)] : undefined);
  const { state: lead, store } = useLeaderTxs(pair, tokens);
  const { state: feed, store: feedS } = useFeed(pair);
  const now = useNow();
  const seen = useRef<Set<string>>(new Set());
  const [shown, setShown] = useState(SHOWN);
  const [others, setOthers] = useState(false);

  const rows = useMemo(() => new Map(buildRows(feed?.events ?? []).map((r) => [r.key.toLowerCase(), r])), [feed?.events]);
  const w = watcherQ.data;
  const v = vaultQ.data;
  // when this pair came to exist: the creation block's time for a pair in the registry, else the oldest event the vault has shown
  const creation = pair.registry?.creationBlocks.vault;
  const creationQ = useQuery({ queryKey: ["creation-time", creation], enabled: !!creation, staleTime: Infinity, retry: 1, queryFn: async () => (await blockTimes("base", [creation!]))[creation!] });
  const since = creationQ.data ?? (!creation && feed && !feed.moreVault ? Math.min(...(feed.events.filter((e) => e.side === "vault" && e.at).map((e) => e.at!)), Infinity) : undefined);
  const items = useMemo(
    () => buildTimeline(lead?.txs ?? [], rows, now || Date.now(), { since: since && Number.isFinite(since) ? since : undefined, watcherPaused: w?.paused, watcherRetired: w?.retired, watcherDebt: w?.systemDebt, vaultDebt: v?.proxyDebt, vaultEnabled: v?.enabled, watcherBalance: w?.balance, watcherCritical: w?.reserveCritical }),
    [lead?.txs, rows, now, w, v, since],
  );
  const c = counts(items);
  const isMain = (i: Item) => i.tx.kind === "swap" && i.mark !== "before-pair";
  const visible = (others ? items : items.filter(isMain)).slice(0, shown);
  const hiddenOthers = items.filter((i) => !isMain(i)).length;

  if (!tokens) return <Skeleton h={260} r={14} />;
  const notes: React.ReactNode[] = [];
  if (lead?.history.kind === "rate-limited")
    notes.push(
      <Banner key="h" kind="warn" title="The leader's history is rate limited" action={<button type="button" className="btn btn-ghost" onClick={() => void store?.loadMore()}>Try again</button>}>
        Blockscout asked us to wait about {Math.max(1, Math.round((lead.history.retryMs ?? 0) / 1000))} s. Swaps the leader makes from now on still appear live.
      </Banner>,
    );
  else if (lead?.history.kind === "budget") notes.push(<Banner key="h" kind="info" title="This visit's explorer budget is used">Older transfers need the explorer, which this page may ask only a few times per visit. Reload to start again. Live swaps are not affected.</Banner>);
  else if (lead?.history.kind === "failed")
    notes.push(
      <Banner key="h" kind="bad" title="The leader's history could not be read" action={<button type="button" className="btn btn-ghost" onClick={() => void store?.loadMore()}>Try again</button>}>
        Blockscout did not answer. Swaps the leader makes from now on still appear live.
      </Banner>,
    );
  if (lead && !lead.tail.ok)
    notes.push(
      <Banner key="t" kind="bad" title="Unichain is not answering, so live swaps may be missing">
        <Unanswered source="unichain" />
      </Banner>,
    );
  if (feed?.watcher.kind === "failed") notes.push(<Banner key="w" kind="warn" title="The watcher's events could not be read">Reactive Lasna did not answer, so the Reactive step of each swap may be missing: a swap can show as waiting for it.</Banner>);
  if (feed?.vault.kind === "failed") notes.push(<Banner key="v" kind="warn" title="The vault's events could not be read">Blockscout did not answer for the vault, so its answers are missing from older swaps. Live ones still arrive.</Banner>);

  const loading = !lead || !lead.loaded;
  return (
    <>
      {notes.length > 0 && <div className={styles.notes}>{notes}</div>}
      <StatStrip label="The leader's swaps in view">
        <StatTile label="Swaps in view" value={String(c.swaps)} sub={`The leader's ${others ? "transfers, swaps and others" : "swaps"} of the followed tokens, newest first.`} foot={lead?.head ? <>Unichain block {fmtBlock(lead.head)}</> : undefined} />
        <StatTile label="Followed" value={String(c.followed)} state={<StatePill kind="ok">The vault mirrored them</StatePill>} />
        <StatTile label="Skipped" value={String(c.skipped)} state={<StatePill kind="info" muted>With a reason each</StatePill>} />
        <StatTile label="No vault event" value={String(c.noEvent)} state={<StatePill kind={c.noEvent ? "bad" : "ok"}>{c.noEvent ? "Look at these" : "None"}</StatePill>} sub={c.pending ? `${c.pending} still in progress.` : undefined} />
      </StatStrip>

      <div className={styles.tools}>
        {hiddenOthers > 0 && (
          <label className={styles.toggle}>
            <input type="checkbox" checked={others} onChange={(e) => setOthers(e.target.checked)} />
            Also show {hiddenOthers} transfers that are not swaps, or came before this pair
          </label>
        )}
        <Link className="btn btn-ghost" href={appHref("/app/positions/", vaultParam)}>
          Compare holdings with the leader's
        </Link>
      </div>

      {loading ? (
        <div className={styles.line} aria-busy="true" aria-label="Loading">
          {[0, 1, 2].map((i) => (
            <div key={i} className={styles.card} style={{ marginBottom: 12 }}>
              <div style={{ display: "grid", gap: 10 }}>
                <Skeleton w="30%" h={20} />
                <Skeleton w="80%" h={14} />
                <Skeleton w="55%" h={14} />
              </div>
              <Skeleton h={90} r={10} />
            </div>
          ))}
        </div>
      ) : visible.length ? (
        <>
          <ol className={styles.line}>
            {visible.map((i) => (
              <Row key={i.tx.hash} item={i} seen={seen} />
            ))}
          </ol>
          <div className={styles.more}>
            {(others ? items : items.filter(isMain)).length > shown && (
              <button type="button" className="btn btn-ghost" onClick={() => setShown((n) => n + SHOWN)}>
                Show more of what is loaded
              </button>
            )}
            {lead?.more && lead.history.kind === "ok" && (
              <button type="button" className="btn btn-ghost" onClick={() => void store?.loadMore()}>
                Load older transfers
              </button>
            )}
            <p className={styles.note}>
              A swap shows as waiting for up to 60 seconds. After that, with no vault event, it says so, and what that can mean. The app never calls a swap "missed": a missed delivery and a swap that was never eligible look the same from the vault.
            </p>
          </div>
        </>
      ) : lead?.history.kind === "failed" || lead?.history.kind === "rate-limited" ? (
        <ErrorState title="No transfers could be read">The explorer did not return the leader's history. Swaps the leader makes from now on will appear here.</ErrorState>
      ) : (
        <EmptyState title="The leader has no swaps of the followed tokens in what was read">
          The demo leader trades only when its script is run, so it can stay quiet for a long time. A swap appears here the moment it lands on Unichain, then resolves into followed, skipped, or no vault event.
        </EmptyState>
      )}
    </>
  );
}

export function Leader() {
  return (
    <>
      <PageHeader label="the other side" lines={LINES} />
      <div className={styles.body}>
        <PairGate>{(pair) => <Body pair={pair} />}</PairGate>
      </div>
    </>
  );
}
