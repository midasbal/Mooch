// What the Overview concludes from the reads: tile states, the runway, and the "needs attention" list. Pure functions of the
// snapshots, so every condition can be tested with a made-up snapshot (the states gallery does exactly that). The list is built
// only from conditions that can be read; it never claims the pair is "safe" (the README lists what health() cannot see).
import { parseUnits } from "viem";
import { COST } from "../facts.ts";
import type { Kind } from "../../components/ui/StatePill.tsx";
import { isUnlimited } from "./format.ts";
import { isZero, type VaultSnapshot, type WatcherSnapshot } from "./reads.ts";

const COST_PER_SWAP = parseUnits(COST.watcherLreactPerSwap, 18);

/** How many more leader swaps the reserve pays for at the measured testnet cost, rounded down to two figures once past 100. */
export function runwaySwaps(balance: bigint): number {
  const n = Number(balance / COST_PER_SWAP);
  if (n >= 100) return Math.floor(n / 10) * 10;
  return n;
}

export type Mirroring = { word: "On" | "Exit-only" | "Frozen"; kind: Kind; text: string };
export function mirroring(v: Pick<VaultSnapshot, "enabled" | "exitOnly">): Mirroring | undefined {
  if (v.enabled === undefined) return undefined;
  if (!v.enabled) return { word: "Frozen", kind: "bad", text: "Switched off. Nothing follows, and exits are stopped too." };
  if (v.exitOnly) return { word: "Exit-only", kind: "info", text: "No new buys. Sells still follow." };
  return { word: "On", kind: "ok", text: "Buys and sells follow the leader." };
}

export type Reserve = { kind: Kind; text: string };
export function reserveState(w: Pick<WatcherSnapshot, "balance" | "reserveLow" | "reserveCritical" | "retired">): Reserve | undefined {
  if (w.balance === undefined) return undefined;
  if (w.retired) return { kind: "bad", text: "Watcher retired" };
  if (w.reserveCritical !== undefined && w.reserveCritical > 0n && w.balance < w.reserveCritical) return { kind: "bad", text: "Below the critical mark" };
  if (w.reserveLow !== undefined && w.reserveLow > 0n && w.balance < w.reserveLow) return { kind: "warn", text: "Below the low mark" };
  if (!w.reserveLow || w.reserveLow === 0n) return { kind: "info", text: "No warning set" };
  return { kind: "ok", text: "Above the low mark" };
}

export type EthState = { kind: Kind; text: string };
export function ethState(v: Pick<VaultSnapshot, "ethBalance" | "ethLowThreshold">): EthState | undefined {
  if (v.ethBalance === undefined) return undefined;
  if (!v.ethLowThreshold || v.ethLowThreshold === 0n) return { kind: "info", text: "No warning set" };
  return v.ethBalance < v.ethLowThreshold ? { kind: "warn", text: "Below the warning" } : { kind: "ok", text: "Above the warning" };
}

export interface Attention {
  id: string;
  kind: Kind;
  title: string;
  text: string;
}

const rank: Record<Kind, number> = { bad: 0, warn: 1, info: 2, ok: 3 };
const same = (a?: string, b?: string) => !!a && !!b && a.toLowerCase() === b.toLowerCase();

