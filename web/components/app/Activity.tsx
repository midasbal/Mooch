"use client";

import { useEffect, useMemo, useRef, useState } from "react";
import type { KeyboardEvent } from "react";
import { CopyButton } from "@/components/CopyButton";
import { HashChip } from "@/components/ui/Chips";
import { Banner, EmptyState, ErrorState, Panel, Skeleton } from "@/components/ui/Kit";
import { StatePill } from "@/components/ui/StatePill";
import { describeAdmin, describeTrade, describeWarning, detailLines, swapLine, type Described, type Line } from "@/lib/app/describe";
import { buildRows, leaderTx, type Evt, type FeedState, type FeedStore, type LeaderTx, type TradeRow } from "@/lib/app/events";
import { fmtBlock, utcTime } from "@/lib/app/format";
import { useNow } from "@/lib/app/hooks";
import { useFeed } from "@/lib/app/hooks-feed";
import { CHAINS, castReceipt } from "@/lib/deployments";
import { PageHeader, type HeaderLine } from "./PageHeader";
import { PairGate } from "./PairGate";
import { LoopFigure } from "./LoopFigure";
import styles from "./activity.module.css";

const LINES: HeaderLine[] = ["Every trade,", { before: "in order of ", mark: "cause", after: "." }];
const SHOWN = 25;

function SourceNotes({ s, store }: { s: FeedState; store: FeedStore }) {
  const notes: React.ReactNode[] = [];
  const v = s.vault;
  if (v.kind === "rate-limited")
    notes.push(
      <Banner
        key="v"
        kind="warn"
        title="The vault's history is rate limited"
        action={
          <button type="button" className="btn btn-ghost" onClick={() => void store.loadMoreVault()}>
            Try again
          </button>
        }
      >
        Blockscout asked us to wait about {Math.max(1, Math.round((v.retryMs ?? 0) / 1000))} s. New trades still arrive live, and the Reactive side is read separately.
      </Banner>,
    );
  else if (v.kind === "budget")
    notes.push(
      <Banner key="v" kind="info" title="This visit's explorer budget is used">
        The page may ask the explorer for history only a few times per visit. Reload to start again. Live trades are not affected.
      </Banner>,
    );
  else if (v.kind === "failed")
    notes.push(
      <Banner key="v" kind="bad" title="The vault's history could not be read" action={<button type="button" className="btn btn-ghost" onClick={() => void store.loadMoreVault()}>Try again</button>}>
        Blockscout did not answer. Trades that arrive from now on still show; older ones need the explorer.
      </Banner>,
    );
  if (s.watcher.kind === "failed")
    notes.push(
      <Banner key="w" kind="bad" title="The watcher's history could not be read" action={<button type="button" className="btn btn-ghost" onClick={() => void store.loadMoreWatcher()}>Try again</button>}>
        Reactive Lasna did not answer. The vault's side of each trade is shown, and the Reactive step may be missing from older rows.
      </Banner>,
    );
  if (s.gapNote) notes.push(<Banner key="g" kind="info" title="A gap was filled">{s.gapNote}</Banner>);
  if (s.scan && s.scan.total > 1)
    notes.push(
      <p key="scan" className={styles.note} role="status">
        Reading the Reactive side, back to the watcher's creation: window {Math.min(s.scan.done, s.scan.total)} of {s.scan.total}.
      </p>,
    );
  return notes.length ? <div className={styles.list} style={{ gap: 10 }}>{notes}</div> : null;
}

function useLeader(key: string, on: boolean): LeaderTx | null | undefined {
  const [v, setV] = useState<LeaderTx | null | undefined>(undefined);
  useEffect(() => {
    if (!on) return;
    let live = true;
    void leaderTx(key).then((r) => live && setV(r));
    return () => {
      live = false;
    };
  }, [key, on]);
  return v;
}

