// The rest of the owner actions (APP-plan 3.5 and 3.6): everything Stage 3 left out. Each is data, like the first four in actions.ts, and
// goes through the same pipeline: validate in the form, simulate, show the decoded result, confirm (plain, a checkbox, or a typed word by
// the danger ranking), sign, five stages, read back at the receipt's block. The danger ranking:
//   plain     reversible and low impact: the bands, the thresholds, resuming buys, unpausing, a debt, an offer that is cancelled
//   checkbox  one sentence of consequence: the limits, exit-only, withdrawing, funding, adding a base or token, accepting ownership
//   typed     a word to type: freeze, pause, retire (permanent), withdrawing the reserve, transferring ownership, resetting the leader
//             position, removing a base or a token, binding the watcher to a vault (permanent)
import { erc20Abi } from "../abi/small.ts";
import { vaultAbi } from "../abi/vault.ts";
import { watcherAbi } from "../abi/watcher.ts";
import type { Abi, Address, PublicClient } from "viem";
import type { ActionDef, ReadBack } from "./actions.ts";
import { amount, bpsText } from "./format.ts";
import type { ResolvedPair } from "./pairs.ts";
import { runwaySwaps } from "./overview.ts";
import type { LimitsValue } from "./validate.ts";

const V = vaultAbi as unknown as Abi;
const W = watcherAbi as unknown as Abi;
const at = (b: bigint) => `read at block ${b.toLocaleString("en-US")}`;
const short = (a: string) => `${a.slice(0, 6)}...${a.slice(-4)}`;
const same = (a: string, b: string) => a.toLowerCase() === b.toLowerCase();

interface Base {
  pair: ResolvedPair;
}
function vaultCall(pair: ResolvedPair, a: Pick<ActionDef, "id" | "fn" | "args" | "title" | "button" | "consequence" | "danger" | "argsText" | "effect" | "readBack"> & Partial<ActionDef>): ActionDef {
  return { contract: "vault", chain: "base", address: pair.vault, abi: V, who: "owner", ...a } as ActionDef;
}
function watcherCall(pair: ResolvedPair, a: Pick<ActionDef, "id" | "fn" | "args" | "title" | "button" | "consequence" | "danger" | "argsText" | "effect" | "readBack"> & Partial<ActionDef>): ActionDef {
  return { contract: "watcher", chain: "lasna", address: pair.watcher, abi: W, who: "owner", ...a } as ActionDef;
}
const rd = (c: PublicClient, address: Address, abi: Abi, fn: string, args: readonly unknown[], block: bigint) =>
  c.readContract({ address, abi, functionName: fn, args, blockNumber: block } as never);

// ------------------------------------------------------------------------------------------------------------ vault

export function setLimitsAction(pair: ResolvedPair, remoteBase: Address, base: string, l: LimitsValue, fmt: (v: bigint) => string): ActionDef {
  return vaultCall(pair, {
    id: `setLimits:${remoteBase}`,
    fn: "setLimits",
    args: [remoteBase, l],
    title: `Change the limits for ${base}`,
    button: "Review the new limits",
    consequence: "Replaces every limit of this base at once. Buys already made are not undone. Changing a limit never resumes buys that a halt has latched.",
    danger: "checkbox",
    argsText: [
      `per trade at most ${fmt(l.perTradeCap)}, open exposure at most ${l.maxOpenExposure === 0n ? "no limit" : fmt(l.maxOpenExposure)}`,
      `buy tolerance ${bpsText(l.maxSlippageBps)}, exit tolerance ${bpsText(l.exitSlippageBps)}, minimum buy ${l.minBuySize === 0n ? "none" : fmt(l.minBuySize)}`,
      `window ${l.rollingWindow === 0 ? "off" : `${l.rollingWindow} s, at most ${fmt(l.rollingWindowBuyCap)}`}, halt after a loss of ${l.maxDrawdown === 0n ? "never" : fmt(l.maxDrawdown)}`,
    ],
    effect: "Limits: the current values to the ones above",
    async readBack(c, block) {
      const r = (await rd(c, pair.vault, V, "limits", [remoteBase], block)) as readonly unknown[];
      const ok = BigInt(r[6] as bigint) === l.perTradeCap && BigInt(r[8] as bigint) === l.maxOpenExposure && Number(r[0]) === l.maxSlippageBps && Number(r[4]) === l.exitSlippageBps && BigInt(r[10] as bigint) === l.minBuySize && BigInt(r[11] as bigint) === l.maxDrawdown;
      return { text: `The limits read back: per trade ${fmt(BigInt(r[6] as bigint))}, exposure ${BigInt(r[8] as bigint) === 0n ? "no limit" : fmt(BigInt(r[8] as bigint))}, ${at(block)}.`, matches: ok };
    },
  });
}

