// The setup wizard's logic (APP-plan 7): the browser-side bytecode proof, the two deployments as actions, and the reads that say which step is done.
// Nothing here holds a key. The wizard keeps only a small localStorage note (the addresses it chose and the ones it saw deployed); every "done"
// is read from the chain.
import { encodeDeployData, getAddress, keccak256, type Abi, type Address, type PublicClient } from "viem";
import { vaultAbi } from "../abi/vault.ts";
import { watcherAbi } from "../abi/watcher.ts";
import { erc20Abi } from "../abi/small.ts";
import { DEPLOYMENT_TXS, INFRA } from "../registry.ts";
import { withRpc } from "./clients.ts";
import type { ActionDef } from "./actions.ts";
import type { ResolvedPair } from "./pairs.ts";
import { poolPrice } from "./positions.ts";
import type { LimitsValue } from "./validate.ts";

export const WATCHER_GAS_NOTE = "Recorded cost of the demo deployment: 2,041,920 gas, about 0.204 lREACT, plus the reserve.";
export const VAULT_GAS_NOTE = "Recorded cost of the demo deployment: 5,618,119 gas on Base Sepolia.";
export const CALLBACK_GAS = 800_000n;
export const CHAIN_IDS = { unichain: 1301n, base: 84532n, lasna: 5318007n } as const;

/** The README's default limits, the ones the demo vault was deployed with. */
export const DEFAULT_LIMITS: LimitsValue = {
  maxSlippageBps: 300,
  perTokenMaxSlippageBps: 0,
  rollingWindow: 3600,
  failureStreakThreshold: 3,
  exitSlippageBps: 500,
  exitLeaderFloorBps: 0,
  perTradeCap: 10n ** 16n,
  perTokenCap: 0n,
  maxOpenExposure: 5n * 10n ** 16n,
  rollingWindowBuyCap: 5n * 10n ** 16n,
  minBuySize: 10n ** 14n,
  maxDrawdown: 10n ** 16n,
};

export interface Note {
  leader?: string;
  remoteBase?: string;
  remoteToken?: string;
  localBase?: string;
  localToken?: string;
  fee?: string;
  tickSpacing?: string;
  watcher?: string;
  vault?: string;
  hashes?: { watcher?: string; vault?: string };
}
const KEY = "mooch-setup-v1";
export const loadNote = (): Note => {
  try {
    return JSON.parse(localStorage.getItem(KEY) ?? "{}") as Note;
  } catch {
    return {};
  }
};
export const saveNote = (n: Note) => {
  try {
    localStorage.setItem(KEY, JSON.stringify(n));
  } catch {
    /* storage refused: the wizard still works, it just cannot resume from this note */
  }
};

// ---------------------------------------------------------------------------------------------------------------- the proof

export interface Proof {
  contract: "vault" | "watcher";
  chain: "base" | "lasna";
  /** keccak256 of the creation bytecode this page would deploy */
  hash: string;
  bytes: number;
  txHash: string;
  state: "match" | "differs" | "unreachable";
  detail: string;
}

/** The browser performs the proof itself: the demo deployment transaction's input must start with the creation bytecode this page ships. */
export async function runProofs(): Promise<Proof[]> {
  const [{ vaultCreation }, { watcherCreation }] = await Promise.all([import("../creation/vault.ts"), import("../creation/watcher.ts")]);
  const one = async (contract: "vault" | "watcher", chain: "base" | "lasna", code: string, txHash: string): Promise<Proof> => {
    const base = { contract, chain, hash: keccak256(code as `0x${string}`), bytes: (code.length - 2) / 2, txHash };
    try {
      const tx = await withRpc(chain, (c) => c.getTransaction({ hash: txHash as `0x${string}` }));
      const ok = tx.input.toLowerCase().startsWith(code.toLowerCase());
      return { ...base, state: ok ? "match" : "differs", detail: ok ? `The demo ${contract}'s deployment transaction starts with exactly these ${base.bytes.toLocaleString("en-US")} bytes.` : `The demo ${contract}'s deployment transaction does not start with these bytes. Do not deploy.` };
    } catch {
      return { ...base, state: "unreachable", detail: `The demo ${contract}'s deployment transaction could not be read from ${chain === "base" ? "Base Sepolia" : "Reactive Lasna"}, so the proof could not run.` };
    }
  };
  return Promise.all([one("watcher", "lasna", watcherCreation, DEPLOYMENT_TXS.watcherCreation.hash), one("vault", "base", vaultCreation, DEPLOYMENT_TXS.vaultCreation.hash)]);
}

