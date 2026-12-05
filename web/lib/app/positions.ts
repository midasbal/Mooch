// What the vault holds against what the leader is recorded as holding, and the price of each pool (APP-plan 3.4). Reads only.
//   Base:     per base and token the vault's own accounting (inventory, cost basis, backlog, tracked leader position, realized result),
//             the vault's real ERC-20 balances (a mismatch with the accounting is flagged, since fee-on-transfer and rebasing tokens are not
//             detected), the pool the vault trades in, and that pool's price from the PoolManager's storage
//   Unichain: the leader's real balance of each followed token and the price of the leader's pool (when the pool is known)
import { encodeAbiParameters, getAddress, keccak256, type Address, type Hex } from "viem";
import { vaultAbi } from "../abi/vault.ts";
import { erc20Abi, extsloadAbi } from "../abi/small.ts";
import { INFRA, POOLS } from "../registry.ts";
import { multicallSettled, withRpc } from "./clients.ts";
import { isZero } from "./reads.ts";
import type { ResolvedPair } from "./pairs.ts";

type Settled<T> = { status: "success"; result: T } | { status: "failure"; error: unknown };
const ok = <T>(r: Settled<T> | undefined): T | undefined => (r && r.status === "success" ? r.result : undefined);

export interface PoolPrice {
  sqrtPriceX96: bigint;
  tick: number;
  /** tokens per one base asset, as a decimal string with 6 significant digits; null if the pool does not exist yet */
  tokenPerBase: string | null;
  /** the same as a bigint scaled by 1e18, for comparing two pools */
  wad: bigint | null;
}

const Q192 = 1n << 192n;
const MASK160 = (1n << 160n) - 1n;

/** The v4 pool id: keccak256(abi.encode(currency0, currency1, fee, tickSpacing, hooks)) with the currencies sorted. */
export function poolId(a: Address, b: Address, fee: number, tickSpacing: number): Hex {
  const [c0, c1] = BigInt(a) < BigInt(b) ? [a, b] : [b, a];
  return keccak256(encodeAbiParameters([{ type: "address" }, { type: "address" }, { type: "uint24" }, { type: "int24" }, { type: "address" }], [c0, c1, fee, tickSpacing, "0x0000000000000000000000000000000000000000"]));
}

/** slot0 of a pool, from the PoolManager's storage (`pools` is the mapping at slot 6 of the PoolManager). */
export async function poolPrice(chain: "base" | "unichain", base: Address, token: Address, fee: number, tickSpacing: number): Promise<PoolPrice> {
  const pm = (chain === "base" ? INFRA.poolManagerBase : INFRA.poolManagerUnichain).address as Address;
  const id = poolId(base, token, fee, tickSpacing);
  const slot = keccak256(encodeAbiParameters([{ type: "bytes32" }, { type: "uint256" }], [id, 6n]));
  const word = await withRpc(chain, (c) => c.readContract({ address: pm, abi: extsloadAbi, functionName: "extsload", args: [slot] }));
  const w = BigInt(word);
  const sqrt = w & MASK160;
  let tick = Number((w >> 160n) & 0xffffffn);
  if (tick >= 1 << 23) tick -= 1 << 24;
  if (sqrt === 0n) return { sqrtPriceX96: 0n, tick: 0, tokenPerBase: null, wad: null };
  // price of currency1 in currency0 = (sqrt / 2^96)^2. Tokens per base: that, or its inverse when the base is currency1.
  const p1in0 = (sqrt * sqrt * 10n ** 18n) / Q192;
  const baseIs0 = BigInt(base) < BigInt(token);
  const wad = baseIs0 ? p1in0 : p1in0 === 0n ? 0n : (10n ** 36n) / p1in0;
  return { sqrtPriceX96: sqrt, tick, tokenPerBase: sig6(wad), wad };
}

