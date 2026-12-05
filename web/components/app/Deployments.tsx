"use client";

import { useQuery } from "@tanstack/react-query";
import { useMemo } from "react";
import type { Address } from "viem";
import { CopyButton } from "@/components/CopyButton";
import { AddressChip, HashChip } from "@/components/ui/Chips";
import { Banner, EmptyState, ErrorState, Panel, Row, Rows, Skeleton } from "@/components/ui/Kit";
import { StatePill } from "@/components/ui/StatePill";
import { codeProof, runChecks, type CodeProof } from "@/lib/app/checks";
import { fmtBlock, utcTime } from "@/lib/app/format";
import { useConfigured } from "@/lib/app/hooks-positions";
import type { ResolvedPair } from "@/lib/app/pairs";
import { CHAINS, REPO_URL, VERIFICATION, repoFile } from "@/lib/deployments";
import { DEPLOYMENT_TXS, DEPLOYER, INFRA, RETIRED, TEST_PAIR, TOKENS } from "@/lib/registry";
import { PageHeader, type HeaderLine } from "./PageHeader";
import { PairGate } from "./PairGate";
import { Unanswered } from "./OverviewParts";
import styles from "./deployments.module.css";

const LINES: HeaderLine[] = [{ before: "Check the ", mark: "contracts", after: "." }];

function Proof({ p }: { p: CodeProof }) {
  const label = p.contract === "vault" ? "The vault's code" : "The watcher's code";
  return (
    <li className={styles.check}>
      <div>
        <StatePill kind={p.status === "match" ? "ok" : p.status === "differs" ? "bad" : "warn"}>
          {label}: {p.status === "match" ? "matches this repository's build" : p.status === "differs" ? "is different code" : "no code at this address"}
        </StatePill>
        <p className={styles.rule}>
          The deployed runtime code with each immutable's bytes set to zero, hashed (keccak256), against the same hash of a clean build of src/. It proves which code runs, not that the code is free of faults.
        </p>
      </div>
      <div className={styles.value}>
        on chain {p.masked ? `${p.masked.slice(0, 14)}…${p.masked.slice(-6)}` : "none"}
        <br />
        build &nbsp;&nbsp;&nbsp;{p.expected.slice(0, 14)}…{p.expected.slice(-6)}
      </div>
    </li>
  );
}

function Commands({ pair }: { pair: ResolvedPair }) {
  const t = pair.key === "test" ? TEST_PAIR.txs : null;
  const vHash = t ? t.vault.hash : DEPLOYMENT_TXS.vaultCreation.hash;
  const wHash = t ? t.watcher.hash : DEPLOYMENT_TXS.watcherCreation.hash;
  if (pair.key === "other")
    return <p className={styles.note}>For a vault that is not in the app's registry, find its creation transaction on the explorer and use the same commands with that hash. The code proof above needs no hash.</p>;
  const vault = `forge build
LOCAL=$(jq -r .bytecode.object out/MoochVault.sol/MoochVault.json)
SENT=$(cast tx ${vHash} input --rpc-url ${CHAINS.base.rpc})
[[ "$SENT" == "$LOCAL"* ]] && echo "vault: match"`;
  const watcher = `LOCAL=$(jq -r .bytecode.object out/MoochWatcher.sol/MoochWatcher.json)
SENT=$(cast tx ${wHash} input --rpc-url ${CHAINS.lasna.rpc})
[[ "$SENT" == "$LOCAL"* ]] && echo "watcher: match"`;
  return (
    <div style={{ display: "grid", gap: 14 }}>
      {[
        { name: "The vault's creation bytecode", cmd: vault },
        { name: "The watcher's creation bytecode", cmd: watcher },
      ].map((c) => (
        <div key={c.name} className={styles.cmdRow}>
          <div className={styles.cmdHead}>
            <span>{c.name}</span>
            <CopyButton value={c.cmd} label="Copy commands" ariaLabel={`Copy the commands that check ${c.name}`} />
          </div>
          <pre className={styles.cmd}>{c.cmd}</pre>
        </div>
      ))}
      <p className={styles.note}>
        Needs <code>jq</code> and a build of this repository (the first build is slow). A clean build reproduces each deployment transaction's input byte for byte, followed by the constructor arguments.{" "}
        <a href={repoFile("README.md", "the-source-matches-the-deployed-bytecode")} target="_blank" rel="noopener noreferrer">
          README, the source matches the deployed bytecode<span className="sr"> (opens GitHub)</span>
        </a>
      </p>
    </div>
  );
}

