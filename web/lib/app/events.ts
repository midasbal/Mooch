// The event pipeline (APP-plan 3.3): every event of the vault (Base) and the watcher (Lasna), from three kinds of source, joined by
// the leader's transaction hash.
//   history   Blockscout pages for the vault (never polled, a request budget), eth_getLogs windows walked backwards for the watcher
//   live      eth_getLogs from the last block seen, in slices the endpoints accept (Base 150 blocks, Lasna 25,000), only while visible
//   times     block timestamps (getBlock) and the leader's own transaction on Unichain (receipt and block)
// Events are decoded with OUR ABI. A store per vault keeps them, so leaving a page and coming back does not read everything again.
import { decodeEventLog, type Abi, type Address, type Hex } from "viem";
import { vaultAbi } from "../abi/vault.ts";
import { watcherAbi } from "../abi/watcher.ts";
import { decodeLog, logsPage, RateLimited, BudgetUsed, type LogsPage } from "./blockscout.ts";
import { withRpc } from "./clients.ts";
import { briefError } from "./health.ts";

export interface Evt {
  key: string;
  side: "vault" | "watcher";
  chain: "base" | "lasna";
  name: string;
  args: Record<string, unknown>;
  block: number;
  /** ms since epoch, when known */
  at?: number;
  hash: string;
  index: number;
  /** ms since epoch when this app first saw it arrive live; undefined for history */
  arrivedAt?: number;
}

const V = vaultAbi as unknown as Abi;
const W = watcherAbi as unknown as Abi;

export const VAULT_TRADE = new Set(["Mirrored", "Skipped"]);
export const VAULT_DETAIL = new Set(["Realized", "LeaderPositionUpdated", "ExitResidual"]);
export const VAULT_WARN = new Set(["BuyBreakerTripped", "DrawdownHaltTripped", "BuysResumed", "EthLow"]);
export const WATCHER_TRADE = new Set(["SwapDetected", "Skipped"]);
export const WATCHER_WARN = new Set(["ReserveLow", "PausedChanged", "RetiredPermanently"]);

/** The leader's transaction hash an event is about, as 0x and 64 hex digits, or null for an event that is not about one. */
export function leaderKey(e: { args: Record<string, unknown> }): string | null {
  const v = e.args.leaderTx ?? e.args.txHash;
  if (typeof v === "string") return v.toLowerCase();
  if (typeof v === "bigint") return `0x${v.toString(16).padStart(64, "0")}`;
  return null;
}

const evtKey = (chain: string, hash: string, index: number) => `${chain}:${hash.toLowerCase()}:${index}`;

export function fromBlockscout(abi: "vault" | "watcher", d: NonNullable<ReturnType<typeof decodeLog>>): Evt {
  const chain = abi === "vault" ? "base" : "lasna";
  return { key: evtKey(chain, d.hash, d.index), side: abi, chain, name: d.name, args: d.args, block: d.block, at: d.at, hash: d.hash, index: d.index };
}

interface RawRpcLog {
  topics: readonly Hex[];
  data: Hex;
  blockNumber: bigint | null;
  transactionHash: Hex | null;
  logIndex: number | null;
}
function fromRpc(side: "vault" | "watcher", log: RawRpcLog, arrivedAt?: number): Evt | null {
  try {
    const ev = decodeEventLog({ abi: side === "vault" ? V : W, data: log.data, topics: log.topics as [Hex, ...Hex[]] });
    const chain = side === "vault" ? "base" : "lasna";
    return {
      key: evtKey(chain, log.transactionHash ?? "0x", log.logIndex ?? 0),
      side,
      chain,
      name: String(ev.eventName),
      args: (ev.args ?? {}) as unknown as Record<string, unknown>,
      block: Number(log.blockNumber ?? 0n),
      hash: log.transactionHash ?? "0x",
      index: log.logIndex ?? 0,
      arrivedAt,
    };
  } catch {
    return null;
  }
}

// ---- what each source can answer -----------------------------------------------------------------------------------------------

export const SLICE = { base: 150, lasna: 25_000 } as const;
/** Lasna accepts windows up to 29,843 blocks (lib/measured.ts); 25,000 stays clear of it. */

export async function headOf(chain: "base" | "lasna" | "unichain"): Promise<number> {
  return Number(await withRpc(chain, (c) => c.getBlockNumber()));
}

