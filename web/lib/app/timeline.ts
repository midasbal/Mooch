// The reconcile timeline (APP-plan 5.3, 3.7): each leader transaction next to what the watcher and the vault did about it. The state of a
// transaction comes from real events only; the app never says a swap was "missed" without the absence of an event to point at, and it
// says what that absence can and cannot mean (a missed delivery and a swap that was never eligible look the same from the vault).
import { amt, GRACE_MS, toneKind, tokenName } from "./describe.ts";
import type { TradeRow } from "./events.ts";
import type { LeaderTx } from "./leader.ts";
import { vaultReason, watcherReason } from "../reasons.ts";
import type { Kind } from "../../components/ui/StatePill.tsx";
import { amount } from "./format.ts";

export type Mark = "before-pair" | "mirrored" | "skipped" | "watcher-skipped" | "waiting" | "reached-reactive" | "no-event" | "not-followable";

export interface Item {
  tx: LeaderTx;
  row?: TradeRow;
  mark: Mark;
  kind: Kind;
  muted: boolean;
  headline: string;
  detail: string;
  /** what the leader did, in words (swaps only) */
  said?: string;
  /** reasons the README gives for a swap with no vault event, with the ones that apply to this pair right now first */
  hints: string[];
  /** Base block time minus Unichain block time, whole seconds, once the vault has answered */
  lag?: number;
}

/** Facts about the pair right now that explain a missing event (read live, never guessed). */
export interface Context {
  /** when this vault and watcher came to exist (ms): a swap before it could not have been followed */
  since?: number;
  watcherPaused?: boolean;
  watcherRetired?: boolean;
  watcherDebt?: bigint;
  vaultDebt?: bigint;
  vaultEnabled?: boolean;
  watcherBalance?: bigint;
  watcherCritical?: bigint;
}

const GENERIC = [
  "The transaction was ambiguous: more than one pair in one transaction, which the watcher skips.",
  "A leg was native ETH, which is not followed in either direction.",
  "The swap went through a router that this watcher does not see as one pair.",
  "A delivery from Reactive did not arrive. Reactive documents no promise that every log is delivered.",
];

export function hintsFor(c: Context): string[] {
  const out: string[] = [];
  if (c.watcherRetired) out.push("The watcher is retired: it never reacts again.");
  else if (c.watcherPaused) out.push("The watcher is paused: swaps it sees while paused are never replayed.");
  if (c.watcherDebt && c.watcherDebt > 0n) out.push(`The watcher owes a debt of ${amount(c.watcherDebt, 18, 6).short} lREACT on the system contract: payment is all or nothing, and swaps are not delivered while it is owed.`);
  if (c.vaultDebt && c.vaultDebt > 0n) out.push(`The vault owes a debt of ${amount(c.vaultDebt, 18, 6).short} ETH on the callback proxy: a delivery may be refused until it is paid.`);
  if (c.watcherBalance !== undefined && c.watcherCritical && c.watcherCritical > 0n && c.watcherBalance < c.watcherCritical) out.push("The watcher's reserve is under its critical mark: reactions may not be paid for.");
  if (c.vaultEnabled === false) out.push("The vault is switched off: it reports a Skipped for a swap it receives, so this one did not reach it.");
  return [...out, ...GENERIC];
}

export function buildTimeline(txs: LeaderTx[], rows: Map<string, TradeRow>, now: number, ctx: Context): Item[] {
  return txs.map((tx) => {
    const row = rows.get(tx.hash.toLowerCase());
    if (tx.kind !== "swap") {
      return { tx, mark: "not-followable", kind: "info", muted: true, headline: "Not followable", detail: tx.why ?? "This is not a swap the watcher follows.", hints: [] };
    }
    // before this pair existed: nothing was subscribed or deployed to follow it, so a missing event is no fault of the pair
    if (ctx.since && tx.at && tx.at < ctx.since && !row) {
      return { tx, mark: "before-pair" as const, kind: "info" as const, muted: true, headline: "Before this pair", detail: "The leader made this swap before this vault and watcher existed, so nothing could follow it.", said: `The leader sold ${amt(tx.out!.token, tx.out!.value)} for ${amt(tx.in!.token, tx.in!.value)}.`, hints: [] };
    }
    const said = `The leader sold ${amt(tx.out!.token, tx.out!.value)} for ${amt(tx.in!.token, tx.in!.value)}.`;
    const base = { tx, row, said, hints: [] as string[] };
    const o = row?.outcome;
    if (o?.name === "Mirrored") {
      const a = o.args as { isBuy: boolean; token: string; base: string; amountIn: bigint; amountOut: bigint; clipped: boolean };
      const detail = a.isBuy ? `Bought ${amt(a.token, a.amountOut)} for ${amt(a.base, a.amountIn)}.` : `Sold ${amt(a.token, a.amountIn)} for ${amt(a.base, a.amountOut)}.`;
      const lag = o.at && tx.at ? Math.round((o.at - tx.at) / 1000) : undefined;
      return { ...base, mark: "mirrored" as const, kind: "ok" as const, muted: false, headline: "Followed", detail: `${detail}${a.clipped ? " A limit cut the size." : ""}`, lag };
    }
    if (o?.name === "Skipped") {
      const r = vaultReason(Number(o.args.reason));
      const lag = o.at && tx.at ? Math.round((o.at - tx.at) / 1000) : undefined;
      return { ...base, mark: "skipped" as const, kind: toneKind(r.tone), muted: r.tone === "market" || r.tone === "asSet", headline: `Skipped: ${r.label}`, detail: r.text, lag };
    }
    if (row?.watcherSkip) {
      const r = watcherReason(Number(row.watcherSkip.args.reason));
      return { ...base, mark: "watcher-skipped" as const, kind: toneKind(r.tone), muted: r.tone === "market", headline: `Skipped by the watcher: ${r.label}`, detail: r.text };
    }
    const seen = tx.at ?? tx.arrivedAt;
    const late = !!seen && now - seen > GRACE_MS;
    if (row?.swap) {
      if (!late) return { ...base, mark: "reached-reactive" as const, kind: "info" as const, muted: false, headline: "Reached Reactive", detail: "The watcher saw the swap and asked the vault to follow. The vault has not answered yet." };
      return { ...base, mark: "no-event" as const, kind: "bad" as const, muted: false, headline: "No vault event", detail: "The watcher saw this swap and the vault never reported on it, after 60 seconds. The request may not have been delivered. A delivery cannot be told apart from one the vault was never going to act on.", hints: hintsFor(ctx) };
    }
    if (!late) return { ...base, mark: "waiting" as const, kind: "info" as const, muted: false, headline: "Waiting for Reactive", detail: "The leader swapped. Reactive has not reported the swap yet." };
    return { ...base, mark: "no-event" as const, kind: "bad" as const, muted: false, headline: "No vault event", detail: "Neither the watcher nor the vault reported on this swap, after 60 seconds. It may be one the watcher is not built to see, or one it missed. From here they look the same.", hints: hintsFor(ctx) };
  });
}

export const counts = (items: Item[]) => ({
  swaps: items.filter((i) => i.tx.kind === "swap").length,
  followed: items.filter((i) => i.mark === "mirrored").length,
  skipped: items.filter((i) => i.mark === "skipped" || i.mark === "watcher-skipped").length,
  noEvent: items.filter((i) => i.mark === "no-event").length,
  before: items.filter((i) => i.mark === "before-pair").length,
  pending: items.filter((i) => i.mark === "waiting" || i.mark === "reached-reactive").length,
});

export { tokenName };