/** `fmt` formats a wei amount for the sentence, so this file needs no decimals of its own. */
export function attention(
  vault: VaultSnapshot | undefined,
  watcher: WatcherSnapshot | undefined,
  pair: { vault: string; watcher: string },
  fmt: { lreact: (v: bigint) => string; eth: (v: bigint) => string },
): Attention[] {
  const out: Attention[] = [];
  const add = (a: Attention) => out.push(a);

  if (watcher) {
    if (watcher.retired)
      add({ id: "retired", kind: "bad", title: "The watcher is retired", text: "A retired watcher never reacts again, so nothing is mirrored. Retiring is permanent." });
    if (watcher.paused && !watcher.retired)
      add({ id: "paused", kind: "warn", title: "The watcher is paused", text: "Leader swaps seen while it is paused are never replayed." });
    if (watcher.balance !== undefined && watcher.reserveCritical && watcher.reserveCritical > 0n && watcher.balance < watcher.reserveCritical && !watcher.retired)
      add({ id: "reserve-critical", kind: "bad", title: "The reserve is below the critical mark", text: `${fmt.lreact(watcher.balance)} is left, the critical mark is ${fmt.lreact(watcher.reserveCritical)}. Swaps may stop being delivered.` });
    else if (watcher.balance !== undefined && watcher.reserveLow && watcher.reserveLow > 0n && watcher.balance < watcher.reserveLow && !watcher.retired)
      add({ id: "reserve-low", kind: "warn", title: "The reserve is below the low mark", text: `${fmt.lreact(watcher.balance)} is left, the low mark is ${fmt.lreact(watcher.reserveLow)}. Top it up by a plain transfer to the watcher.` });
    if (watcher.systemDebt !== undefined && watcher.systemDebt > 0n)
      add({ id: "watcher-debt", kind: "bad", title: "The watcher owes a debt on the system contract", text: `${fmt.lreact(watcher.systemDebt)} is owed. Payment is all or nothing, so the balance can look fine while swaps are not delivered. Anyone can call coverDebt on the watcher.` });
    if (watcher.vault !== undefined && !same(watcher.vault, pair.vault))
      add({ id: "watcher-binding", kind: "bad", title: "The watcher is bound to a different vault", text: "Its vault() is not the vault on this page, so its callbacks go elsewhere." });
    if (watcher.pendingOwner && !isZero(watcher.pendingOwner))
      add({ id: "watcher-pending", kind: "info", title: "The watcher has a pending owner", text: "An ownership transfer was started on the watcher and is not accepted yet." });
  }

  if (vault) {
    if (vault.callbackSender !== undefined && !same(vault.callbackSender, pair.watcher))
      add({ id: "vault-binding", kind: "bad", title: "The vault accepts callbacks from a different watcher", text: "Its callback sender is not the watcher on this page, so this watcher's callbacks are refused." });
    if (vault.enabled === false)
      add({ id: "frozen", kind: "warn", title: "The vault is switched off", text: "Nothing follows the leader, and exits are stopped too, until the owner switches it on." });
    if (vault.exitOnly && vault.enabled !== false)
      add({ id: "exit-only", kind: "info", title: "The vault is in exit-only mode", text: "New buys are not followed. Sells still are." });
    if (vault.proxyDebt !== undefined && vault.proxyDebt > 0n)
      add({ id: "vault-debt", kind: "bad", title: "The vault owes a debt on the callback proxy", text: `${fmt.eth(vault.proxyDebt)} is owed. The next delivery may not arrive until it is paid. Anyone can call coverDebt on the vault.` });
    if (vault.ethBalance !== undefined && vault.ethLowThreshold && vault.ethLowThreshold > 0n && vault.ethBalance < vault.ethLowThreshold)
      add({ id: "eth-low", kind: "warn", title: "The vault's ETH is below its warning", text: `${fmt.eth(vault.ethBalance)} is left, the warning is ${fmt.eth(vault.ethLowThreshold)}. Deliveries are paid from it.` });
    if (vault.pendingOwner && !isZero(vault.pendingOwner))
      add({ id: "vault-pending", kind: "info", title: "The vault has a pending owner", text: "An ownership transfer was started on the vault and is not accepted yet." });
    for (const b of vault.bases) {
      const c = b.health?.controls;
      if (b.health && !b.health.proxyDebtKnown)
        add({ id: `debt-unknown-${b.remote}`, kind: "warn", title: "The vault's debt is unknown", text: "The callback proxy did not report a debt for the vault, so it is shown as unknown, not as zero." });
      if (c?.breakerTripped)
        add({ id: `breaker-${b.remote}`, kind: "warn", title: "Buys are halted by the failure breaker", text: "It latched after repeated failed swaps. It stays latched until the owner resumes buys." });
      if (c?.drawdownTripped)
        add({ id: `drawdown-${b.remote}`, kind: "warn", title: "Buys are halted by the drawdown limit", text: "Realized losses passed the owner's limit. It stays latched until the owner resumes buys." });
    }
  }

  if (vault && watcher && vault.owner && watcher.owner && !same(vault.owner, watcher.owner))
    add({ id: "owners-differ", kind: "warn", title: "The vault and the watcher have different owners", text: "Keep them together: whoever holds one cannot change the other. Transfer both, or neither." });
  if (vault && watcher && vault.leader && watcher.leader && !same(vault.leader, watcher.leader))
    add({ id: "leader-differs", kind: "bad", title: "The vault and the watcher follow different leaders", text: "The watcher reports swaps of one wallet, and the vault only accepts another." });

  return out.sort((a, b) => rank[a.kind] - rank[b.kind]);
}

/** Share of a limit used, 0 to 1. A limit of zero, or no limit at all, has no ratio. */
export function used(value: bigint, limit: bigint): number | null {
  if (limit === 0n || isUnlimited(limit)) return null;
  return Number((value * 10_000n) / limit) / 10_000;
}
