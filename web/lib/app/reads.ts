// The Overview's reads: one function per chain, each returning a plain snapshot. A snapshot says what it read and what it could
// not: a field that failed on its own is `undefined` and named in `missing`, so one failing call never blanks a whole tile.
// Only when the whole source fails does a function throw (and the query keeps its last good data, marked stale).
import { getAddress, type Address } from "viem";
import { vaultAbi } from "../abi/vault.ts";
import { watcherAbi } from "../abi/watcher.ts";
import { erc20Abi, payableAbi } from "../abi/small.ts";
import { INFRA } from "../registry.ts";
import { withRpc } from "./clients.ts";

type Settled<T> = { status: "success"; result: T } | { status: "failure"; error: unknown };
const ok = <T>(r: Settled<T>): T | undefined => (r.status === "success" ? r.result : undefined);

export interface BaseKey {
  /** the base asset on the leader's chain: the key the vault uses */
  remote: Address;
}

export interface HealthControls {
  currentExposure: bigint;
  exposureRoom: bigint;
  realizedPnl: bigint;
  realizedSinceResume: bigint;
  failureStreak: number;
  breakerTripped: boolean;
  drawdownTripped: boolean;
  windowStart: bigint;
  windowSpent: bigint;
  windowRemaining: bigint;
}
export interface BaseHealth {
  ethBalance: bigint;
  proxyDebt: bigint;
  proxyDebtKnown: boolean;
  ethLowThreshold: bigint;
  ethLow: boolean;
  enabled: boolean;
  exitOnly: boolean;
  controls: HealthControls;
}
export interface Limits {
  maxSlippageBps: number;
  perTokenMaxSlippageBps: number;
  rollingWindow: number;
  failureStreakThreshold: number;
  exitSlippageBps: number;
  exitLeaderFloorBps: number;
  perTradeCap: bigint;
  perTokenCap: bigint;
  maxOpenExposure: bigint;
  rollingWindowBuyCap: bigint;
  minBuySize: bigint;
  maxDrawdown: bigint;
}
export interface BaseState {
  remote: Address;
  local?: Address;
  decimals?: number;
  active?: boolean;
  symbol?: string;
  health?: BaseHealth;
  limits?: Limits;
  refBandBps?: number;
  exitBandBps?: number;
}

export interface VaultSnapshot {
  chain: "base";
  host: string;
  readAt: number;
  block: bigint;
  address: Address;
  enabled?: boolean;
  exitOnly?: boolean;
  owner?: Address;
  pendingOwner?: Address;
  leader?: Address;
  callbackSender?: Address;
  version?: number;
  ethLowThreshold?: bigint;
  ethLowSignalled?: boolean;
  ethBalance?: bigint;
  /** the callback proxy's debt for the vault */
  proxyDebt?: bigint;
  bases: BaseState[];
  /** names of the reads that failed on their own */
  missing: string[];
}

const ZERO = "0x0000000000000000000000000000000000000000";
export const isZero = (a?: string) => !a || a.toLowerCase() === ZERO;