export function setRefBandAction(pair: ResolvedPair, remoteBase: Address, bps: number): ActionDef {
  return vaultCall(pair, {
    id: `setRefBand:${remoteBase}`,
    fn: "setRefBand",
    args: [remoteBase, bps],
    title: bps === 0 ? "Turn the price band off" : `Set the price band to ${bpsText(bps)}`,
    button: "Set the price band",
    consequence: "A buy whose implied price is further than this from the pool's own price is skipped and left out of the tracked leader position. 0 turns the check off.",
    danger: "plain",
    argsText: [`bps = ${bps}`],
    effect: "Price band: the current value to the new one",
    async readBack(c, block) {
      const v = Number(await rd(c, pair.vault, V, "refBandBps", [remoteBase], block));
      return { text: `The price band is now ${v} bps, ${at(block)}.`, matches: v === bps };
    },
  });
}

export function setExitBandAction(pair: ResolvedPair, remoteBase: Address, bps: number): ActionDef {
  return vaultCall(pair, {
    id: `setExitBand:${remoteBase}`,
    fn: "setExitBand",
    args: [remoteBase, bps],
    title: bps === 0 ? "Turn the exit band off" : `Set the exit band to ${bpsText(bps)}`,
    button: "Set the exit band",
    consequence: "A sale whose implied price is further than this from the pool's own price is skipped. 0 turns it off. A skipped exit still counts in the tracked leader position.",
    danger: "plain",
    argsText: [`bps = ${bps}`],
    effect: "Exit band: the current value to the new one",
    async readBack(c, block) {
      const v = Number(await rd(c, pair.vault, V, "exitBandBps", [remoteBase], block));
      return { text: `The exit band is now ${v} bps, ${at(block)}.`, matches: v === bps };
    },
  });
}

export function resumeBuysAction(pair: ResolvedPair, remoteBase: Address, base: string): ActionDef {
  return vaultCall(pair, {
    id: `resumeBuys:${remoteBase}`,
    fn: "resumeBuys",
    args: [remoteBase],
    title: `Resume buys for ${base}`,
    button: "Resume buys",
    consequence: "Clears the failure breaker and the drawdown halt, resets the failure count, and rebases the drawdown baseline to the realized result now, so the next buy does not trip it at once.",
    danger: "plain",
    argsText: [`remote base = ${short(remoteBase)}`],
    effect: "Halts: latched to cleared",
    async readBack(c, block) {
      const bc = (await rd(c, pair.vault, V, "buyControls", [remoteBase], block)) as { breakerTripped: boolean; drawdownTripped: boolean };
      const ok = !bc.breakerTripped && !bc.drawdownTripped;
      return { text: `Buys are ${ok ? "not halted" : "still halted"}, ${at(block)}.`, matches: ok };
    },
  });
}

export function setEthWarningAction(pair: ResolvedPair, wei: bigint): ActionDef {
  return vaultCall(pair, {
    id: "setEthLowThreshold",
    fn: "setEthLowThreshold",
    args: [wei],
    title: wei === 0n ? "Turn the ETH warning off" : `Set the ETH warning to ${amount(wei, 18, 8).short} ETH`,
    button: "Set the ETH warning",
    consequence: "The vault raises an EthLow event when its ETH falls under this, at its next delivery. A warning is only an event: nobody is told unless they watch for it. 0 turns it off.",
    danger: "plain",
    argsText: [`threshold = ${wei.toString()} wei`],
    effect: "ETH warning: the current value to the new one",
    async readBack(c, block) {
      const v = (await rd(c, pair.vault, V, "ethLowThreshold", [], block)) as bigint;
      return { text: `The ETH warning is now ${v === 0n ? "off" : `${amount(v, 18, 8).short} ETH`}, ${at(block)}.`, matches: v === wei };
    },
  });
}