function RowView({ row, index, now, seen }: { row: TradeRow; index: number; now: number; seen: React.MutableRefObject<Set<string>> }) {
  const d = describeTrade(row, now);
  const lt = useLeader(row.key, index < SHOWN);
  const fresh = !!row.arrivedAt && now - row.arrivedAt < 4000;
  const isNew = !seen.current.has(row.key) && !!row.arrivedAt;
  useEffect(() => {
    seen.current.add(row.key);
  }, [row.key, seen]);
  const lag = lt && row.outcome?.at ? Math.round((row.outcome.at - lt.at) / 1000) : null;
  const extra = detailLines(row);
  const swap = swapLine(row);
  const receipts: { chain: "unichain" | "lasna" | "base"; hash: string; what: string }[] = [
    { chain: "unichain", hash: row.key, what: "The leader's swap" },
    ...(row.swap ? [{ chain: "lasna" as const, hash: row.swap.hash, what: "The watcher saw it" }] : row.watcherSkip ? [{ chain: "lasna" as const, hash: row.watcherSkip.hash, what: "The watcher skipped it" }] : []),
    ...(row.outcome ? [{ chain: "base" as const, hash: row.outcome.hash, what: "The vault's answer" }] : []),
  ];
  return (
    <li className={styles.row} data-fresh={fresh ? "true" : "false"} data-new={isNew ? "true" : undefined}>
      <div>
        <div className={styles.head}>
          <h3 className={styles.title}>{d.headline}</h3>
          <StatePill kind={d.kind} muted={d.muted}>
            {d.reason ?? (d.outcome === "bought" || d.outcome === "sold" ? "Followed the leader" : d.outcome === "waiting" ? "Waiting" : "No answer")}
          </StatePill>
        </div>
        <p className={styles.text}>
          {d.detail}
          {swap && (
            <>
              <br />
              <span>{swap}</span>
            </>
          )}
          {extra.map((l) => (
            <span key={l}>
              <br />
              {l}
            </span>
          ))}
        </p>
        <div className={styles.meta}>
          {lag !== null && <span className={styles.lag}>Base block time minus Unichain block time: {lag} s</span>}
          {row.outcome?.at && <span>{utcTime(row.outcome.at)}</span>}
          {lt === null && <span>The leader's block time could not be read.</span>}
        </div>
        <details className={styles.receipts}>
          <summary>Receipts</summary>
          <ul>
            {receipts.map((r) => (
              <li key={r.chain + r.hash}>
                <span className="small">{r.what}</span>
                <HashChip hash={r.hash} chain={r.chain} label={CHAINS[r.chain].name} />
                <CopyButton value={castReceipt(r.chain, r.hash)} label="Copy command" ariaLabel={`Copy the cast receipt command for ${CHAINS[r.chain].name}`} />
              </li>
            ))}
          </ul>
        </details>
      </div>
      <LoopFigure
        compact
        outcome={d.outcome}
        unichain={lt ? { block: lt.block } : undefined}
        lasna={row.swap ? { block: row.swap.block } : row.watcherSkip ? { block: row.watcherSkip.block } : undefined}
        base={row.outcome ? { block: row.outcome.block } : undefined}
        caption={`The three steps of this trade: ${d.headline}`}
      />
    </li>
  );
}

/**
 * The loop plays when a trade arrives (APP-plan 5.3). A trade that arrives while the tab is visible, and has its vault answer, plays
 * its three steps in order over 2.4 s; if more arrive than can play, at most three wait, and then they are counted ("3 trades arrived").
 * If the tab was hidden when it arrived, nothing plays and the row simply appears.
 */
function LiveLoop({ rows, now }: { rows: TradeRow[]; now: number }) {
  const seen = useRef<Set<string> | null>(null);
  const queue = useRef<TradeRow[]>([]);
  const [currentKey, setCurrentKey] = useState<string | null>(null);
  // the row is looked up each time: its Reactive step often arrives after the first render
  const current = rows.find((r) => r.key === currentKey) ?? null;
  const [playing, setPlaying] = useState(false);
  const [count, setCount] = useState(0);
  const [playCount, setPlayCount] = useState(0);
  const timer = useRef<ReturnType<typeof setTimeout> | null>(null);

  useEffect(() => {
    if (seen.current === null) {
      seen.current = new Set(rows.map((r) => r.key));
      setCurrentKey(rows.find((r) => r.outcome)?.key ?? null);
      return;
    }
    const fresh = rows.filter((r) => r.outcome && r.arrivedAt && !seen.current!.has(r.key));
    for (const r of fresh) seen.current.add(r.key);
    if (!fresh.length) return;
    if (document.visibilityState !== "visible") {
      setCurrentKey(fresh[0].key);
      return;
    }
    queue.current.push(...fresh);
    if (queue.current.length > 3) {
      setCount(queue.current.length);
      queue.current = queue.current.slice(-1);
    }
    next();
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [rows]);

  function next() {
    if (timer.current || !queue.current.length) return;
    const r = queue.current.shift()!;
    setCurrentKey(r.key);
    setPlaying(true);
    setPlayCount((n) => n + 1);
    timer.current = setTimeout(() => {
      timer.current = null;
      setPlaying(false);
      setCount(0);
      next();
    }, 2400);
  }
  useEffect(() => () => void (timer.current && clearTimeout(timer.current)), []);

  const lt = useLeader(current?.key ?? "", !!current);
  if (!current) return null;
  const d = describeTrade(current, now);
  return (
    <section className={styles.live} aria-labelledby="live-loop-t">
      <div className={styles.liveText}>
        <h2 id="live-loop-t">{count > 1 ? `${count} trades arrived` : playing ? "A trade is arriving" : "The newest trade"}</h2>
        <p className={styles.text} style={{ margin: 0 }}>
          {d.headline}. {d.detail} The order is real; the pace on screen is not (it plays over 2.4 s whatever the chains took).
        </p>
      </div>
      <LoopFigure
        key={playCount}
        play={playing}
        outcome={d.outcome}
        unichain={lt ? { block: lt.block } : undefined}
        lasna={current.swap ? { block: current.swap.block } : undefined}
        base={current.outcome ? { block: current.outcome.block } : undefined}
        caption="The loop of the newest trade"
      />
    </section>
  );
}

function LineList({ lines, empty }: { lines: Line[]; empty: React.ReactNode }) {
  if (!lines.length) return <>{empty}</>;
  return (
    <ul className={styles.list}>
      {lines.map((l) => (
        <li key={l.key} className={styles.row} style={{ gridTemplateColumns: "minmax(0, 1fr)" }}>
          <div>
            <div className={styles.head}>
              <StatePill kind={l.kind} muted={l.muted}>
                {l.title}
              </StatePill>
            </div>
            {l.text && <p className={styles.text}>{l.text}</p>}
            <div className={styles.meta}>
              <span>{CHAINS[l.evt.chain].name}, block {fmtBlock(l.evt.block)}</span>
              {l.evt.at && <span>{utcTime(l.evt.at)}</span>}
              <HashChip hash={l.evt.hash} chain={l.evt.chain} />
            </div>
          </div>
        </li>
      ))}
    </ul>
  );
}

type Tab = "trades" | "warnings" | "changes";
const TABS: { id: Tab; name: string }[] = [
  { id: "trades", name: "Trades" },
  { id: "warnings", name: "Warnings and health" },
  { id: "changes", name: "Changes by the owner" },
];

function ActivityBody({ state, store }: { state: FeedState; store: FeedStore }) {
  const now = useNow();
  const [tab, setTab] = useState<Tab>("trades");
  const [shown, setShown] = useState(SHOWN);
  const seen = useRef<Set<string>>(new Set());
  const rows = useMemo(() => buildRows(state.events), [state.events]);
  const warnings = useMemo(() => state.events.map(describeWarning).filter((x): x is Line => !!x).sort((a, b) => (b.evt.at ?? 0) - (a.evt.at ?? 0) || b.evt.block - a.evt.block), [state.events]);
  const changes = useMemo(() => state.events.map(describeAdmin).filter((x): x is Line => !!x).sort((a, b) => (b.evt.at ?? 0) - (a.evt.at ?? 0) || b.evt.block - a.evt.block), [state.events]);
  const counts: Record<Tab, number> = { trades: rows.length, warnings: warnings.length, changes: changes.length };
  const waiting = !state.loaded.vault && !state.loaded.watcher;

  function onKey(e: KeyboardEvent<HTMLButtonElement>) {
    const i = TABS.findIndex((t) => t.id === tab);
    const j = e.key === "ArrowRight" ? (i + 1) % TABS.length : e.key === "ArrowLeft" ? (i + TABS.length - 1) % TABS.length : e.key === "Home" ? 0 : e.key === "End" ? TABS.length - 1 : -1;
    if (j < 0) return;
    e.preventDefault();
    setTab(TABS[j].id);
    document.getElementById(`tab-${TABS[j].id}`)?.focus();
  }

  const olderButtons = (
    <div className={styles.more}>
      {state.moreVault && state.vault.kind === "ok" && (
        <button type="button" className="btn btn-ghost" onClick={() => void store.loadMoreVault()}>
          Load older vault events
        </button>
      )}
      {state.watcherFloor === 0 && state.watcherOldest !== null && !state.scan && (
        <button type="button" className="btn btn-ghost" onClick={() => void store.loadMoreWatcher()}>
          Read more Reactive history
        </button>
      )}
      {!state.moreVault && <span className={styles.note}>That is every event the explorer has for this vault.</span>}
    </div>
  );

  return (
    <div className={styles.body}>
      <SourceNotes s={state} store={store} />
      {rows.some((r) => r.outcome) && <LiveLoop rows={rows} now={now} />}
      <div className={styles.tabs} role="tablist" aria-label="Kinds of activity">
        {TABS.map((t) => (
          <button key={t.id} id={`tab-${t.id}`} role="tab" type="button" className={styles.tab} aria-selected={tab === t.id} aria-controls={`panel-${t.id}`} tabIndex={tab === t.id ? 0 : -1} onClick={() => setTab(t.id)} onKeyDown={onKey}>
            {t.name}
            <small>{counts[t.id]}</small>
          </button>
        ))}
      </div>
      <div id={`panel-${tab}`} role="tabpanel" aria-labelledby={`tab-${tab}`}>
        {waiting ? (
          <div className={styles.list} aria-busy="true" aria-label="Loading">
            {[0, 1, 2].map((i) => (
              <div key={i} className={styles.row}>
                <div style={{ display: "grid", gap: 10 }}>
                  <Skeleton w="30%" h={20} />
                  <Skeleton w="85%" h={14} />
                  <Skeleton w="60%" h={14} />
                </div>
                <Skeleton h={90} r={10} />
              </div>
            ))}
          </div>
        ) : tab === "trades" ? (
          rows.length ? (
            <>
              <ul className={styles.list}>
                {rows.slice(0, shown).map((r, i) => (
                  <RowView key={r.key} row={r} index={i} now={now} seen={seen} />
                ))}
              </ul>
              {rows.length > shown && (
                <div className={styles.more}>
                  <button type="button" className="btn btn-ghost" onClick={() => setShown((n) => n + SHOWN)}>
                    Show {Math.min(SHOWN, rows.length - shown)} more of the {rows.length - shown} loaded
                  </button>
                </div>
              )}
              {olderButtons}
            </>
          ) : state.vault.kind === "failed" || state.watcher.kind === "failed" ? (
            <ErrorState title="No trades could be read">History did not come back from its sources. Trades that arrive from now on will appear here.</ErrorState>
          ) : (
            <EmptyState title="No mirrored trades yet">The demo leader trades only when its script is run, so a pair can wait a long time for its first trade. A trade shows up here the moment the vault or the watcher reports it.</EmptyState>
          )
        ) : tab === "warnings" ? (
          <>
            <LineList lines={warnings} empty={<EmptyState title="No warnings in the events read">Nothing has tripped a breaker, run the reserve low, or paused the watcher in the events loaded so far.</EmptyState>} />
            {olderButtons}
          </>
        ) : (
          <>
            <Panel note="Every change the owner made, from the events themselves. Each line is a transaction you can open.">
              <LineList lines={changes} empty={<EmptyState title="No changes in the events read">The owner has not changed anything in the part of the history loaded so far.</EmptyState>} />
            </Panel>
            {olderButtons}
          </>
        )}
      </div>
    </div>
  );
}

export function Activity() {
  return (
    <>
      <PageHeader label="what happened" lines={LINES} />
      <div style={{ marginTop: 44 }}>
        <PairGate>{(pair) => <FeedView pair={pair} />}</PairGate>
      </div>
    </>
  );
}

function FeedView({ pair }: { pair: import("@/lib/app/pairs").ResolvedPair }) {
  const { state, store } = useFeed(pair);
  if (!state || !store) return <Skeleton h={220} r={14} />;
  return <ActivityBody state={state} store={store} />;
}

export type { Evt };