function Body({ pair }: { pair: ResolvedPair }) {
  const cfg = useConfigured(pair);
  const key = pair.vault.toLowerCase();
  const proofs = useQuery({
    queryKey: ["code-proof", key],
    queryFn: () => Promise.all([codeProof("vault", pair.vault), codeProof("watcher", pair.watcher)]),
    staleTime: Infinity,
    retry: 0,
    refetchOnWindowFocus: false,
  });
  const ready = !!cfg.bases && !!cfg.tokens;
  const checks = useQuery({
    queryKey: ["check", key, cfg.bases?.join(","), cfg.tokens?.join(",")],
    enabled: ready,
    queryFn: () => runChecks(pair, cfg.bases as Address[], cfg.tokens as Address[]),
    staleTime: Infinity,
    retry: 0,
    refetchOnWindowFocus: false,
  });
  const reg = pair.registry;
  const created = reg?.creationBlocks;
  const ver = useMemo(() => (pair.key === "demo" ? VERIFICATION : null), [pair.key]);

  return (
    <>
      {pair.key === "test" && <Banner kind="info" title="This is the test pair">A second pair on the same leader and pools, made on 2026-12-05 to try owner actions. The demo pair is never used for that.</Banner>}
      <div className={styles.cols}>
        <Panel title="This pair" note="Where each part lives">
          <Rows>
            <Row label="Vault, on Base Sepolia (84532)"><span className={styles.who}><AddressChip address={pair.vault} chain="base" /></span></Row>
            <Row label="Watcher, on Reactive Lasna (5318007)"><span className={styles.who}><AddressChip address={pair.watcher} chain="lasna" /></span></Row>
            <Row label="Leader, on Unichain Sepolia (1301)" hint="Only where the leader trades"><span className={styles.who}><AddressChip address={pair.leader} chain="unichain" /></span></Row>
            {created && (
              <>
                <Row label="Vault created at Base block">{fmtBlock(created.vault)}</Row>
                <Row label="Watcher created at Lasna block">{fmtBlock(created.watcher)}</Row>
              </>
            )}
            {pair.key === "demo" && (
              <>
                <Row label="Vault creation transaction"><span className={styles.who}><HashChip hash={DEPLOYMENT_TXS.vaultCreation.hash} chain="base" /></span></Row>
                <Row label="Watcher creation transaction"><span className={styles.who}><HashChip hash={DEPLOYMENT_TXS.watcherCreation.hash} chain="lasna" /></span></Row>
                <Row label="Binding transaction"><span className={styles.who}><HashChip hash={DEPLOYMENT_TXS.bind.hash} chain="lasna" /></span></Row>
              </>
            )}
            {pair.key === "test" && (
              <>
                <Row label="Vault creation transaction"><span className={styles.who}><HashChip hash={TEST_PAIR.txs.vault.hash} chain="base" /></span></Row>
                <Row label="Watcher creation transaction"><span className={styles.who}><HashChip hash={TEST_PAIR.txs.watcher.hash} chain="lasna" /></span></Row>
              </>
            )}
            {pair.owner && <Row label="Deployed by"><span className={styles.who}><AddressChip address={pair.owner} chain="base" /></span></Row>}
          </Rows>
        </Panel>
        <Panel title="Around the pair" note="Shared by every pair on these chains">
          <Rows>
            <Row label="Reactive callback proxy, Base"><span className={styles.who}><AddressChip address={INFRA.callbackProxyBase.address} chain="base" /></span></Row>
            <Row label="Reactive system contract, Lasna"><span className={styles.who}><AddressChip address={INFRA.systemContractLasna.address} chain="lasna" /></span></Row>
            <Row label="Uniswap v4 PoolManager, Base"><span className={styles.who}><AddressChip address={INFRA.poolManagerBase.address} chain="base" /></span></Row>
            <Row label="Uniswap v4 PoolManager, Unichain"><span className={styles.who}><AddressChip address={INFRA.poolManagerUnichain.address} chain="unichain" /></span></Row>
            {Object.values(TOKENS).map((t) => (
              <Row key={t.symbol} label={`${t.symbol}, a mock token on ${CHAINS[t.chain].name}`}><span className={styles.who}><AddressChip address={t.address} chain={t.chain} /></span></Row>
            ))}
            {!reg && <Row label="Deployed by (the demo's deployer)"><span className={styles.who}><AddressChip address={DEPLOYER.address} chain="base" /></span></Row>}
          </Rows>
        </Panel>
      </div>

      <Panel title="Verified source" note={ver ? "As the README states it" : undefined}>
        {ver ? (
          <div style={{ display: "grid", gap: 10 }}>
            <p className={styles.note}>The Sourcify results are a partial match, not an exact one. Reactscan reports an exact match for the watcher.</p>
            <div className={styles.who} style={{ justifyContent: "flex-start", gap: 16 }}>
              <a href={ver.vault.explorer} target="_blank" rel="noopener noreferrer">Vault on {ver.vault.explorerName}<span className="sr"> (opens in a new tab)</span></a>
              <a href={ver.vault.sourcify} target="_blank" rel="noopener noreferrer">Vault on Sourcify<span className="sr"> (opens in a new tab)</span></a>
              <a href={ver.watcher.explorer} target="_blank" rel="noopener noreferrer">Watcher on {ver.watcher.explorerName}<span className="sr"> (opens in a new tab)</span></a>
              <a href={ver.watcher.sourcify} target="_blank" rel="noopener noreferrer">Watcher on Sourcify<span className="sr"> (opens in a new tab)</span></a>
            </div>
          </div>
        ) : (
          <p className={styles.note}>
            Verification of this pair's source was not done. Its code is the same build as the demo pair's, which the code proof below shows.{" "}
            <a href={`${CHAINS.base.explorer}/address/${pair.vault}?tab=contract`} target="_blank" rel="noopener noreferrer">Look at the vault on the explorer<span className="sr"> (opens in a new tab)</span></a>
          </p>
        )}
      </Panel>

      <Panel title="Prove the code" note="Read from the chains now, in your browser">
        {proofs.isPending ? (
          <Skeleton h={90} r={10} />
        ) : proofs.isError ? (
          <ErrorState title="The code could not be read" actions={<button type="button" className="btn btn-ghost" onClick={() => proofs.refetch()}>Try again</button>}>
            <Unanswered source="base" />
            <Unanswered source="lasna" />
          </ErrorState>
        ) : (
          <ul className={styles.checks}>
            {proofs.data.map((p) => (
              <Proof key={p.contract} p={p} />
            ))}
          </ul>
        )}
        <div style={{ marginTop: 18 }}>
          <Commands pair={pair} />
        </div>
      </Panel>

      <Panel
        title="Check the pair"
        note={checks.data ? `Read at ${utcTime(checks.data.at)}` : undefined}
      >
        <div style={{ display: "grid", gap: 14 }}>
          {!ready || checks.isPending ? (
            cfg.error ? (
              <ErrorState title="Could not read this vault's configuration" actions={<button type="button" className="btn btn-ghost" onClick={() => cfg.refetch()}>Try again</button>}>
                The declared bases and tokens come from the vault's history on Blockscout, which did not answer.
              </ErrorState>
            ) : (
              <div style={{ display: "grid", gap: 10 }} aria-busy="true">
                <Skeleton h={48} r={8} />
                <Skeleton h={48} r={8} />
                <Skeleton h={48} r={8} />
              </div>
            )
          ) : checks.isError ? (
            <ErrorState title="The checks could not run" actions={<button type="button" className="btn btn-ghost" onClick={() => checks.refetch()}>Try again</button>}>
              <Unanswered source="base" />
              <Unanswered source="lasna" />
            </ErrorState>
          ) : cfg.bases?.length === 0 ? (
            <EmptyState title="No base asset is configured">There is nothing to check beyond the binding until the owner configures one.</EmptyState>
          ) : (
            <ul className={styles.checks}>
              {checks.data.lines.map((l) => (
                <li key={l.id} className={styles.check}>
                  <div>
                    <StatePill kind={l.kind}>{l.title}</StatePill>
                    <p className={styles.rule}>{l.rule}</p>
                  </div>
                  <div className={styles.value}>{l.value}</div>
                </li>
              ))}
            </ul>
          )}
          <div>
            <button type="button" className="btn btn-ghost" onClick={() => void checks.refetch()} disabled={!ready || checks.isFetching}>
              {checks.isFetching ? "Checking…" : "Check again"}
            </button>
          </div>
          <p className={styles.note}>
            This is a read-only port of the parts of the deploy script's <code>check()</code> that can be read in a browser. A green list is not a verdict that the pair is safe. <b>It does not check</b> the bands, the on and off switches, the vault's ETH and its warning, the watcher's warnings, the bytecode (the code proof above does that) or whether a pool is deep enough to exit. The deploy script's own <code>check()</code> remains the reference:{" "}
            <a href={repoFile("README.md", "check")} target="_blank" rel="noopener noreferrer">README<span className="sr"> (opens GitHub)</span></a>.
          </p>
        </div>
      </Panel>

      <Panel title="The retired first pair" note="Emptied and retired on 2026-12-01. Shown so nobody sends funds there.">
        <Rows>
          <Row label="Old vault, Base (emptied)"><span className={styles.who}><AddressChip address={RETIRED.vault} chain="base" /></span></Row>
          <Row label="Old watcher, Lasna (retired, permanent)"><span className={styles.who}><AddressChip address={RETIRED.watcher} chain="lasna" /></span></Row>
        </Rows>
        <p className={styles.note} style={{ marginTop: 10 }}>
          Docs and the evidence behind these records are in the <a href={REPO_URL} target="_blank" rel="noopener noreferrer">repository<span className="sr"> (opens GitHub)</span></a>.
        </p>
      </Panel>
    </>
  );
}

export function Deployments() {
  return (
    <>
      <PageHeader label="the contracts" lines={LINES} />
      <div className={styles.body}>
        <PairGate>{(pair) => <Body pair={pair} />}</PairGate>
      </div>
    </>
  );
}
