// The Deployments page's two proofs (APP-plan 3.8): the code proof, and a read-only port of the parts of the deploy script's check().
// Every line is a state with the value read and the rule it checks. A green list must not read as "all safe": the page says what
// check() does not look at, as the README does.
import { keccak256, type Address, type Hex } from "viem";
import { ABI_HEADER } from "../abi/header.ts";
import { vaultAbi } from "../abi/vault.ts";
import { watcherAbi } from "../abi/watcher.ts";
import { CONTRACT_CONSTANTS, DEPLOY_DEFAULTS } from "../appfacts.ts";
import { CHAINS } from "../deployments.ts";
import { multicallSettled, withRpc } from "./clients.ts";
import { amount } from "./format.ts";
import { poolPrice } from "./positions.ts";
import { isZero } from "./reads.ts";
import type { ResolvedPair } from "./pairs.ts";
import type { Kind } from "../../components/ui/StatePill.tsx";

export interface CodeProof {
  contract: "vault" | "watcher";
  chain: "base" | "lasna";
  address: string;
  status: "match" | "differs" | "no-code";
  /** keccak256 of the deployed code with every immutable's bytes zeroed */
  masked?: string;
  expected: string;
  bytes?: number;
}

/**
 * The runtime code of a deployed contract, with its immutables zeroed, hashed and compared with the same hash of this repository's
 * build (lib/abi/header.ts, from a clean scratch build). A match means the code on chain is the code of this source, whatever the
 * constructor arguments were. It does not say the source is free of faults.
 */
export async function codeProof(contract: "vault" | "watcher", address: Address): Promise<CodeProof> {
  const chain = contract === "vault" ? "base" : "lasna";
  const h = ABI_HEADER[contract];
  const code = await withRpc(chain, (c) => c.getCode({ address }));
  const base = { contract, chain, address, expected: h.maskedRuntimeKeccak256 } as const;
  if (!code || code === "0x") return { ...base, status: "no-code" };
  const bytes = Uint8Array.from(code.slice(2).match(/../g)!.map((x) => parseInt(x, 16)));
  for (const [start, length] of h.immutableRanges as readonly (readonly [number, number])[]) bytes.fill(0, start, start + length);
  const masked = keccak256(`0x${Array.from(bytes, (b) => b.toString(16).padStart(2, "0")).join("")}` as Hex);
  return { ...base, status: masked === h.maskedRuntimeKeccak256 ? "match" : "differs", masked, bytes: bytes.length };
}

export interface CheckLine {
  id: string;
  kind: Kind;
  title: string;
  /** the value read */
  value: string;
  /** the rule */
  rule: string;
}

const same = (a?: string, b?: string) => !!a && !!b && a.toLowerCase() === b.toLowerCase();
const short = (a?: string) => (a ? `${a.slice(0, 6)}...${a.slice(-4)}` : "unknown");
const E18 = 10n ** 18n;
const parse = (s: string) => BigInt(Math.round(Number(s) * 1e9)) * (E18 / 10n ** 9n);

export interface CheckResult {
  at: number;
  lines: CheckLine[];
}

