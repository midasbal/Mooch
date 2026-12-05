// Plain-language wording for every SkipReason, in the order of the enums in src/MoochVault.sol and src/MoochWatcher.sol
// (lib/abi/skipReasons.ts is generated from them). The two Records are typed on the generated names, so a reason added to the
// contract fails the type check here, and scripts/check-facts.mjs fails the build too. No imports beyond that generated file:
// this file is loaded by plain Node as well.
//
// A tone is a shape, never a colour alone (APP-plan 8.3):
//   asSet      a ring: the vault did what the owner configured
//   market     a muted ring: conditions, not a fault (the README says CapacityExceeded and MarketUnfillable are not malfunctions)
//   attention  a triangle: the owner should look
//   fault      a square: something is wrong

import type { VaultSkipReason, WatcherSkipReason } from "./abi/skipReasons.ts";
import { VAULT_SKIP_REASONS, WATCHER_SKIP_REASONS } from "./abi/skipReasons.ts";

export type Tone = "asSet" | "market" | "attention" | "fault";

export interface Reason {
  /** a short noun phrase for a tag or a table cell */
  label: string;
  /** the sentence */
  text: string;
  tone: Tone;
}

export const VAULT_REASONS: Record<VaultSkipReason, Reason> = {
  Duplicate: { label: "Already handled", text: "Already handled. This leader transaction was processed before.", tone: "asSet" },
  Disabled: { label: "Mirroring off", text: "Mirroring is switched off.", tone: "asSet" },
  WrongLeader: { label: "Wrong leader", text: "The callback names a different leader than this vault follows.", tone: "fault" },
  InvalidPayload: { label: "Empty fill", text: "The fill had a zero amount.", tone: "fault" },
  NotBasePair: { label: "Not a base pair", text: "Not a swap of a base asset for a token.", tone: "asSet" },
  UnsupportedToken: { label: "Not on your list", text: "The token, or its pool against this base, is not on your list.", tone: "asSet" },
  InsufficientFunds: { label: "No funds", text: "The vault holds none of the base asset.", tone: "attention" },
  InsufficientInventory: { label: "Nothing to sell", text: "A sale, but nothing was bought by mirroring against this base.", tone: "asSet" },
  ZeroSize: { label: "Rounds to nothing", text: "The trade rounds to nothing.", tone: "market" },
  GuardTripped: {
    label: "Price guard",
    text: "The price guard stopped it: a buy would return less than its minimum, or not even part of an exit fits.",
    tone: "market",
  },
  SwapFailed: { label: "Swap failed", text: "The swap reverted (for example, no liquidity).", tone: "fault" },
  ExposureExceeded: { label: "Exposure limit", text: "The maximum open exposure is reached.", tone: "asSet" },
  TokenCapExceeded: { label: "Token cap", text: "This token's cap is reached.", tone: "asSet" },
  WindowCapExceeded: { label: "Window cap", text: "The buying window's cap is used up.", tone: "asSet" },
  BreakerTripped: {
    label: "Breaker latched",
    text: "The failure breaker is latched. Buys are halted until you resume them.",
    tone: "attention",
  },
  BelowMinBuy: { label: "Below minimum", text: "Smaller than your minimum buy.", tone: "asSet" },
  DrawdownTripped: {
    label: "Drawdown halt",
    text: "The drawdown halt is latched. Buys are halted until you resume them.",
    tone: "attention",
  },
  CapacityExceeded: { label: "Out of gas room", text: "Not enough gas for this swap. Not a malfunction.", tone: "market" },
  MarketUnfillable: { label: "Pool cannot fill", text: "The pool cannot fill it right now. Not a malfunction.", tone: "market" },
  RatioOutOfBand: {
    label: "Outside price band",
    text: "The leader's price is outside the band around this pool's price.",
    tone: "attention",
  },
  ExitOnly: { label: "Exit-only", text: "A buy was not followed because exit-only mode is on.", tone: "asSet" },
};

export const WATCHER_REASONS: Record<WatcherSkipReason, Reason> = {
  Paused: {
    label: "Watcher paused",
    text: "The watcher was paused, so no callback was requested. It is never replayed.",
    tone: "attention",
  },
  Ambiguous: {
    label: "Not one clean pair",
    text: "The leader's legs in this transaction are not one clean pair. Nothing was mirrored.",
    tone: "market",
  },
};

/** An unknown number is reported as it is, never guessed. */
function unknown(side: string, n: number): Reason {
  return { label: `Reason ${n}`, text: `The ${side} reported reason ${n}, which this app does not know. It is shown as the contract sent it.`, tone: "attention" };
}

/** The reason for the uint8 an event carries (the position in the enum). */
export function vaultReason(n: number): Reason {
  const name = VAULT_SKIP_REASONS[n];
  return name ? VAULT_REASONS[name] : unknown("vault", n);
}
export function watcherReason(n: number): Reason {
  const name = WATCHER_SKIP_REASONS[n];
  return name ? WATCHER_REASONS[name] : unknown("watcher", n);
}