export function configureBaseAction(pair: ResolvedPair, remote: Address, local: Address, decimals: number, l: LimitsValue, sym: string): ActionDef {
  return vaultCall(pair, {
    id: `configureBase:${remote}`,
    fn: "configureBase",
    args: [remote, local, decimals, l],
    title: `Add ${sym} as a base asset`,
    button: "Review the new base",
    consequence: "The vault can then buy tokens with it, under the limits above. A vault can have at most four bases in its life, and the watcher must also be told to watch the base on the leader's chain.",
    danger: "checkbox",
    argsText: [`remote ${short(remote)} on the leader's chain, local ${short(local)} on Base, ${decimals} decimals`],
    effect: "Bases: one more",
    async readBack(c, block) {
      const r = (await rd(c, pair.vault, V, "bases", [remote], block)) as readonly [Address, number, boolean];
      return { text: `${sym} is ${r[2] ? "now an active base" : "not an active base"}, ${at(block)}.`, matches: r[2] && same(r[0], local) };
    },
  });
}

export function removeBaseAction(pair: ResolvedPair, remote: Address, sym: string): ActionDef {
  return vaultCall(pair, {
    id: `removeBase:${remote}`,
    fn: "removeBase",
    args: [remote],
    title: `Remove the base asset ${sym}`,
    button: "Remove this base",
    consequence: "The vault stops mirroring against it. Inventory held against it is kept and can still be withdrawn. A removed base still counts toward the limit of four.",
    danger: "typed",
    typed: "remove",
    argsText: [`remote base = ${short(remote)}`],
    effect: "Base: active to removed",
    async readBack(c, block) {
      const r = (await rd(c, pair.vault, V, "bases", [remote], block)) as readonly [Address, number, boolean];
      return { text: `${sym} is now ${r[2] ? "still active" : "removed"}, ${at(block)}.`, matches: !r[2] };
    },
  });
}

export function configureTokenAction(pair: ResolvedPair, remote: Address, local: Address, decimals: number, remoteBase: Address, fee: number, tickSpacing: number, sym: string, baseSym: string): ActionDef {
  return vaultCall(pair, {
    id: `configureToken:${remote}:${remoteBase}`,
    fn: "configureToken",
    args: [remote, local, decimals, remoteBase, fee, tickSpacing],
    title: `Follow ${sym} against ${baseSym}`,
    button: "Review the new token",
    consequence: "The vault can then mirror swaps of this token against the base, in a pool with this fee and tick spacing that must already exist. The watcher must also watch the token on the leader's chain.",
    danger: "checkbox",
    argsText: [`remote ${short(remote)}, local ${short(local)}, ${decimals} decimals`, `base ${short(remoteBase)}, fee ${fee.toLocaleString("en-US")}, tick spacing ${tickSpacing.toLocaleString("en-US")}`],
    effect: "Tokens: one more pool",
    async readBack(c, block) {
      const p = (await rd(c, pair.vault, V, "pools", [remote, remoteBase], block)) as readonly [number, number, boolean];
      return { text: `The pool for ${sym} against ${baseSym} is ${p[2] ? `active (fee ${p[0]}, spacing ${p[1]})` : "not active"}, ${at(block)}.`, matches: p[2] && Number(p[0]) === fee && Number(p[1]) === tickSpacing };
    },
  });
}

