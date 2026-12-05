"use client";

import type { UseQueryResult } from "@tanstack/react-query";
import type { Address } from "viem";
import { LastRead, Live } from "@/components/ui/Live";
import { AddressChip, HashChip } from "@/components/ui/Chips";
import { Banner, ErrorState, Gauge, Meter, Panel, Row, Rows, StatTile, TileSkeleton, TokenAmount, Skeleton, EmptyState } from "@/components/ui/Kit";
import { StatePill } from "@/components/ui/StatePill";
import { BudgetUsed, RateLimited } from "@/lib/app/blockscout";
import { endpoints } from "@/lib/app/clients";
import { amount, ago, bpsText, fmtBlock, isUnlimited } from "@/lib/app/format";
import { useNow } from "@/lib/app/hooks";
import { useSourceHealth, type SourceId } from "@/lib/app/health";
import type { LatestOutcomes, Outcome } from "@/lib/app/history";
import { attention, ethState, mirroring, reserveState, runwaySwaps, used } from "@/lib/app/overview";
import type { ResolvedPair } from "@/lib/app/pairs";
import { BASE_MS } from "@/lib/app/poll";
import type { BaseState, LeaderChainSnapshot, TokenInfo, VaultSnapshot, WatcherSnapshot } from "@/lib/app/reads";
import { vaultReason } from "@/lib/reasons";
import { CHAINS, repoFile, type ChainKey } from "@/lib/deployments";
import { COST, RECORDED_BUY } from "@/lib/facts";
import { shortAddr } from "@/lib/css";
import styles from "./overview.module.css";

export interface Data {
  pair: ResolvedPair;
  vault: UseQueryResult<VaultSnapshot>;
  watcher: UseQueryResult<WatcherSnapshot>;
  leader: UseQueryResult<LeaderChainSnapshot>;
  outcomes: UseQueryResult<LatestOutcomes>;
  tokens: Record<string, TokenInfo>;
}

const everyMs: Record<ChainKey, number> = BASE_MS;

/** "Lasna did not answer", the hosts tried, the last good read, and when it tries again. */
export function Unanswered({ source, retry }: { source: ChainKey; retry?: () => void }) {
  const h = useSourceHealth(source as SourceId);
  const now = useNow();
  const hosts = h.triedHosts.length ? h.triedHosts : endpoints(source).map((e) => e.host);
  return (
    <span style={{ display: "block" }}>
      <span>
        No answer from {hosts.join(" or ")}. {h.lastOkAt ? `Last good read ${ago(now - h.lastOkAt)}.` : "Nothing has been read yet."} Trying again every {Math.round(everyMs[source] / 1000)} s.
      </span>
      {retry && (
        <button type="button" className="btn btn-ghost" style={{ minHeight: 34, padding: "0 12px", fontSize: 13, marginTop: 10, display: "flex" }} onClick={retry}>
          Retry now
        </button>
      )}
    </span>
  );
}

function ErrorTile({ label, source, retry }: { label: string; source: ChainKey; retry: () => void }) {
  return (
    <StatTile
      label={label}
      value="No answer"
      state={<StatePill kind="bad">{CHAINS[source].name} did not answer</StatePill>}
      sub={<Unanswered source={source} retry={retry} />}
    />
  );
}

const eth = (v: bigint) => `${amount(v, 18, 6).short} ETH`;
const lreact = (v: bigint) => `${amount(v, 18, 4).short} lREACT`;

// ---- the four tiles -------------------------------------------------------------------------------------------------------

function MirroringTile({ q }: { q: UseQueryResult<VaultSnapshot> }) {
  if (q.isPending) return <TileSkeleton label="Mirroring" />;
  if (!q.data) return <ErrorTile label="Mirroring" source="base" retry={() => q.refetch()} />;
  const m = mirroring(q.data);
  if (!m) return <StatTile label="Mirroring" value="Unknown" state={<StatePill kind="warn">The vault did not report its switch</StatePill>} />;
  return (
    <StatTile
      label="Mirroring"
      value={<Live text={m.word} />}
      state={<StatePill kind={m.kind}>{m.text}</StatePill>}
      sub={q.data.version ? `Vault version ${q.data.version}` : undefined}
      foot={<LastRead at={q.data.readAt} everyMs={everyMs.base} failing={q.isError} />}
    />
  );
}

