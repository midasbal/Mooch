// Plain-language sentences for events (APP-plan 8.3). One function per tab. Amounts are never rounded silently: the formatted
// amount comes with its exact value, so a component can put the exact value on hover.
import { amount, bpsText, fmtBlock } from "./format.ts";
import type { Evt, TradeRow } from "./events.ts";
import { watcherReason, vaultReason, type Tone } from "../reasons.ts";
import { TOKENS } from "../registry.ts";
import type { Kind } from "../../components/ui/StatePill.tsx";

const byAddress = new Map<string, { symbol: string; decimals: number }>();
for (const t of Object.values(TOKENS)) byAddress.set(t.address.toLowerCase(), { symbol: t.symbol, decimals: t.decimals });

export const knownToken = (a: unknown) => byAddress.get(String(a).toLowerCase());
const short = (a: unknown) => `${String(a).slice(0, 6)}...${String(a).slice(-4)}`;
export const tokenName = (a: unknown) => knownToken(a)?.symbol ?? short(a);
const ZERO = "0x0000000000000000000000000000000000000000";

/** An amount of a token the app knows the decimals of; otherwise the raw number, said to be raw. */
export function amt(a: unknown, value: unknown): string {
  const t = knownToken(a);
  if (typeof value !== "bigint") return "an unknown amount";
  return t ? `${amount(value, t.decimals, 8).short} ${t.symbol}` : `${value.toString()} (raw units of ${short(a)})`;
}

export const toneKind = (t: Tone): Kind => (t === "fault" ? "bad" : t === "attention" ? "warn" : "info");

export type Outcome = "bought" | "sold" | "skipped" | "waiting" | "no-event" | "watcher-skipped";

export interface Described {
  outcome: Outcome;
  kind: Kind;
  muted: boolean;
  headline: string;
  detail: string;
  /** the reason's label, for skipped trades */
  reason?: string;
}

/** After this long without a vault event, a leader swap the watcher saw is shown as "no vault event" (APP-plan 3.7; changeable only here). */
export const GRACE_MS = 60_000;

export function describeTrade(r: TradeRow, now: number): Described {
  const o = r.outcome;
  if (o?.name === "Mirrored") {
    const a = o.args as { isBuy: boolean; token: string; base: string; amountIn: bigint; amountOut: bigint; clipped: boolean };
    const clipped = a.clipped ? " A limit cut the size." : "";
    return a.isBuy
      ? { outcome: "bought", kind: "ok", muted: false, headline: "Bought", detail: `${amt(a.token, a.amountOut)} for ${amt(a.base, a.amountIn)}.${clipped}` }
      : { outcome: "sold", kind: "ok", muted: false, headline: "Sold", detail: `${amt(a.token, a.amountIn)} for ${amt(a.base, a.amountOut)}.${clipped}` };
  }
  if (o?.name === "Skipped") {
    const rr = vaultReason(Number(o.args.reason));
    return { outcome: "skipped", kind: toneKind(rr.tone), muted: rr.tone === "market" || rr.tone === "asSet", headline: "Skipped", detail: rr.text, reason: rr.label };
  }
  if (r.watcherSkip) {
    const rr = watcherReason(Number(r.watcherSkip.args.reason));
    return { outcome: "watcher-skipped", kind: toneKind(rr.tone), muted: rr.tone === "market", headline: "Skipped by the watcher", detail: rr.text, reason: rr.label };
  }
  const seen = r.swap?.at ?? r.swap?.arrivedAt ?? r.arrivedAt;
  if (seen && now - seen > GRACE_MS) {
    return {
      outcome: "no-event",
      kind: "bad",
      muted: false,
      headline: "No vault event",
      detail:
        "The watcher saw this swap, and the vault has not reported on it. A paused watcher, a debt on either side, an ambiguous transaction or a delivery that did not arrive all look like this. From here a missed delivery and a swap that was never eligible look the same.",
    };
  }
  return { outcome: "waiting", kind: "info", muted: false, headline: "Waiting for the vault", detail: "The watcher saw the leader's swap and asked the vault to follow. The vault has not answered yet." };
}

export function swapLine(r: TradeRow): string | null {
  const s = r.swap;
  if (!s) return null;
  return `The leader sold ${amt(s.args.tokenOut, s.args.amountOut)} for ${amt(s.args.tokenIn, s.args.amountIn)}.`;
}

