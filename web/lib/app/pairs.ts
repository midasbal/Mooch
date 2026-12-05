// Pairs (APP-plan 1.2): the demo pair by default, any other vault by ?vault=0x... on any page. A pair is only accepted after the
// vault and its watcher are read and point at each other; otherwise the app says what is wrong and offers the demo.
import { getAddress, isAddress, type Address } from "viem";
import { vaultAbi } from "../abi/vault.ts";
import { watcherAbi } from "../abi/watcher.ts";
import { DEMO_PAIR, TEST_PAIR, type Pair } from "../registry.ts";
import { multicallSettled, withRpc } from "./clients.ts";

export interface ResolvedPair {
  isDemo: boolean;
  /** 'demo' and 'test' are in the registry (lib/registry.ts); 'other' is any vault opened by address */
  key: "demo" | "test" | "other";
  /** the registry's entry, with the tokens and pool facts the app cannot read from the vault */
  registry?: Pair;
  label: string;
  vault: Address;
  watcher: Address;
  leader: Address;
  /** the vault's owner as read, or undefined when that read failed (never a guess) */
  owner?: Address;
  /** the base assets the vault uses, on the leader's chain. null: read them from the vault's history (not the demo) */
  bases: { remote: Address }[] | null;
}

function fromRegistry(p: Pair, key: "demo" | "test"): ResolvedPair {
  return {
    isDemo: key === "demo",
    key,
    registry: p,
    label: p.label,
    vault: p.vault as Address,
    watcher: p.watcher as Address,
    leader: p.leader as Address,
    owner: p.owner as Address,
    bases: [{ remote: p.base.remote.address as Address }],
  };
}
export const DEMO: ResolvedPair = fromRegistry(DEMO_PAIR, "demo");
export const TEST: ResolvedPair = fromRegistry(TEST_PAIR, "test");

export type Resolution =
  | { state: "ok"; pair: ResolvedPair }
  /** the text is not an address */
  | { state: "invalid"; input: string }
  /** the address answered neither _CALLBACK_SENDER() nor LEADER(): no vault there, or not on Base Sepolia */
  | { state: "not-vault"; vault: Address }
  /** the vault names a watcher that has no vault() */
  | { state: "no-watcher"; vault: Address; watcher: Address }
  /** the watcher answers, but with a different vault, or the zero address */
  | { state: "not-bound"; vault: Address; watcher: Address; boundTo: Address };

const sameAddr = (a?: string, b?: string) => !!a && !!b && a.toLowerCase() === b.toLowerCase();

/** `param` is the raw ?vault= value. Throws only when a source could not answer (the query then shows its error state). */
export async function resolvePair(param: string | null): Promise<Resolution> {
  if (!param) return { state: "ok", pair: DEMO };
  if (!isAddress(param, { strict: false })) return { state: "invalid", input: param.slice(0, 80) };
  const vault = getAddress(param.toLowerCase());
  if (sameAddr(vault, DEMO.vault)) return { state: "ok", pair: DEMO };
  if (sameAddr(vault, TEST.vault)) return { state: "ok", pair: TEST };

  const v = { address: vault, abi: vaultAbi } as const;
  const [sender, leader, owner] = await withRpc("base", (c) =>
    multicallSettled(c, [
      { ...v, functionName: "_CALLBACK_SENDER" },
      { ...v, functionName: "LEADER" },
      { ...v, functionName: "owner" },
    ]),
  );
  if (sender.status !== "success" || leader.status !== "success") return { state: "not-vault", vault };
  const watcher = sender.result as Address;

  const bound = await withRpc("lasna", async (c) => {
    try {
      return { ok: true as const, value: (await c.readContract({ address: watcher, abi: watcherAbi, functionName: "vault" })) as Address };
    } catch (e) {
      // A contract that reverts or returns nothing was reached and has no vault(). viem wraps every failure, including a dead
      // endpoint, in ContractFunctionExecutionError, so look at the cause: only these two mean "answered, and it is not a watcher".
      const answered = e instanceof Error && "walk" in e && (e as unknown as { walk: (f: (x: Error) => boolean) => unknown }).walk((x) => x.name === "ContractFunctionZeroDataError" || x.name === "ContractFunctionRevertedError");
      if (answered) return { ok: false as const };
      throw e;
    }
  });
  if (!bound.ok) return { state: "no-watcher", vault, watcher };
  if (!sameAddr(bound.value, vault)) return { state: "not-bound", vault, watcher, boundTo: bound.value };
  return {
    state: "ok",
    pair: {
      isDemo: false,
      key: "other",
      label: `Vault ${vault.slice(0, 6)}...${vault.slice(-4)}`,
      vault,
      watcher,
      leader: leader.result as Address,
      owner: owner.status === "success" ? (owner.result as Address) : undefined,
      bases: null,
    },
  };
}

// ---- remembered pairs (addresses only) -------------------------------------------------------------------------------------

export const PAIRS_KEY = "mooch.pairs.v1";
export interface Remembered {
  vault: string;
  label: string;
  addedAt: number;
}

export function readRemembered(): Remembered[] {
  try {
    const raw = JSON.parse(localStorage.getItem(PAIRS_KEY) || "null");
    const list = Array.isArray(raw?.pairs) ? raw.pairs : [];
    return list.filter((p: Remembered) => typeof p?.vault === "string" && isAddress(p.vault, { strict: false }));
  } catch {
    return [];
  }
}
function write(list: Remembered[]) {
  try {
    localStorage.setItem(PAIRS_KEY, JSON.stringify({ pairs: list }));
    window.dispatchEvent(new Event("mooch:pairs"));
  } catch {
    /* storage can be blocked: the app works without remembering */
  }
}
export function remember(vault: string, label: string) {
  const list = readRemembered();
  if (list.some((p) => sameAddr(p.vault, vault))) return;
  write([...list, { vault, label, addedAt: Date.now() }].slice(-8));
}
export function forget(vault: string) {
  write(readRemembered().filter((p) => !sameAddr(p.vault, vault)));
}