export function removePoolAction(pair: ResolvedPair, remoteToken: Address, remoteBase: Address, sym: string, baseSym: string): ActionDef {
  return vaultCall(pair, {
    id: `removePool:${remoteToken}:${remoteBase}`,
    fn: "removePool",
    args: [remoteToken, remoteBase],
    title: `Stop following ${sym} against ${baseSym}`,
    button: "Remove this pool",
    consequence: "The vault stops mirroring this token against this base. Other pools of the token stay.",
    danger: "checkbox",
    argsText: [`token ${short(remoteToken)}, base ${short(remoteBase)}`],
    effect: "Pool: active to removed",
    async readBack(c, block) {
      const p = (await rd(c, pair.vault, V, "pools", [remoteToken, remoteBase], block)) as readonly [number, number, boolean];
      return { text: `The pool is now ${p[2] ? "still active" : "removed"}, ${at(block)}.`, matches: !p[2] };
    },
  });
}

export function removeTokenAction(pair: ResolvedPair, remote: Address, sym: string): ActionDef {
  return vaultCall(pair, {
    id: `removeToken:${remote}`,
    fn: "removeToken",
    args: [remote],
    title: `Remove the token ${sym}`,
    button: "Remove this token",
    consequence: "Removes the token and its pools against every base. It hides the token's exits from the vault's view: the inventory stays in the vault, and withdrawing recovers it.",
    danger: "typed",
    typed: "remove",
    argsText: [`token = ${short(remote)}`],
    effect: "Token: active to removed",
    async readBack(c, block) {
      const t = (await rd(c, pair.vault, V, "tokens", [remote], block)) as readonly [Address, boolean];
      return { text: `${sym} is now ${t[1] ? "still active" : "removed"}, ${at(block)}.`, matches: !t[1] };
    },
  });
}

export function withdrawAction(pair: ResolvedPair, token: Address | null, value: bigint, sym: string, decimals: number, owner: Address): ActionDef {
  const zero = "0x0000000000000000000000000000000000000000" as Address;
  return vaultCall(pair, {
    id: `withdraw:${token ?? "eth"}`,
    fn: "withdraw",
    args: [token ?? zero, value],
    title: `Withdraw ${amount(value, decimals, 8).short} ${sym}`,
    button: "Review the withdrawal",
    consequence: `Sends it from the vault to the owner's address (${short(owner)}). This is the only way funds leave the vault other than mirrored swaps and callback payments.`,
    danger: "checkbox",
    argsText: [`${token ? `token ${short(token)}` : "the vault's own ETH"}, amount ${amount(value, decimals, decimals).full}`],
    effect: `${sym} in the vault: down by this amount`,
    async readBack(c, block, account) {
      const owner_ = (await rd(c, pair.vault, V, "owner", [], block)) as Address;
      return { text: `Withdrawn to ${short(owner_)}${same(owner_, account) ? ", you" : ""}, ${at(block)}.`, matches: true };
    },
  });
}

export function resetLeaderPositionAction(pair: ResolvedPair, remoteToken: Address, sym: string, before: bigint, decimals: number): ActionDef {
  return vaultCall(pair, {
    id: `resetLeaderPosition:${remoteToken}`,
    fn: "resetLeaderPosition",
    args: [remoteToken],
    title: `Reset the tracked leader position in ${sym}`,
    button: "Reset the tracked position",
    consequence:
      "Sets the tracked position to zero and trades nothing itself. From then on the next leader sale of the token, however small, asks for all the vault holds, and so does each later one. That can leave the vault holding MORE than without the reset. Do not use it while exits report CapacityExceeded: withdraw instead.",
    danger: "typed",
    typed: "reset",
    argsText: [`token = ${short(remoteToken)}, tracked position now ${amount(before, decimals, 8).short} ${sym}`],
    effect: `Tracked leader position: ${amount(before, decimals, 8).short} ${sym} to 0`,
    async readBack(c, block) {
      const v = (await rd(c, pair.vault, V, "leaderPosition", [remoteToken], block)) as bigint;
      return { text: `The tracked position is now ${v === 0n ? "zero" : amount(v, decimals, 8).short}, ${at(block)}.`, matches: v === 0n };
    },
  });
}