function ReserveTile({ q }: { q: UseQueryResult<WatcherSnapshot> }) {
  if (q.isPending) return <TileSkeleton label="Watcher reserve" />;
  if (!q.data) return <ErrorTile label="Watcher reserve" source="lasna" retry={() => q.refetch()} />;
  const w = q.data;
  const s = reserveState(w);
  return (
    <StatTile
      label="Watcher reserve"
      value={w.balance !== undefined ? <Live text={String(w.balance)}>{lreact(w.balance)}</Live> : "Unknown"}
      state={
        <>
          {s && <StatePill kind={s.kind}>{s.text}</StatePill>}
          {w.balance !== undefined && <Gauge value={w.balance} low={w.reserveLow} critical={w.reserveCritical} label="Reserve against the low and critical marks" />}
        </>
      }
      sub={
        w.balance !== undefined ? (
          <>
            About <Live text={String(runwaySwaps(w.balance))}>{runwaySwaps(w.balance)}</Live> more leader swaps at {COST.watcherLreactPerSwap} lREACT each, the testnet cost measured. Mainnet cost was not measured.
          </>
        ) : undefined
      }
      foot={<LastRead at={w.readAt} everyMs={everyMs.lasna} failing={q.isError} />}
    />
  );
}

function EthTile({ q }: { q: UseQueryResult<VaultSnapshot> }) {
  if (q.isPending) return <TileSkeleton label="Vault ETH" />;
  if (!q.data) return <ErrorTile label="Vault ETH" source="base" retry={() => q.refetch()} />;
  const v = q.data;
  const s = ethState(v);
  return (
    <StatTile
      label="Vault ETH"
      value={v.ethBalance !== undefined ? <Live text={String(v.ethBalance)}><TokenAmount value={v.ethBalance} decimals={18} symbol="ETH" /></Live> : "Unknown"}
      state={s && <StatePill kind={s.kind}>{s.text}</StatePill>}
      sub={
        <>
          Pays for each delivery from Reactive.{" "}
          {v.ethLowThreshold !== undefined && v.ethLowThreshold > 0n ? `Warning at ${eth(v.ethLowThreshold)}.` : "No warning is set."}
        </>
      }
      foot={<LastRead at={v.readAt} everyMs={everyMs.base} failing={q.isError} />}
    />
  );
}

function outcomeLine(o: Outcome, tokens: Record<string, TokenInfo>): { head: string; detail: React.ReactNode; kind: "ok" | "warn" | "bad" | "info"; muted: boolean } {
  if (o.kind === "Mirrored") {
    const a = o.args as { isBuy: boolean; token: Address; base: Address; amountIn: bigint; amountOut: bigint; clipped: boolean };
    const t = tokens[a.token.toLowerCase()];
    const b = tokens[a.base.toLowerCase()];
    const fmt = (v: bigint, i?: TokenInfo) => (i ? <TokenAmount value={v} decimals={i.decimals} symbol={i.symbol} /> : <span className="mono">{v.toString()} (raw units)</span>);
    const detail = a.isBuy ? (
      <>
        {fmt(a.amountOut, t)} for {fmt(a.amountIn, b)}
        {a.clipped ? ", clipped by a limit" : ""}
      </>
    ) : (
      <>
        {fmt(a.amountIn, t)} for {fmt(a.amountOut, b)}
        {a.clipped ? ", clipped by a limit" : ""}
      </>
    );
    return { head: a.isBuy ? "Bought" : "Sold", detail, kind: "ok", muted: false };
  }
  const r = vaultReason(Number((o.args as { reason: number }).reason));
  const kind = r.tone === "fault" ? "bad" : r.tone === "attention" ? "warn" : "info";
  return { head: "Skipped", detail: r.text, kind, muted: r.tone === "market" || r.tone === "asSet" };
}