export async function readVault(vault: Address, bases: BaseKey[]): Promise<VaultSnapshot> {
  return withRpc("base", async (c, host) => {
    const v = { address: vault, abi: vaultAbi } as const;
    const calls = [
      { ...v, functionName: "enabled" },
      { ...v, functionName: "exitOnly" },
      { ...v, functionName: "owner" },
      { ...v, functionName: "pendingOwner" },
      { ...v, functionName: "LEADER" },
      { ...v, functionName: "_CALLBACK_SENDER" },
      { ...v, functionName: "VERSION" },
      { ...v, functionName: "ethLowThreshold" },
      { ...v, functionName: "ethLowSignalled" },
      { address: INFRA.callbackProxyBase.address as Address, abi: payableAbi, functionName: "debt", args: [vault] },
      ...bases.flatMap((b) => [
        { ...v, functionName: "bases", args: [b.remote] },
        { ...v, functionName: "health", args: [b.remote] },
        { ...v, functionName: "limits", args: [b.remote] },
        { ...v, functionName: "refBandBps", args: [b.remote] },
        { ...v, functionName: "exitBandBps", args: [b.remote] },
      ]),
    ] as const;
    const [block, balance, res] = await Promise.all([
      c.getBlockNumber(),
      c.getBalance({ address: vault }),
      c.multicall({ contracts: calls as never, allowFailure: true }) as Promise<Settled<unknown>[]>,
    ]);
    // a read that failed as a whole (every call) is a source failure, not a partial one
    if (res.length && res.every((r) => r.status === "failure")) throw new Error("every vault read failed");
    const missing: string[] = [];
    const take = <T>(i: number, name: string): T | undefined => {
      const v0 = ok(res[i]) as T | undefined;
      if (v0 === undefined) missing.push(name);
      return v0;
    };
    const snap: VaultSnapshot = {
      chain: "base",
      host,
      readAt: Date.now(),
      block,
      address: vault,
      enabled: take<boolean>(0, "enabled"),
      exitOnly: take<boolean>(1, "exitOnly"),
      owner: take<Address>(2, "owner"),
      pendingOwner: take<Address>(3, "pendingOwner"),
      leader: take<Address>(4, "LEADER"),
      callbackSender: take<Address>(5, "_CALLBACK_SENDER"),
      version: take<number>(6, "VERSION"),
      ethLowThreshold: take<bigint>(7, "ethLowThreshold"),
      ethLowSignalled: take<boolean>(8, "ethLowSignalled"),
      proxyDebt: take<bigint>(9, "callback proxy debt"),
      ethBalance: balance,
      bases: [],
      missing,
    };
    bases.forEach((b, k) => {
      const at = 10 + k * 5;
      const cfg = ok(res[at]) as readonly [Address, number, boolean] | undefined;
      const state: BaseState = { remote: b.remote };
      if (cfg) {
        state.local = cfg[0];
        state.decimals = cfg[1];
        state.active = cfg[2];
      } else missing.push("bases");
      state.health = ok(res[at + 1]) as BaseHealth | undefined;
      state.limits = limitsOf(ok(res[at + 2]) as readonly unknown[] | undefined);
      state.refBandBps = ok(res[at + 3]) as number | undefined;
      state.exitBandBps = ok(res[at + 4]) as number | undefined;
      if (!state.health) missing.push("health");
      if (!state.limits) missing.push("limits");
      snap.bases.push(state);
    });
    return snap;
  });
}

const LIMIT_KEYS: (keyof Limits)[] = [
  "maxSlippageBps",
  "perTokenMaxSlippageBps",
  "rollingWindow",
  "failureStreakThreshold",
  "exitSlippageBps",
  "exitLeaderFloorBps",
  "perTradeCap",
  "perTokenCap",
  "maxOpenExposure",
  "rollingWindowBuyCap",
  "minBuySize",
  "maxDrawdown",
];
function limitsOf(r?: readonly unknown[]): Limits | undefined {
  if (!r || r.length < LIMIT_KEYS.length) return undefined;
  return Object.fromEntries(LIMIT_KEYS.map((k, i) => [k, r[i]])) as unknown as Limits;
}

export interface TokenInfo {
  symbol: string;
  decimals: number;
}
/** Symbol and decimals of ERC-20s on Base, read once and cached (neither changes). A token that does not answer is left out. */
const tokenCache = new Map<string, TokenInfo>();
export async function readTokens(tokens: Address[]): Promise<Record<string, TokenInfo>> {
  const need = [...new Set(tokens.map((t) => t.toLowerCase()))].filter((t) => !tokenCache.has(t));
  if (need.length) {
    const res = (await withRpc("base", (c) =>
      c.multicall({
        contracts: need.flatMap((t) => [
          { address: t as Address, abi: erc20Abi, functionName: "symbol" },
          { address: t as Address, abi: erc20Abi, functionName: "decimals" },
        ]) as never,
        allowFailure: true,
      }),
    )) as Settled<unknown>[];
    need.forEach((t, i) => {
      const s = res[i * 2];
      const d = res[i * 2 + 1];
      if (s.status === "success" && d.status === "success") tokenCache.set(t, { symbol: s.result as string, decimals: Number(d.result) });
    });
  }
  const out: Record<string, TokenInfo> = {};
  for (const t of tokens) {
    const info = tokenCache.get(t.toLowerCase());
    if (info) out[t.toLowerCase()] = info;
  }
  return out;
}