export async function logsRange(side: "vault" | "watcher", address: Address, from: number, to: number, arrivedAt?: number): Promise<Evt[]> {
  const chain = side === "vault" ? "base" : "lasna";
  const out: Evt[] = [];
  const slice = SLICE[chain];
  for (let a = from; a <= to; a += slice) {
    const b = Math.min(to, a + slice - 1);
    const logs = await withRpc(chain, (c) => c.getLogs({ address, fromBlock: BigInt(a), toBlock: BigInt(b) }));
    for (const l of logs) {
      const e = fromRpc(side, l as unknown as RawRpcLog, arrivedAt);
      if (e) out.push(e);
    }
  }
  return out;
}

export async function vaultHistory(vault: Address, next: LogsPage["next_page_params"]): Promise<{ events: Evt[]; next: LogsPage["next_page_params"] }> {
  const page = await logsPage("base", vault, next);
  const events: Evt[] = [];
  for (const raw of page.items) {
    const d = decodeLog(V, raw);
    if (d) events.push(fromBlockscout("vault", d));
  }
  return { events, next: page.next_page_params };
}

const timeCache = new Map<string, number>();
/** Block timestamps (ms). A block the node does not answer for is left out. */
export async function blockTimes(chain: "base" | "lasna" | "unichain", blocks: number[]): Promise<Record<number, number>> {
  const out: Record<number, number> = {};
  const need = [...new Set(blocks)].filter((b) => {
    const hit = timeCache.get(`${chain}:${b}`);
    if (hit !== undefined) out[b] = hit;
    return hit === undefined;
  });
  await Promise.all(
    need.map(async (b) => {
      try {
        const blk = await withRpc(chain, (c) => c.getBlock({ blockNumber: BigInt(b) }));
        const ms = Number(blk.timestamp) * 1000;
        timeCache.set(`${chain}:${b}`, ms);
        out[b] = ms;
      } catch {
        /* left out */
      }
    }),
  );
  return out;
}

export interface LeaderTx {
  block: number;
  at: number;
  status: "success" | "reverted";
}
const leaderCache = new Map<string, Promise<LeaderTx | null>>();
/** The leader's own transaction, which is what every row is about: its block and block time on Unichain. */
export function leaderTx(hash: string): Promise<LeaderTx | null> {
  const k = hash.toLowerCase();
  let p = leaderCache.get(k);
  if (!p) {
    p = (async () => {
      try {
        const r = await withRpc("unichain", (c) => c.getTransactionReceipt({ hash: k as Hex }));
        const t = (await blockTimes("unichain", [Number(r.blockNumber)]))[Number(r.blockNumber)];
        return t === undefined ? null : { block: Number(r.blockNumber), at: t, status: r.status };
      } catch {
        leaderCache.delete(k);
        return null;
      }
    })();
    leaderCache.set(k, p);
  }
  return p;
}

// ---- rows ------------------------------------------------------------------------------------------------------------------------

export interface TradeRow {
  /** the leader's transaction hash */
  key: string;
  swap?: Evt;
  watcherSkip?: Evt;
  outcome?: Evt;
  details: Evt[];
  /** the newest time we know anything about this row, for ordering */
  sortAt: number;
  arrivedAt?: number;
}

/** Groups events by the leader's transaction, newest first. A row with no vault outcome yet is a trade still waiting for one. */
export function buildRows(events: Iterable<Evt>): TradeRow[] {
  const rows = new Map<string, TradeRow>();
  const row = (k: string): TradeRow => {
    let r = rows.get(k);
    if (!r) rows.set(k, (r = { key: k, details: [], sortAt: 0 }));
    return r;
  };
  for (const e of events) {
    const k = leaderKey(e);
    if (!k) continue;
    const r = row(k);
    if (e.side === "watcher" && e.name === "SwapDetected") r.swap = e;
    else if (e.side === "watcher" && e.name === "Skipped") r.watcherSkip = e;
    else if (e.side === "vault" && VAULT_TRADE.has(e.name)) r.outcome = e;
    else if (e.side === "vault" && VAULT_DETAIL.has(e.name)) r.details.push(e);
    else continue;
    r.sortAt = Math.max(r.sortAt, e.at ?? 0);
    if (e.arrivedAt) r.arrivedAt = Math.max(r.arrivedAt ?? 0, e.arrivedAt);
  }
  return [...rows.values()]
    .filter((r) => r.swap || r.watcherSkip || r.outcome)
    .sort((a, b) => (b.sortAt || Number.MAX_SAFE_INTEGER) - (a.sortAt || Number.MAX_SAFE_INTEGER) || (b.outcome?.block ?? 0) - (a.outcome?.block ?? 0));
}

// ---- the store ---------------------------------------------------------------------------------------------------------------------

export interface SourceNote {
  kind: "ok" | "rate-limited" | "budget" | "failed";
  /** ms to wait, for a rate limit */
  retryMs?: number;
  detail?: string;
}