function LastTradeTile({ q, tokens, vault }: { q: UseQueryResult<LatestOutcomes>; tokens: Record<string, TokenInfo>; vault: Address }) {
  const now = useNow();
  if (q.isPending) return <TileSkeleton label="Last trade" />;
  if (q.isError && !q.data) {
    const e = q.error;
    const limited = e instanceof RateLimited;
    const spent = e instanceof BudgetUsed;
    return (
      <StatTile
        label="Last trade"
        value="Not available"
        state={<StatePill kind={limited || spent ? "warn" : "bad"}>{limited ? "History is rate limited" : spent ? "Explorer budget used for this visit" : "The explorer did not answer"}</StatePill>}
        sub={
          limited
            ? `Blockscout asked us to wait about ${Math.max(1, Math.round(e.retryAfterMs / 1000))} s. The live numbers on this page are not affected.`
            : spent
              ? "This page may ask the explorer for history only a few times per visit. Reload to start again. Live numbers are not affected."
              : "History comes from Blockscout, which is not answering. The live numbers on this page are read from the chains and are not affected."
        }
        foot={
          <button type="button" className="btn btn-ghost" style={{ minHeight: 34, padding: "0 12px", fontSize: 13 }} onClick={() => q.refetch()} disabled={q.isFetching}>
            {q.isFetching ? "Trying…" : "Try again"}
          </button>
        }
      />
    );
  }
  const d = q.data!;
  if (!d.outcome) {
    return (
      <StatTile
        label="Last trade"
        value="None yet"
        state={<StatePill kind="info">{d.complete ? "Nothing mirrored or skipped" : "None in the newest events"}</StatePill>}
        sub={d.complete ? "This vault has not followed or skipped a leader swap yet." : `The newest ${d.scanned} events hold no trade. Older history is on the Activity page when it opens.`}
      />
    );
  }
  const o = outcomeLine(d.outcome, tokens);
  const age = now ? ago(now - d.outcome.at) : "";
  const showMirrored = d.outcome.kind === "Skipped" && d.mirrored;
  const m = showMirrored ? outcomeLine(d.mirrored!, tokens) : null;
  return (
    <StatTile
      label="Last trade"
      value={o.head}
      state={<StatePill kind={o.kind} muted={o.muted}>{d.outcome.kind === "Skipped" ? "Not followed" : "Followed the leader"}</StatePill>}
      sub={
        <>
          {o.detail}
          {m && (
            <>
              <br />
              <span className={styles.quiet}>
                Last followed: {m.head.toLowerCase()} {m.detail}, {now ? ago(now - d.mirrored!.at) : ""}
              </span>
            </>
          )}
        </>
      }
      foot={
        <>
          <span className={styles.clock}>
            {age}, block {fmtBlock(d.outcome.block)}
          </span>
          <HashChip hash={d.outcome.hash} chain="base" />
        </>
      }
    />
  );
}

export function Tiles({ d }: { d: Data }) {
  return (
    <>
      <MirroringTile q={d.vault} />
      <ReserveTile q={d.watcher} />
      <EthTile q={d.vault} />
      <LastTradeTile q={d.outcomes} tokens={d.tokens} vault={d.pair.vault as Address} />
    </>
  );
}

// ---- needs attention -------------------------------------------------------------------------------------------------------

export function NeedsAttention({ d }: { d: Data }) {
  const v = d.vault.data;
  const w = d.watcher.data;
  const waiting = d.vault.isPending || d.watcher.isPending;
  const items = attention(v, w, { vault: d.pair.vault, watcher: d.pair.watcher }, { lreact, eth });
  const blind = !v || !w;
  return (
    <Panel id="attention" title="Needs attention" note="Built from the live reads, never from a guess">
      {waiting ? (
        <div className={styles.tight} aria-busy="true">
          <Skeleton h={54} r={12} />
          <Skeleton h={54} r={12} w="88%" />
        </div>
      ) : (
        <div className={styles.tight}>
          {items.map((a) => (
            <Banner key={a.id} kind={a.kind} title={a.title}>
              {a.text}
            </Banner>
          ))}
          {!items.length && (
            <div className={styles.callout}>
              <StatePill kind="ok">No condition on this list is active</StatePill>
              <p className={styles.note}>
                {blind ? "Part of the data did not answer, so this list is incomplete. " : ""}
                The list covers the reserve, debts, the ETH warning, switches, latched halts, owners and bindings. It does not cover everything: see what this page cannot see, below.
              </p>
            </div>
          )}
        </div>
      )}
    </Panel>
  );
}

// ---- per base ----------------------------------------------------------------------------------------------------------------

const unit = (x: bigint | undefined, i: TokenInfo | undefined) =>
  x === undefined ? "Unknown" : isUnlimited(x) ? "Unlimited" : i ? <TokenAmount value={x} decimals={i.decimals} symbol={i.symbol} /> : x.toString();

