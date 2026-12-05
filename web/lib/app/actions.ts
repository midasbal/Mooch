// The owner actions of this release (APP-plan 3.5, 3.6): the smallest ones. Each is data: the call, who may make it, what it does in one
// sentence, how dangerous it is (which confirmation it needs), and how to read the result back. Stage 4 adds the rest the same way.
import type { Abi, Address, PublicClient } from "viem";
import { vaultAbi } from "../abi/vault.ts";
import { watcherAbi } from "../abi/watcher.ts";
import { payableAbi } from "../abi/small.ts";
import { INFRA } from "../registry.ts";
import type { ChainKey } from "../deployments.ts";
import type { ResolvedPair } from "./pairs.ts";

export type Who = "owner" | "anyone" | "pendingOwner";
export type Danger = "plain" | "checkbox" | "typed";

export interface ReadBack {
  /** what was read, in words */
  text: string;
  /** whether the value read is the one the action should have produced */
  matches: boolean;
}

export interface ActionDef {
  id: string;
  
  kind?: "call" | "value" | "create";
  /** for a contract creation: the creation bytecode with its constructor arguments appended */
  data?: `0x${string}`;
  /** called with the receipt of a successful transaction, before the read-back (the setup wizard learns a new address from it) */
  onReceipt?: (receipt: { contractAddress?: Address | null; blockNumber: bigint }) => void;
  contract: "vault" | "watcher";
  chain: ChainKey;
  address: Address;
  abi: Abi;
  fn: string;
  args: readonly unknown[];
  value?: bigint;
  /** the heading of the confirmation: a plain statement of what is about to happen */
  title: string;
  /** the button */
  button: string;
  who: Who;
  /** one sentence on what it does, and what it does not */
  consequence: string;
  danger: Danger;
  /** the word to type, for a typed confirmation */
  typed?: string;
  /** the arguments in plain words, one line each */
  argsText: string[];
  /** the state before and after, in words */
  effect: string;
  readBack(c: PublicClient, block: bigint, account: Address): Promise<ReadBack>;
}

const blockText = (b: bigint) => `read at block ${b.toLocaleString("en-US")}`;

export function setEnabledAction(pair: ResolvedPair, next: boolean): ActionDef {
  return {
    id: `setEnabled:${next}`,
    contract: "vault",
    chain: "base",
    address: pair.vault,
    abi: vaultAbi as unknown as Abi,
    fn: "setEnabled",
    args: [next],
    title: next ? "Switch mirroring on" : "Switch mirroring off",
    button: next ? "Resume mirroring" : "Freeze the vault",
    who: "owner",
    consequence: next
      ? "Buys and sells follow the leader again."
      : "Freezing stops exits too: while it is off the vault follows nothing, and sells are not followed either. Withdrawing stays possible.",
    danger: next ? "plain" : "typed",
    typed: next ? undefined : "freeze",
    argsText: [`enabled = ${next ? "true (on)" : "false (off)"}`],
    effect: next ? "Mirroring: off to on" : "Mirroring: on to off",
    async readBack(c, block) {
      const v = (await c.readContract({ address: pair.vault, abi: vaultAbi, functionName: "enabled", blockNumber: block })) as boolean;
      return { text: `Mirroring is now ${v ? "on" : "off"}, ${blockText(block)}.`, matches: v === next };
    },
  };
}

export function setExitOnlyAction(pair: ResolvedPair, next: boolean): ActionDef {
  return {
    id: `setExitOnly:${next}`,
    contract: "vault",
    chain: "base",
    address: pair.vault,
    abi: vaultAbi as unknown as Abi,
    fn: "setExitOnly",
    args: [next],
    title: next ? "Switch to exit-only mode" : "Leave exit-only mode",
    button: next ? "Turn exit-only on" : "Turn exit-only off",
    who: "owner",
    consequence: next ? "No new buys. Sells still follow the leader." : "Buys follow the leader again.",
    danger: "checkbox",
    argsText: [`exitOnly = ${next ? "true (on)" : "false (off)"}`],
    effect: next ? "Exit-only: off to on" : "Exit-only: on to off",
    async readBack(c, block) {
      const v = (await c.readContract({ address: pair.vault, abi: vaultAbi, functionName: "exitOnly", blockNumber: block })) as boolean;
      return { text: `Exit-only is now ${v ? "on" : "off"}, ${blockText(block)}.`, matches: v === next };
    },
  };
}

/** Anyone may call coverDebt on either contract: it pays the contract's whole debt from the contract's own balance. */
export function coverDebtAction(pair: ResolvedPair, contract: "vault" | "watcher"): ActionDef {
  const vault = contract === "vault";
  const debtAt = vault ? INFRA.callbackProxyBase.address : INFRA.systemContractLasna.address;
  const target = vault ? pair.vault : pair.watcher;
  return {
    id: `coverDebt:${contract}`,
    contract,
    chain: vault ? "base" : "lasna",
    address: target,
    abi: (vault ? vaultAbi : watcherAbi) as unknown as Abi,
    fn: "coverDebt",
    args: [],
    title: vault ? "Pay the vault's debt on the callback proxy" : "Pay the watcher's debt on the system contract",
    button: "Cover the debt",
    who: "anyone",
    consequence: `Pays the whole debt from the ${contract}'s own balance. It sends no money of yours. If the balance is too small, nothing is paid.`,
    danger: "plain",
    argsText: ["no arguments"],
    effect: "Debt: whatever is owed, to zero",
    async readBack(c, block) {
      const d = (await c.readContract({ address: debtAt as Address, abi: payableAbi, functionName: "debt", args: [target], blockNumber: block })) as bigint;
      return { text: `The debt is now ${d === 0n ? "zero" : d.toString() + " wei"}, ${blockText(block)}.`, matches: d === 0n };
    },
  };
}

export function acceptOwnershipAction(pair: ResolvedPair, contract: "vault" | "watcher"): ActionDef {
  const vault = contract === "vault";
  return {
    id: `acceptOwnership:${contract}`,
    contract,
    chain: vault ? "base" : "lasna",
    address: vault ? pair.vault : pair.watcher,
    abi: (vault ? vaultAbi : watcherAbi) as unknown as Abi,
    fn: "acceptOwnership",
    args: [],
    title: `Accept ownership of the ${contract}`,
    button: `Accept ownership of the ${contract}`,
    who: "pendingOwner",
    consequence: `You become the ${contract}'s owner and the previous owner loses control of it. The ${vault ? "watcher" : "vault"} has its own owner and is not affected.`,
    danger: "checkbox",
    argsText: ["no arguments (the sender is the account that was offered ownership)"],
    effect: "Owner: the previous owner to you",
    async readBack(c, block, account) {
      const owner = (vault
        ? await c.readContract({ address: pair.vault, abi: vaultAbi, functionName: "owner", blockNumber: block })
        : await c.readContract({ address: pair.watcher, abi: watcherAbi, functionName: "OWNER", blockNumber: block })) as Address;
      const yes = owner.toLowerCase() === account.toLowerCase();
      return { text: `The ${contract}'s owner is now ${owner.slice(0, 6)}...${owner.slice(-4)}${yes ? ", you" : ""}, ${blockText(block)}.`, matches: yes };
    },
  };
}
