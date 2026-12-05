"use client";

import type { ReactNode } from "react";
import { ErrorState, Skeleton } from "@/components/ui/Kit";
import { endpoints } from "@/lib/app/clients";
import { usePair } from "@/lib/app/hooks";
import type { Resolution, ResolvedPair } from "@/lib/app/pairs";
import { shortAddr } from "@/lib/css";

export function DemoLink({ children = "Open the demo pair" }: { children?: string }) {
  return (
    <a className="btn btn-ghost" href="/app/">
      {children}
    </a>
  );
}

/** A vault address that cannot be followed: each case says what was checked and what to do. */
export function Refusal({ r }: { r: Exclude<Resolution, { state: "ok" }> }) {
  switch (r.state) {
    case "invalid":
      return (
        <ErrorState title="That is not an address" meta={r.input} actions={<DemoLink />}>
          A vault address is 42 characters: 0x followed by 40 letters and digits. Nothing was read.
        </ErrorState>
      );
    case "not-vault":
      return (
        <ErrorState title="This address is not a Mooch vault on Base Sepolia" meta={r.vault} actions={<DemoLink />}>
          Base Sepolia answered, and nothing at this address reports a watcher or a leader. It may be a different kind of contract, an address on another chain, or a vault that was never deployed. Nothing was read beyond that.
        </ErrorState>
      );
    case "no-watcher":
      return (
        <ErrorState title="The watcher this vault names does not answer like a watcher" meta={`vault ${r.vault}, watcher ${r.watcher}`} actions={<DemoLink />}>
          The vault points at a watcher on Reactive Lasna, but that address has no vault() to read. The pair is not shown, because it cannot be checked both ways.
        </ErrorState>
      );
    case "not-bound":
      return (
        <ErrorState title="The vault and its watcher do not point at each other" meta={`the watcher is bound to ${r.boundTo}`} actions={<DemoLink />}>
          The vault accepts callbacks from {shortAddr(r.watcher)}, but that watcher reports a different vault. A pair is only shown when both sides agree.
        </ErrorState>
      );
  }
}


/**
 * Resolves the pair from ?vault= and shows what is needed while that is not done: a skeleton, the error, or the refusal (an address that
 * is not a vault, a watcher that does not point back). Calls `children` with the pair once it is accepted.
 */
export function PairGate({ children }: { children: (pair: ResolvedPair) => ReactNode }) {
  const q = usePair();
  const r = q.resolution;
  if (q.isError)
    return (
      <ErrorState
        title="Could not check this vault"
        meta={endpoints("base").map((e) => e.host).join(", ")}
        actions={
          <>
            <button type="button" className="btn btn-ghost" onClick={() => q.refetch()}>
              Try again
            </button>
            <DemoLink />
          </>
        }
      >
        Base Sepolia or Reactive Lasna did not answer while checking that the vault and its watcher point at each other. Nothing was read, and nothing was sent.
      </ErrorState>
    );
  if (!r) return <Skeleton h={220} r={14} />;
  if (r.state !== "ok") return <Refusal r={r as Exclude<Resolution, { state: "ok" }>} />;
  return <>{children(r.pair)}</>;
}