/** 6 significant digits of a wad (1e18-scaled) number. */
export function sig6(wad: bigint): string {
  if (wad === 0n) return "0";
  const s = wad.toString().padStart(19, "0");
  const int = s.slice(0, -18).replace(/^0+(?=\d)/, "");
  const frac = s.slice(-18);
  const digits = (int === "0" ? frac.replace(/^0+/, "") : int + frac).slice(0, 6);
  const lead = int === "0" ? frac.length - frac.replace(/^0+/, "").length : 0;
  if (int !== "0") {
    const shown = Math.max(0, 6 - int.length);
    return `${int}${shown ? `.${frac.slice(0, shown)}` : ""}`.replace(/\.?0+$/, (m) => (m.startsWith(".") ? "" : m));
  }
  return `0.${"0".repeat(lead)}${digits}`.replace(/0+$/, "");
}

export interface TokenPosition {
  remote: Address;
  local?: Address;
  active?: boolean;
  symbol?: string;
  decimals?: number;
  inventory?: bigint;
  costBasis?: bigint;
  backlog?: bigint;
  leaderPosition?: bigint;
  /** the vault's real balance of the token */
  held?: bigint;
  pool?: { fee: number; tickSpacing: number; active: boolean };
  price?: PoolPrice;
}
export interface BasePosition {
  remote: Address;
  local?: Address;
  active?: boolean;
  symbol?: string;
  decimals?: number;
  totalCostBasis?: bigint;
  realizedPnl?: bigint;
  held?: bigint;
  tokens: TokenPosition[];
}
export interface PositionsSnapshot {
  readAt: number;
  block: bigint;
  host: string;
  bases: BasePosition[];
}

