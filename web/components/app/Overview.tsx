"use client";

import { useMemo } from "react";
import type { Address } from "viem";
import { Banner, EmptyState, ErrorState, Panel, Skeleton, StatStrip, TileSkeleton } from "@/components/ui/Kit";
import { StatePill } from "@/components/ui/StatePill";
import { endpoints } from "@/lib/app/clients";
import { useSourceHealth } from "@/lib/app/health";
import { appHref, useBases, useLatestOutcomes, useLeaderChain, usePair, useTokens, useVault, useVaultParam, useWatcher } from "@/lib/app/hooks";
import { BASE_MS } from "@/lib/app/poll";
import type { Resolution } from "@/lib/app/pairs";
import { shortAddr } from "@/lib/css";
import { PageHeader, type HeaderLine } from "./PageHeader";
import { BasePanel, Blind, Chains, NeedsAttention, Tiles, Unanswered, type Data } from "./OverviewParts";
import styles from "./overview.module.css";

const LINES: HeaderLine[] = [{ before: "Following ", mark: "one wallet", after: "," }, "on Base."];

function DemoLink({ children = "Open the demo pair" }: { children?: string }) {
  return (
    <a className="btn btn-ghost" href="/app/">
      {children}
    </a>
  );
}

/** A vault address that cannot be followed: each case says what was checked and what to do. */
function Refusal({ r }: { r: Exclude<Resolution, { state: "ok" }> }) {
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

function AllDown({ d }: { d: Pick<Data, "vault" | "watcher" | "leader"> }) {
  const names = [
    { id: "unichain" as const, q: d.leader },
    { id: "lasna" as const, q: d.watcher },
    { id: "base" as const, q: d.vault },
  ];
  return (
    <ErrorState
      title="No chain is answering"
      actions={
        <button type="button" className="btn btn-ghost" onClick={() => names.forEach((n) => n.q.refetch())}>
          Retry all
        </button>
      }
    >
      Every public endpoint failed on its last attempt, so no live number can be shown. Your funds are not affected: this page only reads.
      <br />
      {names.map((n) => (
        <span key={n.id} style={{ display: "block", marginTop: 6 }}>
          <Unanswered source={n.id} />
        </span>
      ))}
    </ErrorState>
  );
}

function BodySkeleton() {
  return (
    <div className={styles.body} aria-busy="true" aria-label="Loading">
      <StatStrip label="Loading the vault">
        <TileSkeleton label="Mirroring" />
        <TileSkeleton label="Watcher reserve" />
        <TileSkeleton label="Vault ETH" />
        <TileSkeleton label="Last trade" />
      </StatStrip>
      <Skeleton h={120} r={14} />
      <Skeleton h={240} r={14} />
    </div>
  );
}

export function Overview() {
  const vaultParam = useVaultParam();
  const pairQ = usePair();
  const resolution = pairQ.resolution;
  const pair = resolution?.state === "ok" ? resolution.pair : undefined;

  const basesQ = useBases(pair);
  const vaultQ = useVault(pair, basesQ.bases);
  const watcherQ = useWatcher(pair);
  const leaderQ = useLeaderChain(pair);
  const outcomesQ = useLatestOutcomes(pair);

  // Mirrored events carry the vault's own token addresses; the base panels need the base token's symbol and decimals too.
  const wanted = useMemo(() => {
    const out: Address[] = [];
    const o = outcomesQ.data?.outcome;
    for (const x of [o, outcomesQ.data?.mirrored]) {
      if (x?.kind === "Mirrored") out.push(x.args.token as Address, x.args.base as Address);
    }
    for (const b of vaultQ.data?.bases ?? []) if (b.local) out.push(b.local);
    return out;
  }, [outcomesQ.data, vaultQ.data]);
  const tokensQ = useTokens(wanted);

  const readAts = [vaultQ.data?.readAt, watcherQ.data?.readAt, leaderQ.data?.readAt].filter((x): x is number => !!x);
  const readAt = readAts.length ? Math.max(...readAts) : null;
  const failing = vaultQ.isError || watcherQ.isError || leaderQ.isError;
  const baseHealth = useSourceHealth("base");

  const allDown = !!pair && [vaultQ, watcherQ, leaderQ].every((q) => q.isError && !q.data);

  return (
    <>
      <PageHeader label="the vault" lines={LINES} readAt={readAt} everyMs={BASE_MS.base} failing={failing} />

      {pairQ.isError ? (
        <div className={styles.body}>
          <ErrorState
            title="Could not check this vault"
            meta={endpoints("base").map((e) => e.host).join(", ")}
            actions={
              <>
                <button type="button" className="btn btn-ghost" onClick={() => pairQ.refetch()}>
                  Try again
                </button>
                <DemoLink />
              </>
            }
          >
            Base Sepolia or Reactive Lasna did not answer while checking that the vault and its watcher point at each other. Nothing was read, and nothing was sent.
          </ErrorState>
        </div>
      ) : !resolution ? (
        <BodySkeleton />
      ) : resolution.state !== "ok" ? (
        <div className={styles.body}>
          <Refusal r={resolution} />
        </div>
      ) : (
        <div className={styles.body}>
          {allDown && <AllDown d={{ vault: vaultQ, watcher: watcherQ, leader: leaderQ }} />}
          {basesQ.discovery && !basesQ.discovery.complete && (
            <Banner kind="info" title="Only the newest part of this vault's history was read">
              Its configuration comes from {basesQ.discovery.scanned} events, and there are more. A base configured earlier than that may be missing below.
            </Banner>
          )}
          {!allDown && (
            <StatStrip label="State of the pair">
              <Tiles
                d={{
                  pair: pair!,
                  vault: vaultQ,
                  watcher: watcherQ,
                  leader: leaderQ,
                  outcomes: outcomesQ,
                  tokens: tokensQ.data ?? {},
                }}
              />
            </StatStrip>
          )}
          {!allDown && (
            <NeedsAttention d={{ pair: pair!, vault: vaultQ, watcher: watcherQ, leader: leaderQ, outcomes: outcomesQ, tokens: tokensQ.data ?? {} }} />
          )}

          {basesQ.status === "pending" || (basesQ.status === "success" && vaultQ.isPending && !allDown) ? (
            <Skeleton h={260} r={14} />
          ) : basesQ.error ? (
            <ErrorState
              title="Could not read this vault's configuration"
              actions={
                <button type="button" className="btn btn-ghost" onClick={() => basesQ.refetch()}>
                  Try again
                </button>
              }
            >
              The vault's configuration is read from its history on Blockscout, which did not answer. The numbers above are live reads and are not affected.
            </ErrorState>
          ) : basesQ.bases && basesQ.bases.length === 0 ? (
            <Panel title="Limits in force">
              <EmptyState title="No base asset is configured">Nothing can be mirrored until the owner configures one. The vault holds no limits for a base it does not have.</EmptyState>
            </Panel>
          ) : vaultQ.data ? (
            vaultQ.data.bases.map((b) => <BasePanel key={b.remote} b={b} tokens={tokensQ.data ?? {}} />)
          ) : vaultQ.isError ? (
            <Panel title="Limits in force">
              <ErrorState title="Base Sepolia did not answer" meta={baseHealth.triedHosts.join(", ")}>
                The limits and the vault's health come from the vault itself, so they are not shown until it answers.
              </ErrorState>
            </Panel>
          ) : null}

          {!allDown && <Chains d={{ pair: pair!, vault: vaultQ, watcher: watcherQ, leader: leaderQ, outcomes: outcomesQ, tokens: tokensQ.data ?? {} }} />}
          <Blind />
          <p className={styles.note}>
            {pair!.isDemo ? "This is the demo pair the project runs on testnet. " : ""}
            Everything on this page is read; nothing here can move funds.{" "}
            {vaultParam ? <a href={appHref("/app/", null)}>Back to the demo pair</a> : null}
          </p>
        </div>
      )}
    </>
  );
}