export function transferOwnershipAction(pair: ResolvedPair, contract: "vault" | "watcher", newOwner: Address): ActionDef {
  const vault = contract === "vault";
  const mk = vault ? vaultCall : watcherCall;
  return mk(pair, {
    id: `transferOwnership:${contract}`,
    fn: "transferOwnership",
    args: [newOwner],
    title: `Offer ownership of the ${contract} to ${short(newOwner)}`,
    button: "Offer ownership",
    consequence: `Nothing changes until ${short(newOwner)} accepts, and until then you stay the owner and can cancel the offer. The ${vault ? "watcher" : "vault"} has its own owner: hold and transfer both together, or neither.`,
    danger: "typed",
    typed: "transfer",
    argsText: [`new owner = ${newOwner}`],
    effect: "Offered to: nobody to the new owner",
    async readBack(c, block) {
      const p = (await rd(c, vault ? pair.vault : pair.watcher, vault ? V : W, "pendingOwner", [], block)) as Address;
      return { text: `The ${contract} is now offered to ${short(p)}, ${at(block)}.`, matches: same(p, newOwner) };
    },
  });
}

export function cancelOwnershipAction(pair: ResolvedPair, contract: "vault" | "watcher", pending: Address): ActionDef {
  const vault = contract === "vault";
  const mk = vault ? vaultCall : watcherCall;
  return mk(pair, {
    id: `cancelOwnership:${contract}`,
    fn: "cancelOwnershipTransfer",
    args: [],
    title: `Cancel the offer of the ${contract} to ${short(pending)}`,
    button: "Cancel the offer",
    consequence: "The nominated account can no longer accept. You stay the owner.",
    danger: "plain",
    argsText: ["no arguments"],
    effect: "Offered to: the nominated account to nobody",
    async readBack(c, block) {
      const p = (await rd(c, vault ? pair.vault : pair.watcher, vault ? V : W, "pendingOwner", [], block)) as Address;
      const none = /^0x0+$/.test(p);
      return { text: `${none ? "No offer is pending" : `The offer to ${short(p)} is still pending`}, ${at(block)}.`, matches: none };
    },
  });
}

// ----------------------------------------------------------------------------------------------------------- watcher

export function pauseAction(pair: ResolvedPair): ActionDef {
  return watcherCall(pair, {
    id: "pause",
    fn: "pause",
    args: [],
    title: "Pause the watcher",
    button: "Pause the watcher",
    consequence: "While it is paused the watcher requests no callbacks. Leader swaps it sees meanwhile are never replayed, so the vault will not follow them even after you unpause.",
    danger: "typed",
    typed: "pause",
    argsText: ["no arguments"],
    effect: "Watcher: running to paused",
    async readBack(c, block) {
      const p = (await rd(c, pair.watcher, W, "paused", [], block)) as boolean;
      return { text: `The watcher is now ${p ? "paused" : "running"}, ${at(block)}.`, matches: p };
    },
  });
}

export function unpauseAction(pair: ResolvedPair): ActionDef {
  return watcherCall(pair, {
    id: "unpause",
    fn: "unpause",
    args: [],
    title: "Unpause the watcher",
    button: "Unpause the watcher",
    consequence: "The watcher follows the leader again from here. Swaps it saw while paused are not replayed.",
    danger: "plain",
    argsText: ["no arguments"],
    effect: "Watcher: paused to running",
    async readBack(c, block) {
      const p = (await rd(c, pair.watcher, W, "paused", [], block)) as boolean;
      return { text: `The watcher is now ${p ? "still paused" : "running"}, ${at(block)}.`, matches: !p };
    },
  });
}

export function retireAction(pair: ResolvedPair): ActionDef {
  return watcherCall(pair, {
    id: "retire",
    fn: "retire",
    args: [],
    title: "Retire the watcher for good",
    button: "Retire the watcher",
    consequence: "This is permanent and cannot be undone. A retired watcher unsubscribes from every token, never reacts again, and can only have its reserve withdrawn. The vault it is bound to then follows nothing.",
    danger: "typed",
    typed: "retire",
    argsText: ["no arguments"],
    effect: "Watcher: running to retired, permanently",
    async readBack(c, block) {
      const r = (await rd(c, pair.watcher, W, "retired", [], block)) as boolean;
      return { text: `The watcher is now ${r ? "retired" : "not retired"}, ${at(block)}.`, matches: r };
    },
  });
}