// ---------------------------------------------------------------------------------------------------------------- step 0 reads

export interface TokenFacts {
  symbol: string;
  decimals: number;
}
export async function readToken(chain: "base" | "unichain", address: Address): Promise<TokenFacts | null> {
  try {
    return await withRpc(chain, async (c) => {
      const [symbol, decimals] = await Promise.all([
        c.readContract({ address, abi: erc20Abi, functionName: "symbol" }) as Promise<string>,
        c.readContract({ address, abi: erc20Abi, functionName: "decimals" }) as Promise<number>,
      ]);
      return { symbol, decimals: Number(decimals) };
    });
  } catch {
    return null;
  }
}

export interface MarketChecks {
  leaderIsAccount: boolean | null;
  remoteBase: TokenFacts | null;
  remoteToken: TokenFacts | null;
  localBase: TokenFacts | null;
  localToken: TokenFacts | null;
  poolInitialized: boolean | null;
}
export async function readMarket(n: { leader: Address; remoteBase: Address; remoteToken: Address; localBase: Address; localToken: Address; fee: number; tickSpacing: number }): Promise<MarketChecks> {
  const [code, rb, rt, lb, lt, pool] = await Promise.all([
    withRpc("unichain", (c) => c.getCode({ address: n.leader })).then((x) => !x || x === "0x").catch(() => null),
    readToken("unichain", n.remoteBase),
    readToken("unichain", n.remoteToken),
    readToken("base", n.localBase),
    readToken("base", n.localToken),
    poolPrice("base", n.localBase, n.localToken, n.fee, n.tickSpacing).then((p) => p.sqrtPriceX96 > 0n).catch(() => null),
  ]);
  return { leaderIsAccount: code, remoteBase: rb, remoteToken: rt, localBase: lb, localToken: lt, poolInitialized: pool };
}

// ---------------------------------------------------------------------------------------------------------------- the deployments as actions

const same = (a: string, b: string) => a.toLowerCase() === b.toLowerCase();
const at = (b: bigint) => `read at block ${b.toLocaleString("en-US")}`;
const ZERO = "0x0000000000000000000000000000000000000000" as Address;
const short = (a: string) => `${a.slice(0, 6)}...${a.slice(-4)}`;

export interface Market {
  leader: Address;
  remoteBase: Address;
  remoteToken: Address;
  localBase: Address;
  localToken: Address;
  baseDecimals: number;
  tokenDecimals: number;
  fee: number;
  tickSpacing: number;
}

export async function watcherDeployAction(m: Market, owner: Address, reserve: bigint, onAddress: (a: Address, block: bigint, hash?: string) => void): Promise<ActionDef> {
  const { watcherCreation } = await import("../creation/watcher.ts");
  const args = [CHAIN_IDS.unichain, CHAIN_IDS.base, m.leader, INFRA.poolManagerUnichain.address as Address, [m.remoteBase, m.remoteToken], CALLBACK_GAS, owner] as const;
  const data = encodeDeployData({ abi: watcherAbi as unknown as Abi, bytecode: watcherCreation as `0x${string}`, args: args as unknown as unknown[] });
  let created: Address | undefined;
  return {
    id: "deployWatcher",
    kind: "create",
    data,
    value: reserve,
    contract: "watcher",
    chain: "lasna",
    address: ZERO,
    abi: watcherAbi as unknown as Abi,
    fn: "constructor",
    args: [],
    title: "Deploy the watcher on Reactive Lasna",
    button: "Review the watcher deployment",
    who: "anyone",
    consequence: `This creates a new contract and sends the reserve with it. The reserve pays for the watcher's work and can be withdrawn by the owner later; the deployment fee cannot be recovered. You become the owner. ${WATCHER_GAS_NOTE}`,
    danger: "checkbox",
    argsText: [
      `origin chain 1301 (Unichain Sepolia), destination chain 84532 (Base Sepolia)`,
      `leader ${m.leader}`,
      `origin PoolManager ${INFRA.poolManagerUnichain.address}`,
      `tokens watched: ${short(m.remoteBase)} (base) and ${short(m.remoteToken)}`,
      `callback gas ${CALLBACK_GAS.toLocaleString("en-US")}, owner ${owner}, reserve sent ${(Number(reserve) / 1e18).toString()} lREACT`,
    ],
    effect: "Watchers: you own one more, not yet bound to a vault",
    onReceipt: (r) => {
      if (r.contractAddress) {
        created = getAddress(r.contractAddress);
        onAddress(created, r.blockNumber);
      }
    },
    async readBack(c, block) {
      if (!created) return { text: "The receipt did not name a contract address.", matches: false };
      const rd = (fn: string) => c.readContract({ address: created!, abi: watcherAbi as unknown as Abi, functionName: fn, blockNumber: block } as never);
      const [leader, o, gas, toks] = (await Promise.all([rd("LEADER"), rd("OWNER"), rd("CALLBACK_GAS_LIMIT"), rd("watchedTokens")])) as [Address, Address, bigint, Address[]];
      const ok = same(leader, m.leader) && same(o, owner) && gas === CALLBACK_GAS && toks.length === 2;
      return { text: `The watcher is at ${created}: leader ${short(leader)}, owner ${short(o)}, callback gas ${gas.toLocaleString("en-US")}, ${toks.length} tokens watched, ${at(block)}.`, matches: ok };
    },
  };
}

