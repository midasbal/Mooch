// The leader's side (APP-plan 3.7): the leader's own transfers of the followed tokens on Unichain, grouped by transaction and classified from
// the transfers themselves, ready to be joined by hash to what the watcher and the vault did about each (lib/app/events.ts).
//   history  the explorer's token-transfer pages for the leader (never polled, a request budget shared with the rest of the app)
//   live     eth_getLogs of Transfer from or to the leader, in slices Unichain accepts (900 blocks), every 5 s while the tab is visible
// A leader transaction is "followable" when its transfers are one token out of the leader and a different token in, both against the
// PoolManager: that is the shape the watcher detects. Anything else (a router in the middle, a native-ETH leg, a liquidity change) is
// shown as not followable, with no event expected from the watcher or the vault.
import { decodeEventLog, parseAbiItem, type Address, type Hex } from "viem";
import { INFRA } from "../registry.ts";
import { RateLimited, BudgetUsed, tokenTransfersPage, type TransfersPage } from "./blockscout.ts";
import { withRpc } from "./clients.ts";
import { briefError } from "./health.ts";

export interface Transfer {
  token: string;
  from: string;
  to: string;
  value: bigint;
  index: number;
}
export type Kind =
  /** one token out and a different one in, both against the PoolManager: the shape the watcher follows */
  | "swap"
  /** the leader's tokens moved, but not as a swap against the PoolManager */
  | "other";

export interface LeaderTx {
  hash: string;
  block: number;
  /** ms since epoch, when known */
  at?: number;
  transfers: Transfer[];
  kind: Kind;
  out?: Transfer;
  in?: Transfer;
  /** why it is not a swap the watcher follows, in words */
  why?: string;
  /** ms when this app first saw it live (not for history) */
  arrivedAt?: number;
}

const TRANSFER = parseAbiItem("event Transfer(address indexed from, address indexed to, uint256 value)");
const same = (a: string, b: string) => a.toLowerCase() === b.toLowerCase();

/** Classifies one transaction from the leader's transfers in it. */
export function classify(leader: string, transfers: Transfer[]): Pick<LeaderTx, "kind" | "out" | "in" | "why"> {
  const pm = INFRA.poolManagerUnichain.address;
  const outs = transfers.filter((t) => same(t.from, leader));
  const ins = transfers.filter((t) => same(t.to, leader));
  if (outs.length === 1 && ins.length === 1 && !same(outs[0].token, ins[0].token)) {
    if (same(outs[0].to, pm) && same(ins[0].from, pm)) return { kind: "swap", out: outs[0], in: ins[0] };
    return { kind: "other", why: "The tokens did not move against the PoolManager: a router or another venue was in between, so there is no pair for the watcher to detect." };
  }
  if (outs.length && !ins.length) return { kind: "other", why: "The leader only sent tokens: a transfer or a liquidity change, not a swap." };
  if (ins.length && !outs.length) return { kind: "other", why: "The leader only received tokens: a transfer or a liquidity change, not a swap." };
  return { kind: "other", why: "More than one token moved each way, so this is not one clean pair." };
}

function group(leader: string, items: Transfer[], meta: Map<string, { block: number; at?: number; arrivedAt?: number }>): LeaderTx[] {
  const by = new Map<string, Transfer[]>();
  for (const t of items) {
    const h = (t as Transfer & { hash: string }).hash.toLowerCase();
    by.set(h, [...(by.get(h) ?? []), t]);
  }
  return [...by.entries()].map(([hash, transfers]) => ({ hash, ...meta.get(hash)!, transfers, ...classify(leader, transfers) }));
}

export interface LeaderState {
  version: number;
  txs: LeaderTx[];
  loaded: boolean;
  history: { kind: "ok" | "rate-limited" | "budget" | "failed"; retryMs?: number; detail?: string };
  tail: { ok: boolean; detail?: string };
  more: boolean;
  head: number | null;
}

type Listener = () => void;

export class LeaderStore {
  readonly leader: Address;
  tokens: Address[];
  private map = new Map<string, LeaderTx>();
  private raw = new Map<string, Transfer & { hash: string }>();
  private meta = new Map<string, { block: number; at?: number; arrivedAt?: number }>();
  private listeners = new Set<Listener>();
  private snap: LeaderState;
  private cursor: TransfersPage["next_page_params"] = null;
  private exhausted = false;
  private timer: ReturnType<typeof setInterval> | null = null;
  private last = 0;
  private busy = false;

  constructor(leader: Address, tokens: Address[]) {
    this.leader = leader;
    this.tokens = tokens;
    this.snap = { version: 0, txs: [], loaded: false, history: { kind: "ok" }, tail: { ok: true }, more: true, head: null };
  }
  subscribe = (cb: Listener) => {
    this.listeners.add(cb);
    return () => this.listeners.delete(cb);
  };
  getSnapshot = () => this.snap;