export function detailLines(r: TradeRow): string[] {
  const out: string[] = [];
  for (const d of r.details) {
    if (d.name === "Realized") {
      const pnl = d.args.realizedPnl as bigint;
      out.push(`Realized ${pnl < 0n ? "a loss" : pnl > 0n ? "a gain" : "nothing"}: ${amt(d.args.base, pnl)} (cost released ${amt(d.args.base, d.args.costReleased)}).`);
    } else if (d.name === "LeaderPositionUpdated") {
      out.push(`The leader's tracked position in ${tokenName(d.args.token)} went from ${amt(d.args.token, d.args.positionBefore)} to ${amt(d.args.token, d.args.positionAfter)}.`);
    } else if (d.name === "ExitResidual") {
      out.push(`The leader is out of ${tokenName(d.args.token)} and the vault still holds ${amt(d.args.token, d.args.amount)} of it.`);
    }
  }
  return out;
}

// ---- warnings and health ------------------------------------------------------------------------------------------------------------------

export interface Line {
  key: string;
  evt: Evt;
  kind: Kind;
  muted?: boolean;
  title: string;
  text: string;
}

export function describeWarning(e: Evt): Line | null {
  const a = e.args;
  const base = (kind: Kind, title: string, text: string, muted = false): Line => ({ key: e.key, evt: e, kind, title, text, muted });
  switch (`${e.side}:${e.name}`) {
    case "vault:BuyBreakerTripped":
      return base("warn", "Buys halted by the failure breaker", `${a.failureStreak} failed swaps in a row reached the limit of ${a.threshold}. It stays latched until the owner resumes buys.`);
    case "vault:DrawdownHaltTripped":
      return base("warn", "Buys halted by the drawdown limit", `Realized result ${amt(a.base, a.realizedPnl as bigint)} against a baseline of ${amt(a.base, a.baseline as bigint)} passed the limit of ${amt(a.base, a.maxDrawdown as bigint)}.`);
    case "vault:BuysResumed":
      return base("ok", "Buys resumed", `The owner cleared the halts and set the drawdown baseline to ${amt(a.base, a.newBaseline as bigint)}.`);
    case "vault:EthLow":
      return base("warn", "The vault's ETH went under its warning", `${amount(a.balance as bigint, 18, 8).short} ETH was left, the warning is ${amount(a.threshold as bigint, 18, 8).short} ETH.`);
    case "watcher:ReserveLow":
      return base(Number(a.level) >= 2 ? "bad" : "warn", Number(a.level) >= 2 ? "The reserve went under the critical mark" : "The reserve went under the low mark", `${amount(a.balance as bigint, 18, 6).short} lREACT was left, the mark is ${amount(a.threshold as bigint, 18, 6).short} lREACT.`);
    case "watcher:PausedChanged":
      return a.paused ? base("warn", "The watcher was paused", "Leader swaps seen while it is paused are never replayed.") : base("ok", "The watcher was unpaused", "It follows the leader again from here.");
    case "watcher:RetiredPermanently":
      return base("bad", "The watcher was retired", "A retired watcher never reacts again. This is permanent.");
    case "vault:Skipped": {
      const r = vaultReason(Number(a.reason));
      return r.tone === "attention" || r.tone === "fault" ? base(toneKind(r.tone), `A trade was skipped: ${r.label}`, r.text) : null;
    }
    case "watcher:Skipped": {
      const r = watcherReason(Number(a.reason));
      return r.tone === "attention" ? base("warn", `A swap was skipped: ${r.label}`, r.text) : null;
    }
    default:
      return null;
  }
}

// ---- changes by the owner ------------------------------------------------------------------------------------------------------------------