export function setThresholdsAction(pair: ResolvedPair, low: bigint, critical: bigint): ActionDef {
  return watcherCall(pair, {
    id: "setReserveThresholds",
    fn: "setReserveThresholds",
    args: [low, critical],
    title: "Set the reserve marks",
    button: "Set the reserve marks",
    consequence: "The watcher raises a ReserveLow event when its balance falls under a mark, at its next reaction. A warning is only an event: nobody is told unless they watch for it. 0 turns a mark off.",
    danger: "plain",
    argsText: [`low = ${amount(low, 18, 18).full} lREACT, critical = ${amount(critical, 18, 18).full} lREACT`],
    effect: "Reserve marks: the current values to the new ones",
    async readBack(c, block) {
      const l = (await rd(c, pair.watcher, W, "reserveLowThreshold", [], block)) as bigint;
      const k = (await rd(c, pair.watcher, W, "reserveCriticalThreshold", [], block)) as bigint;
      return { text: `The marks are now low ${amount(l, 18, 8).short} and critical ${amount(k, 18, 8).short} lREACT, ${at(block)}.`, matches: l === low && k === critical };
    },
  });
}

export function withdrawReserveAction(pair: ResolvedPair, value: bigint, balance: bigint): ActionDef {
  const left = balance > value ? balance - value : 0n;
  return watcherCall(pair, {
    id: "withdrawReserve",
    fn: "withdrawReserve",
    args: [value],
    title: `Withdraw ${amount(value, 18, 8).short} lREACT from the reserve`,
    button: "Review the withdrawal",
    consequence: `Sends it to the owner. The reserve is what the system contract pays each reaction from: ${amount(left, 18, 8).short} lREACT would be left, about ${runwaySwaps(left)} more leader swaps at the measured testnet cost. Withdrawing everything leaves the watcher unable to pay, and a reaction that cannot be paid leaves a debt.`,
    danger: "typed",
    typed: "withdraw",
    argsText: [`amount = ${amount(value, 18, 18).full} lREACT`],
    effect: `Reserve: ${amount(balance, 18, 6).short} to ${amount(left, 18, 6).short} lREACT`,
    async readBack(c, block) {
      const b = await c.getBalance({ address: pair.watcher, blockNumber: block });
      return { text: `The reserve is now ${amount(b, 18, 8).short} lREACT, ${at(block)}.`, matches: b <= left };
    },
  });
}

export function addTokenAction(pair: ResolvedPair, token: Address): ActionDef {
  return watcherCall(pair, {
    id: `addToken:${token}`,
    fn: "addToken",
    args: [token],
    title: `Watch the token ${short(token)}`,
    button: "Review the token",
    consequence: "The watcher subscribes to the leader's transfers of this token on Unichain, which costs reserve with every swap that touches it. The vault must also be configured for the token.",
    danger: "checkbox",
    argsText: [`token = ${token}`],
    effect: "Watched tokens: one more",
    async readBack(c, block) {
      const w = (await rd(c, pair.watcher, W, "watched", [token], block)) as boolean;
      return { text: `The token is now ${w ? "watched" : "not watched"}, ${at(block)}.`, matches: w };
    },
  });
}

export function removeWatchedTokenAction(pair: ResolvedPair, token: Address, sym: string): ActionDef {
  return watcherCall(pair, {
    id: `removeWatchedToken:${token}`,
    fn: "removeToken",
    args: [token],
    title: `Stop watching ${sym}`,
    button: "Stop watching this token",
    consequence: "The watcher unsubscribes from the token. The leader's swaps of it are no longer seen, so the vault cannot follow them. The watcher must keep at least the base watched to follow anything.",
    danger: "checkbox",
    argsText: [`token = ${token}`],
    effect: "Watched tokens: one fewer",
    async readBack(c, block) {
      const w = (await rd(c, pair.watcher, W, "watched", [token], block)) as boolean;
      return { text: `The token is now ${w ? "still watched" : "not watched"}, ${at(block)}.`, matches: !w };
    },
  });
}

