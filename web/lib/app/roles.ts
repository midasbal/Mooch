// Who the connected wallet is, relative to the pair (APP-plan 1.3), and whether an action may be sent now (3.10 step 1: connected, right
// chain, right role). Pure functions of the wallet state and the owners read from the chain.
import type { Address } from "viem";
import { CHAINS } from "../deployments.ts";
import type { WalletState } from "../wallet/store.ts";
import type { ActionDef } from "./actions.ts";

const same = (a?: string, b?: string) => !!a && !!b && a.toLowerCase() === b.toLowerCase();
const ZERO = "0x0000000000000000000000000000000000000000";
export const isSet = (a?: string) => !!a && a.toLowerCase() !== ZERO;
export const shortAddress = (a?: string) => (a ? `${a.slice(0, 6)}...${a.slice(-4)}` : "unknown");

export type Role = "owner" | "pending" | "none" | "unknown";
export function roleOf(account: string | undefined, owner?: string, pending?: string): Role {
  if (!account) return "none";
  if (owner === undefined) return "unknown";
  if (same(account, owner)) return "owner";
  if (isSet(pending) && same(account, pending)) return "pending";
  return "none";
}

export interface Owners {
  owner?: Address;
  pending?: Address;
}

export type Gate =
  | { state: "ok" }
  | { state: "connect" }
  | { state: "wrong-chain"; wantChain: "base" | "lasna"; haveChainId?: number }
  | { state: "blocked"; text: string };

export function gateFor(action: ActionDef, wallet: Pick<WalletState, "status" | "address" | "chainId">, owners: Owners): Gate {
  if (wallet.status !== "connected" || !wallet.address) return { state: "connect" };
  const chain = action.chain as "base" | "lasna";
  if (wallet.chainId !== CHAINS[chain].id) return { state: "wrong-chain", wantChain: chain, haveChainId: wallet.chainId };
  if (action.who === "owner") {
    if (owners.owner === undefined) return { state: "blocked", text: "The owner could not be read, so this cannot be checked right now." };
    return same(wallet.address, owners.owner) ? { state: "ok" } : { state: "blocked", text: `Only the owner, ${shortAddress(owners.owner)}, can do this.` };
  }
  if (action.who === "pendingOwner") {
    if (!isSet(owners.pending)) return { state: "blocked", text: "No ownership transfer is pending, so there is nothing to accept." };
    return same(wallet.address, owners.pending) ? { state: "ok" } : { state: "blocked", text: `Only the account that was offered ownership, ${shortAddress(owners.pending)}, can accept it.` };
  }
  return { state: "ok" };
}

/** The account whose permission a dry run simulates: the one that would be allowed to send the action. */
export function dryRunAs(action: ActionDef, owners: Owners, wallet: Pick<WalletState, "address">): { account?: Address; label: string; why?: string } {
  if (action.who === "owner") {
    return owners.owner ? { account: owners.owner, label: `as the owner (${shortAddress(owners.owner)})` } : { label: "", why: "The owner could not be read." };
  }
  if (action.who === "pendingOwner") {
    return isSet(owners.pending) ? { account: owners.pending, label: `as the account offered ownership (${shortAddress(owners.pending)})` } : { label: "", why: "No ownership transfer is pending, so there is nothing to simulate." };
  }
  // a transfer of the visitor's own funds is simulated from their own account, or not at all
  if (action.kind === "value" || action.kind === "create" || action.id.startsWith("fundToken:")) {
    return wallet.address ? { account: wallet.address, label: `as your account (${shortAddress(wallet.address)})` } : { label: "", why: "A transfer is simulated from your own account, so connect a wallet to dry-run it." };
  }
  const who = wallet.address ?? ("0x000000000000000000000000000000000000dEaD" as Address);
  return { account: who, label: wallet.address ? `as your account (${shortAddress(wallet.address)})` : "as an account with no role (anyone may call this)" };
}
