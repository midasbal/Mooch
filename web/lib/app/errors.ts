// Decoded reverts (APP-plan 3.10 step 3). A revert is decoded by custom-error NAME from the generated ABIs and mapped to a sentence.
// An error this file does not know shows its selector and raw data, never a guess. scripts/check-facts.mjs checks that every error in
// either ABI has a sentence here. No imports beyond viem's error classes, so plain Node can load the sentence table.
type Args = readonly unknown[] | undefined;
const a = (x: Args, i: number) => (x && x[i] !== undefined ? String(x[i]) : "?");
const short = (v: unknown) => (typeof v === "string" && v.startsWith("0x") && v.length > 12 ? `${v.slice(0, 6)}...${v.slice(-4)}` : String(v));

export const ERROR_SENTENCES: Record<string, (args: Args) => string> = {
  // vault and watcher
  NotOwner: () => "Only the owner can do this.",
  NotPendingOwner: () => "Only the account that was offered ownership can accept it.",
  ZeroAddress: () => "An address was empty (the zero address).",
  TransferFailed: () => "A transfer of funds did not go through.",
  InsufficientFunds: (x) => `Not enough funds: ${a(x, 0)} is required and ${a(x, 1)} is available.`,
  NotAuthorized: (x) => `The sender ${short(a(x, 0))} is not the authorised provider ${short(a(x, 1))}.`,
  // vault
  BelowMinimumOut: (x) => `The swap would return ${a(x, 0)}, below its minimum of ${a(x, 1)}.`,
  CallbackNotAuthorized: (x) => `The callback came from ${short(a(x, 0))}, and the vault accepts only ${short(a(x, 1))}.`,
  DecimalsMismatch: (x) => `The two tokens have different decimals (${a(x, 0)} here, ${a(x, 1)} on the leader's chain).`,
  DecimalsUnavailable: (x) => `The token ${short(a(x, 0))} did not report its decimals.`,
  InvalidBase: () => "That is not a valid base asset (for example, it is already used as a token).",
  InvalidLimits: () => "One of the limits is outside what the contract allows.",
  InvalidToken: () => "That is not a valid token (for example, it is already a base asset).",
  NotPoolManager: () => "Only the PoolManager can call this.",
  NotSelf: () => "Only the vault itself can call this.",
  OutsideContainment: () => "The pool or the slippage is outside the contract's containment rules.",
  PoolNotInitialized: () => "That pool does not exist yet. It has to be initialized first.",
  TooManyBases: () => "A vault can have at most four base assets.",
  UnknownBase: () => "That base asset is not configured on this vault.",
  // watcher
  AlreadyWatched: () => "That token is already watched.",
  EmptyTokenList: () => "The watcher must watch at least one token.",
  GasLimitTooHigh: () => "The callback gas request is above the contract's limit.",
  GasLimitTooLow: () => "The callback gas request is below the contract's minimum.",
  InsufficientReserve: () => "The reserve does not hold enough for that.",
  InvalidThresholds: () => "The critical mark cannot be above the low mark.",
  NotWatched: () => "That token is not watched.",
  Retired: () => "The watcher is retired. That is permanent, and it can do nothing more.",
  VaultAlreadySet: () => "This watcher is already bound to a vault. That can be done once.",
  VaultHasNoCode: () => "There is no contract at the vault address on this chain.",
  WithdrawFailed: () => "The withdrawal did not go through.",
};

export interface DecodedError {
  /** the custom error's name, when it is one the ABI knows */
  name?: string;
  /** the sentence to show */
  text: string;
  /** the selector and data, always kept: nothing is hidden behind the sentence */
  raw?: string;
  /** the revert reason string of a plain `require`, if that is what it was */
  reason?: string;
}

interface Walkable {
  walk?: (f?: (e: unknown) => boolean) => unknown;
  shortMessage?: string;
  message?: string;
  code?: number;
  name?: string;
}

/** Decodes whatever a failed simulation or send threw. */
export function decodeError(err: unknown): DecodedError {
  const e = err as Walkable;
  const hit = e?.walk?.((x) => (x as Walkable)?.name === "ContractFunctionRevertedError") as
    | { data?: { errorName?: string; args?: Args }; reason?: string; raw?: string; signature?: string }
    | undefined;
  if (hit) {
    const name = hit.data?.errorName;
    if (name && ERROR_SENTENCES[name]) return { name, text: ERROR_SENTENCES[name](hit.data?.args), raw: hit.raw };
    if (name === "Error" || (!name && hit.reason)) return { name: "Error", text: `The contract refused: ${hit.reason ?? "no reason given"}.`, reason: hit.reason, raw: hit.raw };
    if (name) return { name, text: `The contract reverted with ${name}, which this app has no sentence for.`, raw: hit.raw };
    const sel = hit.raw ? hit.raw.slice(0, 10) : hit.signature;
    return { text: `The contract reverted with an error this app does not know${sel ? ` (selector ${sel})` : ""}. Nothing was sent.`, raw: hit.raw };
  }
  const zero = e?.walk?.((x) => (x as Walkable)?.name === "ContractFunctionZeroDataError");
  if (zero) return { text: "The call returned nothing: there may be no contract of this kind at that address, or on this chain." };
  return { text: e?.shortMessage ?? e?.message?.split("\n")[0] ?? "The request failed." };
}

export function isRejection(err: unknown): boolean {
  const x = err as { code?: number; name?: string; cause?: { code?: number; name?: string }; walk?: Walkable["walk"] } | null;
  if (!x) return false;
  if (x.code === 4001 || x.cause?.code === 4001 || x.name === "UserRejectedRequestError") return true;
  return !!x.walk?.((y) => (y as Walkable)?.code === 4001 || (y as Walkable)?.name === "UserRejectedRequestError");
}

/**
 * Error 4100: "The requested method and/or account has not been authorized by the user." The wallet no longer lets this site use the
 * account, typically because a connection the app remembered was revoked or never carried over. Reconnecting (eth_requestAccounts) fixes it.
 */
export function isUnauthorized(err: unknown): boolean {
  const x = err as { code?: number; name?: string; message?: string; cause?: { code?: number; name?: string }; walk?: Walkable["walk"] } | null;
  if (!x) return false;
  const hit = (y?: { code?: number; name?: string; message?: string }) => y?.code === 4100 || y?.name === "UnauthorizedProviderError" || /has not been authorized by the user/i.test(y?.message ?? "");
  if (hit(x) || hit(x.cause)) return true;
  return !!x.walk?.((y) => hit(y as { code?: number; name?: string; message?: string }));
}