export function BasePanel({ b, tokens }: { b: BaseState; tokens: Record<string, TokenInfo> }) {
  const info = b.local ? tokens[b.local.toLowerCase()] : undefined;
  const name = info?.symbol ?? (b.local ? shortAddr(b.local) : shortAddr(b.remote));
  if (b.active === false) {
    return (
      <Panel title={`${name} as a base asset`}>
        <EmptyState title="This base is not active">The vault lists it as removed, so nothing is bought with it. Its limits are not shown.</EmptyState>
      </Panel>
    );
  }
  const c = b.health?.controls;
  const l = b.limits;
  const exposureRatio = c && l ? used(c.currentExposure, l.maxOpenExposure) : null;
  const windowRatio = c && l ? used(c.windowSpent, l.rollingWindowBuyCap) : null;
  const pnl = c?.realizedPnl;
  return (
    <div className={styles.cols}>
      <Panel title={`Right now, ${name}`} note="From health() on the vault">
        {!c ? (
          <EmptyState title="The vault did not report this base's health">The read failed on its own. The other numbers on this page are unaffected.</EmptyState>
        ) : (
          <div className={styles.tight}>
            <Rows>
              <Row label="Open exposure" hint={exposureRatio !== null ? `${Math.round(exposureRatio * 100)}% of the limit used` : undefined}>
                <Live text={String(c.currentExposure)}>{unit(c.currentExposure, info)}</Live>
              </Row>
            </Rows>
            {exposureRatio !== null && <Meter ratio={exposureRatio} tone={exposureRatio >= 1 ? "warn" : undefined} label="Open exposure against its limit" />}
            <Rows>
              <Row label="Room left">{unit(c.exposureRoom, info)}</Row>
              <Row label="Bought in the current window" hint={l && l.rollingWindow ? `A ${Math.round(l.rollingWindow / 60)} minute window` : undefined}>
                <Live text={String(c.windowSpent)}>{unit(c.windowSpent, info)}</Live>
              </Row>
              <Row label="Realized result" hint={pnl === undefined ? undefined : pnl === 0n ? "Nothing realized" : pnl < 0n ? "A loss, in the base asset" : "A gain, in the base asset"}>
                {pnl === undefined ? "Unknown" : <span className={styles.signed}><TokenAmount value={pnl} decimals={info?.decimals ?? 18} symbol={info?.symbol} /></span>}
              </Row>
              <Row label="Failed swaps in a row" hint={l ? `The breaker latches at ${l.failureStreakThreshold}` : undefined}>
                <Live text={String(c.failureStreak)}>{c.failureStreak}</Live>
              </Row>
              <Row label="Failure breaker">{c.breakerTripped ? <StatePill kind="warn">Latched, buys halted</StatePill> : <StatePill kind="info" quiet>Not latched</StatePill>}</Row>
              <Row label="Drawdown halt">{c.drawdownTripped ? <StatePill kind="warn">Latched, buys halted</StatePill> : <StatePill kind="info" quiet>Not latched</StatePill>}</Row>
            </Rows>
          </div>
        )}
      </Panel>
      <Panel title={`Limits in force, ${name}`} note="Set by the owner, read from limits()">
        {!l ? (
          <EmptyState title="The vault did not report this base's limits">The read failed on its own. Try again in a moment.</EmptyState>
        ) : (
          <Rows>
            <Row label="Per trade, at most">{unit(l.perTradeCap, info)}</Row>
            <Row label="Open exposure, at most">{l.maxOpenExposure === 0n ? "No limit" : unit(l.maxOpenExposure, info)}</Row>
            <Row label="Bought per window, at most" hint={windowRatio !== null ? `${Math.round(windowRatio * 100)}% used` : undefined}>
              {l.rollingWindowBuyCap === 0n ? "No window cap" : unit(l.rollingWindowBuyCap, info)}
            </Row>
            <Row label="Per token, at most">{l.perTokenCap === 0n ? "No token cap" : unit(l.perTokenCap, info)}</Row>
            <Row label="No buy under">{unit(l.minBuySize, info)}</Row>
            <Row label="Halt after a loss of">{l.maxDrawdown === 0n ? "No drawdown halt" : unit(l.maxDrawdown, info)}</Row>
            <Row label="Buy tolerance">{bpsText(l.maxSlippageBps)}</Row>
            <Row label="Exit tolerance">{bpsText(l.exitSlippageBps)}</Row>
            <Row label="Price band around the pool">{b.refBandBps === undefined ? "Unknown" : bpsText(b.refBandBps)}</Row>
            <Row label="Exit band">{b.exitBandBps === undefined ? "Unknown" : b.exitBandBps === 0 ? "Off" : bpsText(b.exitBandBps)}</Row>
          </Rows>
        )}
      </Panel>
    </div>
  );
}