export function describeAdmin(e: Evt): Line | null {
  const a = e.args;
  const w = e.side === "watcher";
  const line = (title: string, text = ""): Line => ({ key: e.key, evt: e, kind: "info", title, text });
  const bps = (v: unknown) => `${Number(v).toLocaleString("en-US")} bps (${bpsText(Number(v))})`;
  switch (`${e.side}:${e.name}`) {
    case "vault:EnabledChanged":
      return line(a.enabled ? "The owner switched mirroring on" : "The owner switched mirroring off", a.enabled ? "Buys and sells follow the leader again." : "Nothing follows, and exits are stopped too.");
    case "vault:ExitOnlyChanged":
      return line(a.exitOnly ? "The owner set exit-only mode" : "The owner cleared exit-only mode", a.exitOnly ? "No new buys. Sells still follow." : "Buys follow the leader again.");
    case "vault:RefBandSet":
      return line(`The owner set the price band to ${bps(a.bps)}`, `For the base ${tokenName(a.remoteBase)}.`);
    case "vault:ExitBandSet":
      return line(Number(a.bps) === 0 ? "The owner turned the exit band off" : `The owner set the exit band to ${bps(a.bps)}`, `For the base ${tokenName(a.remoteBase)}.`);
    case "vault:LimitsUpdated": {
      const l = a.limits as Record<string, bigint | number>;
      return line(`The owner changed the limits for ${tokenName(a.remoteBase)}`, `Per trade ${amt(a.remoteBase, l.perTradeCap as bigint)}, open exposure ${amt(a.remoteBase, l.maxOpenExposure as bigint)}, buy tolerance ${bpsText(Number(l.maxSlippageBps))}, exit tolerance ${bpsText(Number(l.exitSlippageBps))}.`);
    }
    case "vault:BaseConfigured":
      return line(`The owner configured ${tokenName(a.remote)} as a base asset`, `The vault trades ${tokenName(a.local)} for it (${a.decimals} decimals).`);
    case "vault:BaseRemoved":
      return line(`The owner removed the base asset ${tokenName(a.remote)}`);
    case "vault:TokenConfigured":
      return line(`The owner configured the token ${tokenName(a.remote)}`, `Traded against ${tokenName(a.remoteBase)} in a pool with fee ${Number(a.fee).toLocaleString("en-US")} and tick spacing ${Number(a.tickSpacing).toLocaleString("en-US")}.`);
    case "vault:TokenRemoved":
      return line(`The owner removed the token ${tokenName(a.remote)}`, "Its exits are hidden from the vault's view; the inventory stays and a withdrawal recovers it.");
    case "vault:PoolRemoved":
      return line(`The owner removed the pool for ${tokenName(a.remoteToken)} against ${tokenName(a.remoteBase)}`);
    case "vault:EthLowThresholdSet":
      return line(BigInt(a.threshold as bigint) === 0n ? "The owner turned the ETH warning off" : `The owner set the ETH warning to ${amount(a.threshold as bigint, 18, 8).short} ETH`);
    case "vault:LeaderPositionReset":
      return line(`The owner reset the tracked leader position in ${tokenName(a.token)}`, `It was ${amt(a.token, a.positionBefore)}.`);
    case "vault:Withdrawn":
      return line(`The owner withdrew ${String(a.token) === ZERO ? `${amount(a.amount as bigint, 18, 8).short} ETH` : amt(a.token, a.amount)}`, `Sent to ${short(a.to)}.`);
    case "vault:OwnershipTransferStarted":
    case "watcher:OwnershipTransferStarted":
      return line(`Ownership of the ${w ? "watcher" : "vault"} was offered to ${short(a.newOwner)}`, "It takes effect only when they accept.");
    case "vault:OwnershipTransferCancelled":
    case "watcher:OwnershipTransferCancelled":
      return line(`The offer of ${w ? "watcher" : "vault"} ownership to ${short(a.cancelledPending)} was cancelled`);
    case "vault:OwnershipTransferred":
    case "watcher:OwnershipTransferred":
      return line(`Ownership of the ${w ? "watcher" : "vault"} passed to ${short(a.newOwner)}`, `Previous owner ${short(a.previousOwner)}.`);
    case "watcher:TokenAdded":
      return line(`The owner added ${tokenName(a.token)} to the watched tokens`);
    case "watcher:TokenRemoved":
      return line(`The owner removed ${tokenName(a.token)} from the watched tokens`);
    case "watcher:VaultSet":
      return line("The watcher was bound to a vault", `The vault is ${short(a.vault)}. This can be done once.`);
    case "watcher:ReserveThresholdsSet":
      return line("The owner set the reserve marks", `Low ${amount(a.low as bigint, 18, 6).short} lREACT, critical ${amount(a.critical as bigint, 18, 6).short} lREACT.`);
    case "watcher:ReserveWithdrawn":
      return line(`The owner withdrew ${amount(a.amount as bigint, 18, 6).short} lREACT from the reserve`, `Sent to ${short(a.to)}.`);
    default:
      return null;
  }
}

export { fmtBlock };