export function setVaultAction(pair: ResolvedPair, vault: Address): ActionDef {
  return watcherCall(pair, {
    id: "setVault",
    fn: "setVault",
    args: [vault],
    title: `Bind this watcher to the vault ${short(vault)}`,
    button: "Review the binding",
    consequence: "This is permanent. A watcher can be bound to one vault, once, and never changed. Before signing, check that this vault's callback sender is this watcher: the vault cannot be re-pointed either.",
    danger: "typed",
    typed: "bind",
    argsText: [`vault = ${vault}`],
    effect: "Vault: none to the address above, permanently",
    async readBack(c, block) {
      const v = (await rd(c, pair.watcher, W, "vault", [], block)) as Address;
      return { text: `The watcher is now bound to ${short(v)}, ${at(block)}.`, matches: same(v, vault) };
    },
  });
}

// ------------------------------------------------------------------------------------------------ funding (plain transfers)

/** A plain transfer of the chain's own currency to a contract the visitor owns or funds: the destination is fixed, never typed. */
export function fundValueAction(pair: ResolvedPair, contract: "vault" | "watcher", value: bigint): ActionDef {
  const vault = contract === "vault";
  const to = vault ? pair.vault : pair.watcher;
  const sym = vault ? "ETH" : "lREACT";
  return {
    id: `fund:${contract}`,
    kind: "value",
    contract,
    chain: vault ? "base" : "lasna",
    address: to,
    abi: (vault ? V : W) as Abi,
    fn: "",
    args: [],
    value,
    title: `Send ${amount(value, 18, 8).short} ${sym} to the ${contract}`,
    button: `Send ${sym} to the ${contract}`,
    who: "anyone",
    consequence: vault
      ? "A plain transfer to the vault's address. The vault's ETH pays for each delivery from Reactive. Only the owner can take it out again."
      : "A plain transfer of lREACT to the watcher's address. Do not fund it through the system contract's depositTo: that credit is not in the watcher's balance, so the reserve warning cannot see it.",
    danger: "checkbox",
    argsText: [`to = ${to} (fixed), value = ${amount(value, 18, 18).full} ${sym}`],
    effect: `The ${contract}'s ${sym}: up by this amount`,
    async readBack(c, block) {
      const b = await c.getBalance({ address: to, blockNumber: block });
      return { text: `The ${contract} now holds ${amount(b, 18, 8).short} ${sym}, ${at(block)}.`, matches: b >= value };
    },
  };
}

/** A plain ERC-20 transfer of the base token to the vault: the destination is fixed. */
export function fundTokenAction(pair: ResolvedPair, token: Address, sym: string, decimals: number, value: bigint): ActionDef {
  return {
    id: `fundToken:${token}`,
    contract: "vault",
    chain: "base",
    address: token,
    abi: erc20Abi as unknown as Abi,
    fn: "transfer",
    args: [pair.vault, value],
    who: "anyone",
    title: `Send ${amount(value, decimals, 8).short} ${sym} to the vault`,
    button: `Send ${sym} to the vault`,
    consequence: `An ordinary token transfer to the vault's address, which the vault then holds as its base asset. Only the owner can withdraw it.`,
    danger: "checkbox",
    argsText: [`token ${short(token)}, to = ${pair.vault} (fixed), amount = ${amount(value, decimals, decimals).full} ${sym}`],
    effect: `The vault's ${sym}: up by this amount`,
    async readBack(c, block) {
      const b = (await c.readContract({ address: token, abi: erc20Abi, functionName: "balanceOf", args: [pair.vault], blockNumber: block } as never)) as bigint;
      return { text: `The vault now holds ${amount(b, decimals, 8).short} ${sym}, ${at(block)}.`, matches: b >= value };
    },
  };
}

export type { Base, ReadBack };