export async function vaultDeployAction(m: Market, owner: Address, watcher: Address, limits: LimitsValue, onAddress: (a: Address, block: bigint) => void): Promise<ActionDef> {
  const { vaultCreation } = await import("../creation/vault.ts");
  const args = [INFRA.callbackProxyBase.address, watcher, INFRA.poolManagerBase.address, owner, m.leader, m.localBase, m.remoteBase, m.baseDecimals, limits] as const;
  const data = encodeDeployData({ abi: vaultAbi as unknown as Abi, bytecode: vaultCreation as `0x${string}`, args: args as unknown as unknown[] });
  let created: Address | undefined;
  return {
    id: "deployVault",
    kind: "create",
    data,
    contract: "vault",
    chain: "base",
    address: ZERO,
    abi: vaultAbi as unknown as Abi,
    fn: "constructor",
    args: [],
    title: "Deploy the vault on Base Sepolia",
    button: "Review the vault deployment",
    who: "anyone",
    consequence: `This creates the vault. It starts switched off. It follows the watcher below and no other, and that cannot be changed later. ${VAULT_GAS_NOTE}`,
    danger: "checkbox",
    argsText: [
      `callback proxy ${INFRA.callbackProxyBase.address}`,
      `watcher ${watcher}`,
      `PoolManager ${INFRA.poolManagerBase.address}, owner ${owner}, leader ${m.leader}`,
      `base ${m.localBase} (remote ${short(m.remoteBase)}), ${m.baseDecimals} decimals`,
      `limits: per buy ${(Number(limits.perTradeCap) / 1e18).toString()}, open exposure ${(Number(limits.maxOpenExposure) / 1e18).toString()}, per ${limits.rollingWindow / 60} min ${(Number(limits.rollingWindowBuyCap) / 1e18).toString()}, buy slippage ${limits.maxSlippageBps / 100}%, exit slippage ${limits.exitSlippageBps / 100}%`,
    ],
    effect: "Vaults: you own one more, switched off",
    onReceipt: (r) => {
      if (r.contractAddress) {
        created = getAddress(r.contractAddress);
        onAddress(created, r.blockNumber);
      }
    },
    async readBack(c, block) {
      if (!created) return { text: "The receipt did not name a contract address.", matches: false };
      const rd = (fn: string) => c.readContract({ address: created!, abi: vaultAbi as unknown as Abi, functionName: fn, blockNumber: block } as never);
      const [leader, o, sender, en] = (await Promise.all([rd("LEADER"), rd("owner"), rd("_CALLBACK_SENDER"), rd("enabled")])) as [Address, Address, Address, boolean];
      return { text: `The vault is at ${created}: leader ${short(leader)}, owner ${short(o)}, follows watcher ${short(sender)}, mirroring ${en ? "on" : "off"}, ${at(block)}.`, matches: same(leader, m.leader) && same(o, owner) && same(sender, watcher) && !en };
    },
  };
}