  private rebuild(patch: Partial<LeaderState> = {}) {
    const all = [...this.raw.values()];
    const txs = group(this.leader, all, this.meta).sort((a, b) => (b.at ?? Date.now()) - (a.at ?? Date.now()) || b.block - a.block);
    this.snap = { ...this.snap, ...patch, txs, version: this.snap.version + 1 };
    this.listeners.forEach((l) => l());
  }

  private addTransfer(hash: string, block: number, t: Transfer, at?: number, arrivedAt?: number) {
    const key = `${hash.toLowerCase()}:${t.index}:${t.token.toLowerCase()}`;
    if (this.raw.has(key)) return false;
    this.raw.set(key, { ...t, hash: hash.toLowerCase() });
    const m = this.meta.get(hash.toLowerCase());
    this.meta.set(hash.toLowerCase(), { block, at: m?.at ?? at, arrivedAt: m?.arrivedAt ?? arrivedAt });
    return true;
  }

  start() {
    if (this.timer) return;
    void this.loadHistory(2);
    this.timer = setInterval(() => document.visibilityState === "visible" && void this.tick(), 5000);
    document.addEventListener("visibilitychange", this.onVisible);
  }
  stop() {
    if (this.timer) clearInterval(this.timer);
    this.timer = null;
    document.removeEventListener("visibilitychange", this.onVisible);
  }
  private onVisible = () => document.visibilityState === "visible" && void this.tick();

  setTokens(tokens: Address[]) {
    if (tokens.join() !== this.tokens.join()) this.tokens = tokens;
  }

  async loadHistory(pages: number) {
    try {
      for (let i = 0; i < pages && !this.exhausted; i++) {
        const p = await tokenTransfersPage("unichain", this.leader, this.cursor);
        for (const it of p.items) {
          this.addTransfer(it.transaction_hash, Number(it.block_number), { token: it.token.address_hash, from: it.from.hash, to: it.to.hash, value: BigInt(it.total.value), index: Number(it.log_index) }, Date.parse(it.timestamp));
        }
        this.cursor = p.next_page_params;
        if (!p.next_page_params) this.exhausted = true;
      }
      this.rebuild({ loaded: true, history: { kind: "ok" }, more: !this.exhausted });
    } catch (e) {
      const history = e instanceof RateLimited ? ({ kind: "rate-limited", retryMs: e.retryAfterMs } as const) : e instanceof BudgetUsed ? ({ kind: "budget" } as const) : ({ kind: "failed", detail: briefError(e) } as const);
      this.rebuild({ loaded: true, history });
    }
  }
  async loadMore() {
    this.rebuild({ history: { kind: "ok" } });
    await this.loadHistory(1);
  }

  /** The live tail: Transfer events from or to the leader, for the followed tokens, since the last block seen. */
  private async tick() {
    if (this.busy || !this.tokens.length) return;
    this.busy = true;
    try {
      const head = Number(await withRpc("unichain", (c) => c.getBlockNumber()));
      if (!this.last) this.last = head;
      let from = this.last + 1;
      if (head - this.last > 1800) from = head - 900; // a sleeping tab: the gap is left to the explorer's history
      let added = 0;
      const arrivedAt = Date.now();
      for (let a = from; a <= head; a += 900) {
        const b = Math.min(head, a + 899);
        for (const side of ["from", "to"] as const) {
          const logs = await withRpc("unichain", (c) => c.getLogs({ address: this.tokens, event: TRANSFER, args: { [side]: this.leader }, fromBlock: BigInt(a), toBlock: BigInt(b) } as never));
          for (const l of logs as unknown as { args: { from: string; to: string; value: bigint }; address: string; blockNumber: bigint; transactionHash: Hex; logIndex: number }[]) {
            if (this.addTransfer(l.transactionHash, Number(l.blockNumber), { token: l.address, from: l.args.from, to: l.args.to, value: l.args.value, index: l.logIndex }, undefined, arrivedAt)) added++;
          }
        }
      }
      this.last = head;
      if (added) await this.fillTimes();
      this.rebuild({ tail: { ok: true }, head });
    } catch (e) {
      this.rebuild({ tail: { ok: false, detail: briefError(e) } });
    } finally {
      this.busy = false;
    }
  }

  private async fillTimes() {
    const need = [...new Set([...this.meta.values()].filter((m) => !m.at).map((m) => m.block))].slice(0, 30);
    await Promise.all(
      need.map(async (n) => {
        try {
          const blk = await withRpc("unichain", (c) => c.getBlock({ blockNumber: BigInt(n) }));
          for (const m of this.meta.values()) if (m.block === n && !m.at) m.at = Number(blk.timestamp) * 1000;
        } catch {
          /* the time stays unknown */
        }
      }),
    );
  }
}

const stores = new Map<string, LeaderStore>();
export function leaderStore(leader: Address, tokens: Address[]): LeaderStore {
  const k = leader.toLowerCase();
  let s = stores.get(k);
  if (!s) stores.set(k, (s = new LeaderStore(leader, tokens)));
  else s.setTokens(tokens);
  return s;
}

export { decodeEventLog };