export async function runChecks(pair: ResolvedPair, remoteBases: Address[], remoteTokens: Address[]): Promise<CheckResult> {
  const lines: CheckLine[] = [];
  const line = (id: string, kind: Kind, title: string, value: string, rule: string) => lines.push({ id, kind, title, value, rule });
  const v = { address: pair.vault, abi: vaultAbi } as const;
  const w = { address: pair.watcher, abi: watcherAbi } as const;

  const vs = (await withRpc("base", (c) =>
    multicallSettled(c, [
        { ...v, functionName: "_CALLBACK_SENDER" },
        { ...v, functionName: "LEADER" },
        { ...v, functionName: "owner" },
        { ...v, functionName: "pendingOwner" },
        { ...v, functionName: "VERSION" },
        ...remoteBases.flatMap((b) => [{ ...v, functionName: "limits", args: [b] }, { ...v, functionName: "bases", args: [b] }]),
        ...remoteBases.flatMap((b) => remoteTokens.map((t) => ({ ...v, functionName: "pools", args: [t, b] }))),
    ]),
  )) as { status: string; result?: unknown }[];
  const ok = <T,>(i: number) => (vs[i]?.status === "success" ? (vs[i].result as T) : undefined);

  const ws = await withRpc("lasna", async (c) => {
    const names = ["vault", "LEADER", "OWNER", "pendingOwner", "watchedTokens", "CALLBACK_GAS_LIMIT", "ORIGIN_CHAIN_ID", "DEST_CHAIN_ID", "VERSION"] as const;
    const [bal, ...r] = await Promise.allSettled([c.getBalance({ address: pair.watcher }), ...names.map((n) => c.readContract({ ...w, functionName: n } as never))]);
    if (r.every((x) => x.status === "rejected")) throw (r[0] as PromiseRejectedResult).reason;
    const g = <T,>(i: number) => (r[i].status === "fulfilled" ? ((r[i] as PromiseFulfilledResult<unknown>).value as T) : undefined);
    return {
      balance: bal.status === "fulfilled" ? bal.value : undefined,
      vault: g<Address>(0),
      leader: g<Address>(1),
      owner: g<Address>(2),
      pending: g<Address>(3),
      tokens: g<readonly Address[]>(4),
      gas: g<bigint>(5),
      origin: g<bigint>(6),
      dest: g<bigint>(7),
      version: g<number>(8),
    };
  });

  const sender = ok<Address>(0);
  const vleader = ok<Address>(1);
  const vowner = ok<Address>(2);
  const vpending = ok<Address>(3);
  const vversion = ok<number>(4);

  // binding, both ways
  line("bind-vault", sender === undefined ? "warn" : same(sender, pair.watcher) ? "ok" : "bad", "The vault accepts only this watcher", sender ? short(sender) : "unreadable", "vault._CALLBACK_SENDER() equals the watcher's address");
  line("bind-watcher", ws.vault === undefined ? "warn" : same(ws.vault, pair.vault) ? "ok" : "bad", "The watcher is bound to this vault", ws.vault ? (isZero(ws.vault) ? "not bound yet" : short(ws.vault)) : "unreadable", "watcher.vault() equals the vault's address");

  // the leader, on both sides, and the chains
  const lk: Kind = vleader === undefined || ws.leader === undefined ? "warn" : same(vleader, pair.leader) && same(ws.leader, pair.leader) ? "ok" : "bad";
  line("leader", lk, "Both follow the same leader", `${short(vleader)} and ${short(ws.leader)}`, "vault.LEADER() and watcher.LEADER() both equal the leader on this page");
  line("chains", ws.origin === undefined || ws.dest === undefined ? "warn" : ws.origin === BigInt(CHAINS.unichain.id) && ws.dest === BigInt(CHAINS.base.id) ? "ok" : "bad", "The watcher watches Unichain Sepolia and answers on Base Sepolia", ws.origin !== undefined && ws.dest !== undefined ? `${ws.origin} and ${ws.dest}` : "unreadable", `ORIGIN_CHAIN_ID is ${CHAINS.unichain.id} and DEST_CHAIN_ID is ${CHAINS.base.id}`);

  // callback gas
  const min = BigInt(CONTRACT_CONSTANTS.minCallbackGas.value);
  const max = BigInt(CONTRACT_CONSTANTS.maxCallbackGas.value);
  const floor = BigInt(DEPLOY_DEFAULTS.watcherCallbackGas);
  line("gas", ws.gas === undefined ? "warn" : ws.gas >= floor && ws.gas <= max ? "ok" : ws.gas >= min && ws.gas <= max ? "warn" : "bad", "The callback gas request", ws.gas === undefined ? "unreadable" : ws.gas.toLocaleString("en-US"), `at least ${floor.toLocaleString("en-US")} (the deploy script's floor) and at most ${max.toLocaleString("en-US")} (the contract's limit)`);

  // owners
  line("owners", vowner === undefined || ws.owner === undefined ? "warn" : same(vowner, ws.owner) ? "ok" : "warn", "The vault and the watcher have the same owner", `${short(vowner)} and ${short(ws.owner)}`, "vault.owner() equals watcher.OWNER(). Different owners are allowed, but one owner cannot change the other's contract");
  line("pending", (vpending && !isZero(vpending)) || (ws.pending && !isZero(ws.pending)) ? "info" : "ok", "No ownership transfer is pending", vpending && !isZero(vpending) ? `vault: ${short(vpending)}` : ws.pending && !isZero(ws.pending) ? `watcher: ${short(ws.pending)}` : "none", "pendingOwner() is the zero address on both. A pending transfer is not a fault; check() does not look at it");

  // the watched tokens
  const want = [...remoteBases, ...remoteTokens].map((a) => a.toLowerCase()).sort();
  const got = (ws.tokens ?? []).map((a) => a.toLowerCase()).sort();
  line("watched", ws.tokens === undefined ? "warn" : want.length === got.length && want.every((a, i) => a === got[i]) ? "ok" : "bad", "The watcher follows exactly the declared base and token", ws.tokens ? `${got.length} watched, ${want.length} declared` : "unreadable", "watchedTokens() equals the vault's bases and tokens, no more and no fewer");

  // limits, against the deploy defaults
  remoteBases.forEach((b, i) => {
    const l = ok<readonly unknown[]>(5 + i * 2);
    const cfg = ok<readonly [Address, number, boolean]>(6 + i * 2);
    if (!l) return line(`limits-${b}`, "warn", "The base's limits", "unreadable", "limits() answered");
    const [maxSlip, , window, streak, exitSlip, , perTrade, , maxOpen, windowCap, minBuy, maxDraw] = l as [number, number, number, number, number, number, bigint, bigint, bigint, bigint, bigint, bigint];
    const dec = cfg?.[1] ?? 18;
    const scale = 10n ** BigInt(Math.max(0, dec - 18));
    const d = DEPLOY_DEFAULTS;
    const equal =
      perTrade === parse(d.perTrade) * scale && maxOpen === parse(d.openExposure) * scale && windowCap === parse(d.boughtPerRollingHour) * scale && minBuy === parse(d.minBuy) * scale && maxDraw === parse(d.haltAfterLoss) * scale &&
      Number(streak) === d.haltAfterFailures && maxSlip === d.buyTolerancePercent * 100 && exitSlip === d.exitTolerancePercent * 100 && Number(window) === 3600;
    line(`limits-${b}`, equal ? "ok" : "info", `The limits equal the deploy defaults (${short(b)})`, equal ? "equal" : `per trade ${amount(perTrade, dec, 6).short}, exposure ${amount(maxOpen, dec, 6).short}`, equal ? "every limit equals what the deploy script sets" : "the owner changed at least one limit: a choice, not a fault");
  });

  // the pools and their price gap
  const reg = pair.registry;
  if (reg) {
    const poolIdx = 5 + remoteBases.length * 2;
    const pc = ok<readonly [number, number, boolean]>(poolIdx);
    try {
      if (!pc || !pc[2]) line("pools", "bad", "The vault's pool is configured", "no pool", "vault.pools(token, base) is active");
      else {
        const [a, b] = await Promise.all([
          poolPrice("base", reg.base.local.address as Address, reg.tokens[0].local.address as Address, Number(pc[0]), Number(pc[1])),
          poolPrice("unichain", reg.base.remote.address as Address, reg.tokens[0].remote.address as Address, 3000, 60),
        ]);
        if (a.wad === null || b.wad === null) line("gap", "bad", "Both pools exist", a.wad === null ? "the vault's pool is not initialized" : "the leader's pool is not initialized", "each pool has a price");
        else {
          const diff = a.wad > b.wad ? a.wad - b.wad : b.wad - a.wad;
          const bps = Number((diff * 10_000n) / b.wad);
          line("gap", bps <= 150 ? "ok" : "warn", "The two pools' prices are close", `${bps} bps apart (${a.tokenPerBase} and ${b.tokenPerBase} tokens per base)`, "at most 150 bps (1.5 percent) apart, as the deploy script requires");
        }
      }
    } catch {
      line("gap", "warn", "The two pools' prices", "unreadable", "both PoolManagers answered");
    }
  } else {
    line("gap", "info", "The two pools' prices", "not compared", "this vault is not in the app's registry, so the leader's pool is not known");
  }

  line("version", vversion === undefined || ws.version === undefined ? "warn" : vversion === ws.version ? "ok" : "warn", "Both contracts are the same version", `${vversion ?? "?"} and ${ws.version ?? "?"}`, "VERSION() is equal. check() does not look at this one");
  const min05 = E18 / 2n;
  line("reserve", ws.balance === undefined ? "warn" : ws.balance >= min05 ? "ok" : "warn", "The watcher holds at least 0.5 lREACT", ws.balance === undefined ? "unreadable" : `${amount(ws.balance, 18, 4).short} lREACT`, "the deploy script's check() answers NO-GO below that");
  return { at: Date.now(), lines };
}