// ---- the three chains -------------------------------------------------------------------------------------------------------

function ChainCard({
  chain,
  role,
  block,
  readAt,
  failing,
  pending,
  address,
  extra,
  retry,
}: {
  chain: ChainKey;
  role: string;
  block?: bigint;
  readAt?: number;
  failing: boolean;
  pending: boolean;
  address: string;
  extra?: React.ReactNode;
  retry: () => void;
}) {
  const c = CHAINS[chain];
  const state = pending ? <StatePill kind="info">Reading</StatePill> : failing && !block ? <StatePill kind="bad">No answer</StatePill> : failing ? <StatePill kind="warn">Latest read failed</StatePill> : <StatePill kind="ok">Answering</StatePill>;
  return (
    <div className={styles.chain}>
      <div className={styles.chainHead}>
        <h3 className={styles.chainName}>{c.name}</h3>
        {state}
      </div>
      <p className={styles.chainRole}>{role}</p>
      {pending ? (
        <Skeleton w="70%" h={26} />
      ) : block !== undefined ? (
        <p className={styles.chainBlock}>
          <Live text={String(block)}>{fmtBlock(block)}</Live>
          <small>latest block</small>
        </p>
      ) : (
        <p className={styles.chainRole}>
          <Unanswered source={chain} retry={retry} />
        </p>
      )}
      {extra}
      <div className={styles.chainFoot}>
        <AddressChip address={address} chain={chain} />
        {readAt !== undefined && <LastRead at={readAt} everyMs={everyMs[chain]} failing={failing} />}
      </div>
    </div>
  );
}

export function Chains({ d }: { d: Data }) {
  const L = d.leader;
  const W = d.watcher;
  const V = d.vault;
  return (
    <Panel id="chains" title="The three chains" note="Each is read on its own, so one failing never blanks the others">
      <div className={styles.chains}>
        <ChainCard chain="unichain" role="The leader swaps here. This wallet is the one being followed." block={L.data?.block} readAt={L.data?.readAt} failing={L.isError} pending={L.isPending} address={d.pair.leader} retry={() => L.refetch()} />
        <ChainCard chain="lasna" role="The watcher reacts here. It is paid from its reserve." block={W.data?.block} readAt={W.data?.readAt} failing={W.isError} pending={W.isPending} address={d.pair.watcher} retry={() => W.refetch()} />
        <ChainCard chain="base" role="The vault trades here. It holds your funds, and only the owner can withdraw." block={V.data?.block} readAt={V.data?.readAt} failing={V.isError} pending={V.isPending} address={d.pair.vault} retry={() => V.refetch()} />
      </div>
      <p className={styles.note} style={{ marginTop: 14 }}>
        Block numbers are each chain's own, read from the node that answered. The recorded trade (Unichain block {fmtBlock(RECORDED_BUY[0].block)} to Base block{" "}
        {fmtBlock(RECORDED_BUY[3].block)}) shows the order of the three steps; the Activity page will show every trade the same way.
      </p>
    </Panel>
  );
}

// ---- what the page cannot see ---------------------------------------------------------------------------------------------

export function Blind() {
  return (
    <Panel id="blind" title="What this page cannot see">
      <ul className={styles.notes}>
        <li>The drawdown halt shows only after a buy has evaluated it, and never in exit-only mode. A base that is not configured reads as healthy with unlimited room.</li>
        <li>The reserve and ETH states compare the live balance with the owner's marks. The contracts' own warnings are events raised at the next call, so a contract in debt may raise none.</li>
        <li>A leader swap that never reached the vault and one that was never eligible look the same from here. The Leader page will line the leader's transactions up against the vault's events.</li>
        <li>A debt is shown separately from the balance, because payment is all or nothing: a balance can look fine while swaps are not delivered.</li>
      </ul>
      <p className={styles.note} style={{ marginTop: 10 }}>
        The wording comes from the README's{" "}
        <a href={repoFile("README.md")} target="_blank" rel="noopener noreferrer">
          funding and debt notes<span className="sr"> (opens GitHub)</span>
        </a>
        .
      </p>
    </Panel>
  );
}