export interface WatcherSnapshot {
  chain: "lasna";
  host: string;
  readAt: number;
  block: bigint;
  address: Address;
  balance?: bigint;
  paused?: boolean;
  retired?: boolean;
  reserveLow?: bigint;
  reserveCritical?: bigint;
  /** 0 none, 1 low, 2 critical: the level the watcher last signalled */
  reserveSignalled?: number;
  vault?: Address;
  owner?: Address;
  pendingOwner?: Address;
  tokens?: readonly Address[];
  callbackGas?: bigint;
  version?: number;
  /** the leader the watcher subscribes to */
  leader?: Address;
  /** the system contract's debt for the watcher (not the balance: payment is all or nothing) */
  systemDebt?: bigint;
  missing: string[];
}

export async function readWatcher(watcher: Address): Promise<WatcherSnapshot> {
  return withRpc("lasna", async (c, host) => {
    const w = { address: watcher, abi: watcherAbi } as const;
    const names = ["paused", "retired", "reserveLowThreshold", "reserveCriticalThreshold", "reserveSignalled", "vault", "OWNER", "pendingOwner", "watchedTokens", "CALLBACK_GAS_LIMIT", "VERSION", "LEADER"] as const;
    // Lasna has no Multicall3: these go out as one batched JSON-RPC request (the transport batches calls made in the same tick).
    const [block, balance, debt, ...rest] = await Promise.allSettled([
      c.getBlockNumber(),
      c.getBalance({ address: watcher }),
      c.readContract({ address: INFRA.systemContractLasna.address as Address, abi: payableAbi, functionName: "debt", args: [watcher] }),
      ...names.map((n) => c.readContract({ ...w, functionName: n } as never)),
    ]);
    if (block.status === "rejected") throw block.reason;
    const missing: string[] = [];
    const get = <T>(r: PromiseSettledResult<unknown>, name: string): T | undefined => {
      if (r.status === "fulfilled") return r.value as T;
      missing.push(name);
      return undefined;
    };
    if (rest.every((r) => r.status === "rejected") && balance.status === "rejected") throw (rest[0] as PromiseRejectedResult).reason;
    return {
      chain: "lasna",
      host,
      readAt: Date.now(),
      block: block.value,
      address: watcher,
      balance: get<bigint>(balance, "balance"),
      systemDebt: get<bigint>(debt, "system contract debt"),
      paused: get<boolean>(rest[0], "paused"),
      retired: get<boolean>(rest[1], "retired"),
      reserveLow: get<bigint>(rest[2], "reserveLowThreshold"),
      reserveCritical: get<bigint>(rest[3], "reserveCriticalThreshold"),
      reserveSignalled: get<number>(rest[4], "reserveSignalled"),
      vault: get<Address>(rest[5], "vault"),
      owner: get<Address>(rest[6], "OWNER"),
      pendingOwner: get<Address>(rest[7], "pendingOwner"),
      tokens: get<readonly Address[]>(rest[8], "watchedTokens"),
      callbackGas: get<bigint>(rest[9], "CALLBACK_GAS_LIMIT"),
      version: get<number>(rest[10], "VERSION"),
      leader: get<Address>(rest[11], "LEADER"),
      missing,
    } satisfies WatcherSnapshot;
  });
}

export interface LeaderChainSnapshot {
  chain: "unichain";
  host: string;
  readAt: number;
  block: bigint;
  /** the leader's native balance (gas for its swaps) */
  leaderEth?: bigint;
}

export async function readLeaderChain(leader: Address): Promise<LeaderChainSnapshot> {
  return withRpc("unichain", async (c, host) => {
    const [block, bal] = await Promise.allSettled([c.getBlockNumber(), c.getBalance({ address: leader })]);
    if (block.status === "rejected") throw block.reason;
    return { chain: "unichain" as const, host, readAt: Date.now(), block: block.value, leaderEth: bal.status === "fulfilled" ? bal.value : undefined };
  });
}

export const checksum = (a: string): Address => getAddress(a);