export interface FeedState {
  version: number;
  events: Evt[];
  /** the first history read has finished (or failed) for each source */
  loaded: { vault: boolean; watcher: boolean };
  vault: SourceNote;
  watcher: SourceNote;
  /** more vault history exists on the explorer */
  moreVault: boolean;
  /** how far back the watcher has been read: the oldest block scanned, and the block it would have to reach */
  watcherOldest: number | null;
  watcherFloor: number;
  /** a gap left by a sleeping tab, filled from the explorer, said out loud */
  gapNote: string | null;
  vaultHead: number | null;
  watcherHead: number | null;
  /** how many Lasna windows have been read, of how many */
  scan: { done: number; total: number } | null;
}

type Listener = () => void;

const BASE_TAIL_MS = 3_000;
const LASNA_TAIL_MS = 5_000;
const INITIAL_VAULT_PAGES = 2;
/** The watcher scan reads this many windows in the first go and more on request. */
const INITIAL_LASNA_WINDOWS = 4;
const MORE_LASNA_WINDOWS = 8;
const MAX_GAP_BLOCKS = 900;

export class FeedStore {
  readonly vault: Address;
  readonly watcher: Address;
  private map = new Map<string, Evt>();
  private listeners = new Set<Listener>();
  private snap: FeedState;
  private nextCursor: LogsPage["next_page_params"] = null;
  private exhausted = false;
  private lasnaFrom = 0;
  private timers: ReturnType<typeof setInterval>[] = [];
  private started = false;
  private busy = { base: false, lasna: false };
  private creation: { vault: number; watcher: number } | undefined;

  constructor(vault: Address, watcher: Address, creation?: { vault: number; watcher: number }) {
    this.vault = vault;
    this.watcher = watcher;
    this.creation = creation;
    this.snap = {
      version: 0,
      events: [],
      loaded: { vault: false, watcher: false },
      vault: { kind: "ok" },
      watcher: { kind: "ok" },
      moreVault: true,
      watcherOldest: null,
      watcherFloor: creation?.watcher ?? 0,
      gapNote: null,
      vaultHead: null,
      watcherHead: null,
      scan: null,
    };
  }

  subscribe = (cb: Listener) => {
    this.listeners.add(cb);
    return () => this.listeners.delete(cb);
  };
  getSnapshot = () => this.snap;

  private emit(patch: Partial<FeedState> = {}) {
    this.snap = { ...this.snap, ...patch, events: [...this.map.values()], version: this.snap.version + 1 };
    this.listeners.forEach((l) => l());
  }

  private add(events: Evt[]): number {
    let n = 0;
    for (const e of events) {
      const had = this.map.get(e.key);
      if (!had) {
        this.map.set(e.key, e);
        n++;
      } else if (e.at && !had.at) had.at = e.at;
    }
    return n;
  }

  /** Reads what is already there and starts the tails. Safe to call twice. */
  start() {
    if (this.started) return;
    this.started = true;
    void this.loadVaultHistory(INITIAL_VAULT_PAGES);
    // a pair whose creation block is known is read all the way back (a few dozen windows at most); any other is read a day at a time
    void this.loadWatcherHistory(this.creation ? 60 : INITIAL_LASNA_WINDOWS, true);
    const visible = () => document.visibilityState === "visible";
    this.timers.push(setInterval(() => visible() && void this.tailBase(), BASE_TAIL_MS));
    this.timers.push(setInterval(() => visible() && void this.tailLasna(), LASNA_TAIL_MS));
    document.addEventListener("visibilitychange", this.onVisible);
  }
  stop() {
    this.timers.forEach(clearInterval);
    this.timers = [];
    this.started = false;
    document.removeEventListener("visibilitychange", this.onVisible);
  }
  private onVisible = () => {
    if (document.visibilityState === "visible") {
      void this.tailBase();
      void this.tailLasna();
    }
  };

  // ---- history
  async loadVaultHistory(pages: number) {
    try {
      for (let i = 0; i < pages; i++) {
        if (this.exhausted) break;
        const { events, next } = await vaultHistory(this.vault, this.nextCursor);
        this.add(events);
        this.nextCursor = next;
        if (!next) this.exhausted = true;
      }
      await this.fillTimes();
      this.emit({ loaded: { ...this.snap.loaded, vault: true }, vault: { kind: "ok" }, moreVault: !this.exhausted });
    } catch (e) {
      this.emit({ loaded: { ...this.snap.loaded, vault: true }, vault: noteOf(e), moreVault: true });
    }
  }
  async loadMoreVault() {
    this.emit({ vault: { kind: "ok" } });
    await this.loadVaultHistory(1);
  }