// ---------------------------------------------------------------------------------------------------------------- what is done

export interface Status {
  block?: bigint;
  watcherExists: boolean;
  vaultExists: boolean;
  watcherOwner?: Address;
  vaultOwner?: Address;
  watcherLeader?: Address;
  vaultLeader?: Address;
  watcherVault?: Address;
  vaultSender?: Address;
  bound: boolean;
  tokenConfigured: boolean;
  lowMark?: bigint;
  critMark?: bigint;
  ethLow?: bigint;
  watcherBalance?: bigint;
  vaultBalance?: bigint;
  enabled?: boolean;
}

const isSet = (a?: string) => !!a && !same(a, ZERO);

/** Every step's "done" comes from here: reads of the two contracts, never from the note. */
export async function readStatus(note: { watcher?: Address; vault?: Address; remoteBase?: Address; remoteToken?: Address }): Promise<Status> {
  const s: Status = { watcherExists: false, vaultExists: false, bound: false, tokenConfigured: false };
  const read = async (c: PublicClient, address: Address, abi: Abi, fn: string, args: unknown[] = []) => {
    try {
      return await c.readContract({ address, abi, functionName: fn, args } as never);
    } catch {
      return undefined;
    }
  };
  if (note.watcher) {
    await withRpc("lasna", async (c) => {
      const code = await c.getCode({ address: note.watcher! });
      s.watcherExists = !!code && code !== "0x";
      if (!s.watcherExists) return;
      const W = watcherAbi as unknown as Abi;
      const [o, l, v, lo, cr, bal] = await Promise.all([read(c, note.watcher!, W, "OWNER"), read(c, note.watcher!, W, "LEADER"), read(c, note.watcher!, W, "vault"), read(c, note.watcher!, W, "reserveLowThreshold"), read(c, note.watcher!, W, "reserveCriticalThreshold"), c.getBalance({ address: note.watcher! })]);
      s.watcherOwner = o as Address | undefined;
      s.watcherLeader = l as Address | undefined;
      s.watcherVault = v as Address | undefined;
      s.lowMark = lo as bigint | undefined;
      s.critMark = cr as bigint | undefined;
      s.watcherBalance = bal;
    }).catch(() => undefined);
  }
  if (note.vault) {
    await withRpc("base", async (c) => {
      s.block = await c.getBlockNumber();
      const code = await c.getCode({ address: note.vault! });
      s.vaultExists = !!code && code !== "0x";
      if (!s.vaultExists) return;
      const V = vaultAbi as unknown as Abi;
      const [o, l, sender, eth, en, bal] = await Promise.all([read(c, note.vault!, V, "owner"), read(c, note.vault!, V, "LEADER"), read(c, note.vault!, V, "_CALLBACK_SENDER"), read(c, note.vault!, V, "ethLowThreshold"), read(c, note.vault!, V, "enabled"), c.getBalance({ address: note.vault! })]);
      s.vaultOwner = o as Address | undefined;
      s.vaultLeader = l as Address | undefined;
      s.vaultSender = sender as Address | undefined;
      s.ethLow = eth as bigint | undefined;
      s.enabled = en as boolean | undefined;
      s.vaultBalance = bal;
      if (note.remoteToken && note.remoteBase) {
        const p = (await read(c, note.vault!, V, "pools", [note.remoteToken, note.remoteBase])) as readonly [number, number, boolean] | undefined;
        s.tokenConfigured = !!p && p[2] === true;
      }
    }).catch(() => undefined);
  }
  s.bound = isSet(s.watcherVault) && !!note.vault && same(s.watcherVault!, note.vault) && !!note.watcher && !!s.vaultSender && same(s.vaultSender, note.watcher) && !!s.watcherLeader && !!s.vaultLeader && same(s.watcherLeader, s.vaultLeader);
  return s;
}

/** A ResolvedPair for the actions the app already has (configure the token, bind, marks, ETH warning, funding, enable). */
export function pairFrom(label: string, watcher: Address, vault: Address, leader: Address, owner: Address | undefined, remoteBase: Address): ResolvedPair {
  return { isDemo: false, key: "other", label, vault, watcher, leader, owner, bases: [{ remote: remoteBase }] };
}