export async function readPositions(pair: ResolvedPair, remotesBases: Address[], remoteTokens: Address[]): Promise<PositionsSnapshot> {
  const vault = pair.vault;
  const v = { address: vault, abi: vaultAbi } as const;
  return withRpc("base", async (c, host) => {
    // phase 1: what the vault says each address is (local address, decimals, pools)
    const first: unknown[] = [];
    for (const b of remotesBases) first.push({ ...v, functionName: "bases", args: [b] });
    for (const t of remoteTokens) first.push({ ...v, functionName: "tokens", args: [t] });
    for (const b of remotesBases) for (const t of remoteTokens) first.push({ ...v, functionName: "pools", args: [t, b] });
    const r1 = (await multicallSettled(c, first)) as Settled<readonly unknown[]>[];
    const nb = remotesBases.length;
    const nt = remoteTokens.length;
    const baseCfg = remotesBases.map((_, i) => ok(r1[i]) as readonly [Address, number, boolean] | undefined);
    const tokCfg = remoteTokens.map((_, i) => ok(r1[nb + i]) as readonly [Address, boolean] | undefined);
    const poolCfg = (bi: number, ti: number) => ok(r1[nb + nt + bi * nt + ti]) as readonly [number, number, boolean] | undefined;

    // phase 2: accounting and balances
    const second: { key: string; call: unknown }[] = [];
    const add = (key: string, call: unknown) => second.push({ key, call });
    remotesBases.forEach((b, bi) => {
      const lb = baseCfg[bi]?.[0];
      if (!lb || isZero(lb)) return;
      add(`b${bi}:cost`, { ...v, functionName: "totalCostBasis", args: [lb] });
      add(`b${bi}:pnl`, { ...v, functionName: "realizedPnl", args: [lb] });
      add(`b${bi}:held`, { address: lb, abi: erc20Abi, functionName: "balanceOf", args: [vault] });
      add(`b${bi}:sym`, { address: lb, abi: erc20Abi, functionName: "symbol" });
      add(`b${bi}:dec`, { address: lb, abi: erc20Abi, functionName: "decimals" });
      remoteTokens.forEach((t, ti) => {
        const lt = tokCfg[ti]?.[0];
        if (!lt || isZero(lt)) return;
        add(`b${bi}t${ti}:inv`, { ...v, functionName: "inventory", args: [lb, lt] });
        add(`b${bi}t${ti}:cost`, { ...v, functionName: "costBasis", args: [lb, lt] });
        add(`b${bi}t${ti}:backlog`, { ...v, functionName: "exitBacklog", args: [lb, lt] });
      });
    });
    remoteTokens.forEach((t, ti) => {
      const lt = tokCfg[ti]?.[0];
      if (!lt || isZero(lt)) return;
      add(`t${ti}:leader`, { ...v, functionName: "leaderPosition", args: [t] });
      add(`t${ti}:held`, { address: lt, abi: erc20Abi, functionName: "balanceOf", args: [vault] });
      add(`t${ti}:sym`, { address: lt, abi: erc20Abi, functionName: "symbol" });
      add(`t${ti}:dec`, { address: lt, abi: erc20Abi, functionName: "decimals" });
    });
    const [block, r2] = await Promise.all([c.getBlockNumber(), multicallSettled(c, second.map((s) => s.call)) as Promise<Settled<unknown>[]>]);
    const got = new Map<string, unknown>();
    second.forEach((s, i) => got.set(s.key, ok(r2[i])));
    const g = <T,>(k: string) => got.get(k) as T | undefined;

    // phase 3: the price of each pool the vault is configured with
    const bases: BasePosition[] = [];
    for (let bi = 0; bi < nb; bi++) {
      const cfg = baseCfg[bi];
      const lb = cfg && !isZero(cfg[0]) ? cfg[0] : undefined;
      const base: BasePosition = {
        remote: remotesBases[bi],
        local: lb,
        active: cfg?.[2],
        symbol: g<string>(`b${bi}:sym`),
        decimals: g<number>(`b${bi}:dec`) !== undefined ? Number(g<number>(`b${bi}:dec`)) : cfg?.[1],
        totalCostBasis: g<bigint>(`b${bi}:cost`),
        realizedPnl: g<bigint>(`b${bi}:pnl`),
        held: g<bigint>(`b${bi}:held`),
        tokens: [],
      };
      for (let ti = 0; ti < nt; ti++) {
        const tc = tokCfg[ti];
        const lt = tc && !isZero(tc[0]) ? tc[0] : undefined;
        const pc = poolCfg(bi, ti);
        const tp: TokenPosition = {
          remote: remoteTokens[ti],
          local: lt,
          active: tc?.[1],
          symbol: g<string>(`t${ti}:sym`),
          decimals: g<number>(`t${ti}:dec`) !== undefined ? Number(g<number>(`t${ti}:dec`)) : undefined,
          inventory: g<bigint>(`b${bi}t${ti}:inv`),
          costBasis: g<bigint>(`b${bi}t${ti}:cost`),
          backlog: g<bigint>(`b${bi}t${ti}:backlog`),
          leaderPosition: g<bigint>(`t${ti}:leader`),
          held: g<bigint>(`t${ti}:held`),
          pool: pc ? { fee: Number(pc[0]), tickSpacing: Number(pc[1]), active: pc[2] } : undefined,
        };
        if (lb && lt && tp.pool?.active) {
          try {
            tp.price = await poolPrice("base", getAddress(lb), getAddress(lt), tp.pool.fee, tp.pool.tickSpacing);
          } catch {
            /* the price is left out; the rest of the row stands */
          }
        }
        base.tokens.push(tp);
      }
      bases.push(base);
    }
    return { readAt: Date.now(), block, host, bases };
  });
}

export interface LeaderSide {
  readAt: number;
  host: string;
  /** the leader's real balance of each followed token on Unichain, by lower-case address */
  balances: Record<string, bigint | undefined>;
  /** the leader's pool price, when the pair's registry knows the pool */
  price?: PoolPrice;
}

export async function readLeaderSide(pair: ResolvedPair, remoteTokens: Address[]): Promise<LeaderSide> {
  return withRpc("unichain", async (c, host) => {
    const res = (await multicallSettled(c, remoteTokens.map((t) => ({ address: t, abi: erc20Abi, functionName: "balanceOf", args: [pair.leader] })))) as Settled<bigint>[];
    const balances: Record<string, bigint | undefined> = {};
    remoteTokens.forEach((t, i) => (balances[t.toLowerCase()] = ok(res[i])));
    let price: PoolPrice | undefined;
    const reg = pair.registry;
    if (reg) {
      try {
        price = await poolPrice("unichain", reg.base.remote.address as Address, reg.tokens[0].remote.address as Address, POOLS.leaderPool.fee, POOLS.leaderPool.tickSpacing);
      } catch {
        /* left out */
      }
    }
    return { readAt: Date.now(), host, balances, price };
  });
}