  async loadWatcherHistory(windows: number, first = false) {
    try {
      const head = await headOf("lasna");
      if (first) {
        this.lasnaFrom = head + 1;
        this.emit({ watcherHead: head });
      }
      const floor = this.snap.watcherFloor;
      const total = floor ? Math.ceil((head - floor) / SLICE.lasna) + 1 : windows;
      for (let i = 0; i < windows; i++) {
        const to = this.lasnaFrom - 1;
        if (to < Math.max(floor, 1)) break;
        const from = Math.max(floor || 1, to - SLICE.lasna + 1);
        const evs = await logsRange("watcher", this.watcher, from, to);
        this.add(evs);
        this.lasnaFrom = from;
        this.emit({ watcherOldest: from, scan: { done: Math.min(total, Math.ceil((head - from + 1) / SLICE.lasna)), total }, loaded: { ...this.snap.loaded, watcher: true } });
        if (from <= (floor || 1)) break;
      }
      this.emit({ watcher: { kind: "ok" }, loaded: { ...this.snap.loaded, watcher: true }, scan: null });
      await this.fillTimes();
      this.emit();
    } catch (e) {
      this.emit({ watcher: noteOf(e), loaded: { ...this.snap.loaded, watcher: true }, scan: null });
    }
  }
  async loadMoreWatcher() {
    this.emit({ watcher: { kind: "ok" } });
    await this.loadWatcherHistory(MORE_LASNA_WINDOWS);
  }

  /** Timestamps for events that have none: the live tail and every Lasna event. Only for events that matter for what is on screen. */
  private async fillTimes(): Promise<void> {
    const need = (chain: "base" | "lasna") => [...this.map.values()].filter((e) => e.chain === chain && !e.at).map((e) => e.block);
    const [b, l] = await Promise.all([blockTimes("base", need("base").slice(0, 60)), blockTimes("lasna", need("lasna").slice(0, 120))]);
    for (const e of this.map.values()) {
      const t = (e.chain === "base" ? b : l)[e.block];
      if (t && !e.at) e.at = t;
    }
  }

  // ---- the live tail
  private lastBase = 0;
  private lastLasna = 0;
  private async tailBase() {
    if (this.busy.base) return;
    this.busy.base = true;
    try {
      const head = await headOf("base");
      if (!this.lastBase) this.lastBase = head;
      let from = this.lastBase + 1;
      if (head - this.lastBase > MAX_GAP_BLOCKS) {
        // a sleeping tab: fill the gap from the explorer's newest events, and say so
        try {
          const { events } = await vaultHistory(this.vault, null);
          const n = this.add(events.map((e) => ({ ...e, arrivedAt: undefined })));
          this.emit({ gapNote: `Filled about ${Math.round(((head - this.lastBase) * 0.2) / 60)} minutes you were away from the explorer (${n} new events).` });
        } catch {
          this.emit({ gapNote: "Some minutes you were away could not be filled: the explorer did not answer." });
        }
        from = head - SLICE.base + 1;
      }
      if (from <= head) {
        const evs = await logsRange("vault", this.vault, from, head, Date.now());
        if (this.add(evs)) {
          await this.fillTimes();
        }
      }
      this.lastBase = head;
      this.emit({ vaultHead: head });
    } catch {
      /* the next tick is the retry; the health store has the failure */
    } finally {
      this.busy.base = false;
    }
  }
  private async tailLasna() {
    if (this.busy.lasna) return;
    this.busy.lasna = true;
    try {
      const head = await headOf("lasna");
      if (!this.lastLasna) this.lastLasna = head;
      if (head > this.lastLasna) {
        const evs = await logsRange("watcher", this.watcher, this.lastLasna + 1, head, Date.now());
        if (this.add(evs)) await this.fillTimes();
        this.lastLasna = head;
      }
      this.emit({ watcherHead: head });
    } catch {
      /* the next tick is the retry */
    } finally {
      this.busy.lasna = false;
    }
  }
}

function noteOf(e: unknown): SourceNote {
  if (e instanceof RateLimited) return { kind: "rate-limited", retryMs: e.retryAfterMs };
  if (e instanceof BudgetUsed) return { kind: "budget" };
  return { kind: "failed", detail: briefError(e) };
}

const stores = new Map<string, FeedStore>();
export function feedStore(vault: Address, watcher: Address, creation?: { vault: number; watcher: number }): FeedStore {
  const k = vault.toLowerCase();
  let s = stores.get(k);
  if (!s) stores.set(k, (s = new FeedStore(vault, watcher, creation)));
  return s;
}
