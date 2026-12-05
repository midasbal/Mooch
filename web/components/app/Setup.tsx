"use client";

import { useQuery } from "@tanstack/react-query";
import { useEffect, useMemo, useState, type ReactNode } from "react";
import { AddressChip } from "@/components/ui/Chips";
import { Banner, Panel, Row, Rows } from "@/components/ui/Kit";
import { StatePill } from "@/components/ui/StatePill";
import { ActionCard } from "@/components/wallet/ActionCard";
import { FormGrid, TextField } from "@/components/wallet/Fields";
import { setEnabledAction, type ActionDef } from "@/lib/app/actions";
import { configureTokenAction, fundValueAction, setEthWarningAction, setThresholdsAction, setVaultAction } from "@/lib/app/actions-owner";
import { amount } from "@/lib/app/format";
import { parseAddress } from "./forms.shared";
import { validatePool, parseAmount } from "@/lib/app/validate";
import { DEFAULT_LIMITS, loadNote, pairFrom, readMarket, readStatus, runProofs, saveNote, vaultDeployAction, watcherDeployAction, type Market, type Note, type Proof } from "@/lib/app/setup";
import { DEMO_PAIR, POOLS } from "@/lib/registry";
import { useWallet } from "@/lib/wallet/store";
import type { Address } from "viem";
import { PageHeader, type HeaderLine } from "./PageHeader";
import styles from "./setup.module.css";

const LINES: HeaderLine[] = ["Set up your own ", { before: "", mark: "pair", after: "." }];
const short = (a?: string) => (a ? `${a.slice(0, 6)}...${a.slice(-4)}` : "");
const same = (a?: string, b?: string) => !!a && !!b && a.toLowerCase() === b.toLowerCase();

function Step({ n, title, state, children }: { n: number; title: string; state: "done" | "now" | "later"; children?: ReactNode }) {
  return (
    <section className={styles.step} data-state={state} aria-labelledby={`step-${n}`}>
      <div className={styles.stepHead}>
        <span className={styles.num} aria-hidden>
          {state === "done" ? "✓" : n}
        </span>
        <h3 id={`step-${n}`}>{title}</h3>
        {state === "done" ? <StatePill kind="ok">Done</StatePill> : state === "later" ? <StatePill kind="info" quiet>Waiting for the step before</StatePill> : <StatePill kind="warn">Next</StatePill>}
      </div>
      {state !== "later" && <div className={styles.stepBody}>{children}</div>}
    </section>
  );
}

function ProofPanel({ proofs, loading }: { proofs?: Proof[]; loading: boolean }) {
  return (
    <Panel title="The code this page deploys" note="Checked in your browser before any deploy button turns on. It is not an audit.">
      <p className={styles.p}>
        This page carries the creation code of the vault and the watcher, built from the published source (solc 0.8.30, optimizer 200 runs, via IR). Your browser reads the transaction that deployed the demo contracts and checks that its input starts with exactly this code. The demo contracts are the ones Sourcify matches to the source, so a match means: the code you deploy is the code of the demo. The vault and watcher have been reviewed internally, not by an outside auditor.
      </p>
      {loading && <p className={styles.p}>Reading the demo deployment transactions…</p>}
      <Rows>
        {proofs?.map((p) => (
          <Row key={p.contract} label={`${p.contract === "vault" ? "Vault" : "Watcher"} creation code`}>
            <span className={styles.proofLine}>
              {p.state === "match" ? <StatePill kind="ok">Matches the demo</StatePill> : p.state === "differs" ? <StatePill kind="bad">Differs from the demo</StatePill> : <StatePill kind="warn">Could not be checked</StatePill>}
              <span className="small">
                {p.bytes.toLocaleString("en-US")} bytes, keccak256 <span className={styles.mono}>{p.hash}</span>
              </span>
              <span className="small">{p.detail}</span>
            </span>
          </Row>
        ))}
      </Rows>
      <details className={styles.how}>
        <summary>Reproduce this yourself</summary>
        <pre className={styles.cmd}>{`forge build   # solc 0.8.30, optimizer 200 runs, via_ir, cancun, bytecode_hash = "none"
jq -r .bytecode.object out/MoochVault.sol/MoochVault.json | tr -d '\\n' | cast keccak
cast tx 0x7e3bd9a284d62cc5fadb9a41b8c0890def264affe08330ce3bbfdb3afd77f50a input --rpc-url https://sepolia.base.org   # starts with the same bytes`}</pre>
      </details>
    </Panel>
  );
}

export function Setup() {
  const w = useWallet();
  const [note, setNote] = useState<Note>({});
  const [loaded, setLoaded] = useState(false);
  useEffect(() => {
    setNote(loadNote());
    setLoaded(true);
  }, []);
  const patch = (p: Partial<Note>) =>
    setNote((n) => {
      const next = { ...n, ...p };
      saveNote(next);
      return next;
    });

  const proofQ = useQuery({ queryKey: ["setup-proof"], queryFn: runProofs, staleTime: Infinity, retry: 1 });
  const proven = proofQ.data?.length === 2 && proofQ.data.every((p) => p.state === "match");

  // ---- step 0: the market
  const leader = parseAddress(note.leader ?? "");
  const rb = parseAddress(note.remoteBase ?? "");
  const rt = parseAddress(note.remoteToken ?? "");
  const lb = parseAddress(note.localBase ?? "");
  const lt = parseAddress(note.localToken ?? "");
  const pool = validatePool(note.fee ?? "", note.tickSpacing ?? "");
  const addrs = [leader, rb, rt, lb, lt];
  const addrOk = addrs.every((a) => a && "value" in a);
  const poolOk = "value" in pool;
  const market = useQuery({
    queryKey: ["setup-market", note.leader, note.remoteBase, note.remoteToken, note.localBase, note.localToken, note.fee, note.tickSpacing],
    enabled: addrOk && poolOk,
    staleTime: 20_000,
    queryFn: () => readMarket({ leader: (leader as { value: Address }).value, remoteBase: (rb as { value: Address }).value, remoteToken: (rt as { value: Address }).value, localBase: (lb as { value: Address }).value, localToken: (lt as { value: Address }).value, fee: (pool as { value: { fee: number } }).value.fee, tickSpacing: (pool as { value: { tickSpacing: number } }).value.tickSpacing }),
  });
  const m = market.data;
  const decimalsMatch = !!m?.remoteBase && !!m.localBase && !!m.remoteToken && !!m.localToken && m.remoteBase.decimals === m.localBase.decimals && m.remoteToken.decimals === m.localToken.decimals;
  const marketOk = !!m && m.leaderIsAccount === true && !!m.remoteBase && !!m.remoteToken && !!m.localBase && !!m.localToken && decimalsMatch && m.poolInitialized === true;
  const mk: Market | null = marketOk && m && addrOk && poolOk
    ? { leader: (leader as { value: Address }).value, remoteBase: (rb as { value: Address }).value, remoteToken: (rt as { value: Address }).value, localBase: (lb as { value: Address }).value, localToken: (lt as { value: Address }).value, baseDecimals: m.localBase!.decimals, tokenDecimals: m.localToken!.decimals, fee: (pool as { value: { fee: number } }).value.fee, tickSpacing: (pool as { value: { tickSpacing: number } }).value.tickSpacing }
    : null;

  // ---- what is done, from the chain
  const watcherAddr = parseAddress(note.watcher ?? "");
  const vaultAddr = parseAddress(note.vault ?? "");
  const statusQ = useQuery({
    queryKey: ["setup-status", note.watcher, note.vault, note.remoteBase, note.remoteToken],
    enabled: loaded && (!!watcherAddr && "value" in watcherAddr || !!vaultAddr && "value" in vaultAddr),
    refetchInterval: 6000,
    queryFn: () =>
      readStatus({
        watcher: watcherAddr && "value" in watcherAddr ? watcherAddr.value : undefined,
        vault: vaultAddr && "value" in vaultAddr ? vaultAddr.value : undefined,
        remoteBase: rb && "value" in rb ? rb.value : undefined,
        remoteToken: rt && "value" in rt ? rt.value : undefined,
      }),
  });
  const st = statusQ.data;
  const refetch = () => void statusQ.refetch();

  const [reserveS, setReserveS] = useState("4");
  const reserve = parseAmount(reserveS, 18, "lREACT");
  const [watcherAct, setWatcherAct] = useState<ActionDef | null>(null);
  const [vaultAct, setVaultAct] = useState<ActionDef | null>(null);
  const account = w.address as Address | undefined;
  const mkKey = mk ? JSON.stringify(mk) : "";
  useEffect(() => {
    let live = true;
    if (!mk || !account || !("value" in reserve) || !proven) return setWatcherAct(null);
    void watcherDeployAction(mk, account, reserve.value, (a) => {
      patch({ watcher: a });
      setTimeout(refetch, 1500);
    }).then((a) => live && setWatcherAct(a));
    return () => {
      live = false;
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [mkKey, account, "value" in reserve ? reserve.value.toString() : "", proven]);
  const watcherValid = !!watcherAddr && "value" in watcherAddr && st?.watcherExists;
  useEffect(() => {
    let live = true;
    if (!mk || !account || !watcherValid || !proven) return setVaultAct(null);
    void vaultDeployAction(mk, account, (watcherAddr as { value: Address }).value, DEFAULT_LIMITS, (a) => {
      patch({ vault: a });
      setTimeout(refetch, 1500);
    }).then((a) => live && setVaultAct(a));
    return () => {
      live = false;
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [mkKey, account, watcherValid, note.watcher, proven]);

  const pair = useMemo(
    () => (watcherAddr && "value" in watcherAddr && vaultAddr && "value" in vaultAddr && leader && "value" in leader && rb && "value" in rb ? pairFrom("Your pair", watcherAddr.value, vaultAddr.value, leader.value, st?.vaultOwner, rb.value) : null),
    [watcherAddr, vaultAddr, leader, rb, st?.vaultOwner],
  );

  // step completion
  const d0 = marketOk;
  const d1 = !!st?.watcherExists;
  const d2 = !!st?.vaultExists;
  const d3 = !!st?.tokenConfigured;
  const d4 = !!st?.bound;
  const d5 = !!st && (st.lowMark ?? 0n) > 0n && (st.ethLow ?? 0n) > 0n && (st.vaultBalance ?? 0n) > (st.ethLow ?? 0n);
  const d6 = !!st?.enabled;
  const done = [d0, d1, d2, d3, d4, d5, d6];
  const cur = done.findIndex((x) => !x);
  const stateOf = (i: number): "done" | "now" | "later" => (done[i] ? "done" : i === cur ? "now" : "later");

  // the forms for the later steps
  const [lowS, setLowS] = useState("0.5");
  const [critS, setCritS] = useState("0.2");
  const [ethS, setEthS] = useState("0.0005");
  const [fundS, setFundS] = useState("0.003");
  const [topS, setTopS] = useState("1");
  const thr = parseAmount(lowS, 18, "lREACT");
  const crit = parseAmount(critS, 18, "lREACT");
  const eth = parseAmount(ethS, 18, "ETH");
  const fund = parseAmount(fundS, 18, "ETH");
  const top = parseAmount(topS, 18, "lREACT");
  const ok = <T,>(x: { value: T } | { error: string }): x is { value: T } => "value" in x;
  const bind = (a: ActionDef | null) => a;
  const wOwners = { owner: st?.watcherOwner };
  const vOwners = { owner: st?.vaultOwner };
  const tokenSym = m?.localToken?.symbol ?? "the token";
  const baseSym = m?.localBase?.symbol ?? "the base";

  const [resW, setResW] = useState("");
  const [resV, setResV] = useState("");
  const fillDemo = () =>
    patch({
      leader: DEMO_PAIR.leader,
      remoteBase: DEMO_PAIR.base.remote.address,
      remoteToken: DEMO_PAIR.tokens[0].remote.address,
      localBase: DEMO_PAIR.base.local.address,
      localToken: DEMO_PAIR.tokens[0].local.address,
      fee: String(POOLS.vaultPool.fee),
      tickSpacing: String(POOLS.vaultPool.tickSpacing),
    });
  const start = () => {
    saveNote({});
    setNote({});
  };

  const line = (label: string, ok: boolean | null, yes: string, no: string) => (
    <li>
      {ok === null ? <StatePill kind="info" quiet>Reading…</StatePill> : ok ? <StatePill kind="ok">{yes}</StatePill> : <StatePill kind="bad">{no}</StatePill>}
      <span className="small">{label}</span>
    </li>
  );

  return (
    <>
      <PageHeader label="setup" lines={LINES} neutralPair />
      <div className={styles.body}>
        <Banner kind="warn" title="Testnet only, and some steps cannot be undone">
          Two contracts are deployed and bound to each other, once and for good. Each step is simulated before you sign, and the page reads the chain after every step. A refresh loses nothing: the page works out where you are from the two contracts themselves.
        </Banner>
        <ProofPanel proofs={proofQ.data} loading={proofQ.isLoading} />

        <Step n={1} title="Choose a leader and the market" state={stateOf(0)}>
          <p className={styles.p}>The leader is a plain account on Unichain Sepolia. The token pair exists on both chains, and the pool on Base Sepolia must already exist and be initialized: this page does not create pools. Never follow a wallet that provides liquidity in a pair you configure (the README explains why).</p>
          <div className={styles.row}>
            <button type="button" className="btn btn-ghost" onClick={fillDemo}>Fill in the demo market</button>
            <button type="button" className="btn btn-ghost" onClick={start}>Start over</button>
          </div>
          <FormGrid>
            <TextField label="Leader (a plain account on Unichain Sepolia)" value={note.leader ?? ""} onChange={(v) => patch({ leader: v.trim() })} error={leader && "error" in leader ? leader.error : undefined} />
            <TextField label="Base token on Unichain Sepolia" value={note.remoteBase ?? ""} onChange={(v) => patch({ remoteBase: v.trim() })} error={rb && "error" in rb ? rb.error : undefined} />
            <TextField label="Token to follow on Unichain Sepolia" value={note.remoteToken ?? ""} onChange={(v) => patch({ remoteToken: v.trim() })} error={rt && "error" in rt ? rt.error : undefined} />
            <TextField label="The same base on Base Sepolia" value={note.localBase ?? ""} onChange={(v) => patch({ localBase: v.trim() })} error={lb && "error" in lb ? lb.error : undefined} />
            <TextField label="The same token on Base Sepolia" value={note.localToken ?? ""} onChange={(v) => patch({ localToken: v.trim() })} error={lt && "error" in lt ? lt.error : undefined} />
            <TextField label="Pool fee on Base Sepolia" value={note.fee ?? ""} onChange={(v) => patch({ fee: v.trim() })} inputMode="numeric" error={!poolOk && note.fee ? ("errors" in pool ? pool.errors.fee : undefined) : undefined} />
            <TextField label="Pool tick spacing on Base Sepolia" value={note.tickSpacing ?? ""} onChange={(v) => patch({ tickSpacing: v.trim() })} inputMode="numeric" error={!poolOk && note.tickSpacing ? ("errors" in pool ? pool.errors.tickSpacing : undefined) : undefined} />
          </FormGrid>
          {(addrOk && poolOk) && (
            <ul className={styles.checks} aria-live="polite">
              {line("The leader is a plain account (no contract code) on Unichain Sepolia.", m ? m.leaderIsAccount : null, "Plain account", "Has contract code, or could not be read")}
              {line(`The four tokens answer on their chains${m?.remoteBase ? `: ${m.remoteBase.symbol}, ${m.remoteToken?.symbol ?? "?"} on Unichain; ${m.localBase?.symbol ?? "?"}, ${m.localToken?.symbol ?? "?"} on Base` : "."}`, m ? !!m.remoteBase && !!m.remoteToken && !!m.localBase && !!m.localToken : null, "Read", "A token did not answer")}
              {line("The decimals match across chains.", m ? decimalsMatch : null, "Match", "Differ")}
              {line("The pool exists and is initialized on Base Sepolia (read from the PoolManager).", m ? m.poolInitialized : null, "Initialized", "Not found with this fee and spacing")}
            </ul>
          )}
          <p className={styles.quiet}>Leader coverage (how many of its swaps the vault could follow) cannot run in a browser. Run <code>tools/leader_coverage.py</code> from the repository.</p>
        </Step>

        <Step n={2} title="Deploy the watcher on Reactive Lasna" state={stateOf(1)}>
          {d1 && st ? (
            <p className={styles.p}>Watcher <AddressChip address={note.watcher!} chain="lasna" label="watcher" />, owner {short(st.watcherOwner)}.</p>
          ) : (
            <>
              <TextField label="Reserve to send with it (lREACT)" value={reserveS} onChange={setReserveS} unit="lREACT" error={"error" in reserve ? reserve.error : undefined} hint="The watcher pays Reactive for each reaction from this. The demo redeploy sent 4. You can withdraw it later." />
              <ActionCard action={bind(watcherAct)} blocked={!proven ? "The code check above has not passed." : !mk ? "Finish step 1 first." : !account ? "Connect your wallet." : "Fill in the reserve."} owners={{}} title="Deploy the watcher" text="Creates the watcher on Reactive Lasna with you as the owner and sends the reserve with it. The new address is read from the receipt." />
            </>
          )}
        </Step>

        <Step n={3} title="Deploy the vault on Base Sepolia" state={stateOf(2)}>
          {d2 && st ? (
            <p className={styles.p}>Vault <AddressChip address={note.vault!} chain="base" label="vault" />, owner {short(st.vaultOwner)}. It starts switched off.</p>
          ) : (
            <ActionCard action={bind(vaultAct)} blocked={!proven ? "The code check above has not passed." : !watcherValid ? "Deploy the watcher first." : "Connect your wallet."} owners={{}} title="Deploy the vault" text={`Creates the vault with the README's default limits (${amount(DEFAULT_LIMITS.perTradeCap, 18, 4).short} per buy, ${amount(DEFAULT_LIMITS.maxOpenExposure, 18, 4).short} open exposure, ${amount(DEFAULT_LIMITS.rollingWindowBuyCap, 18, 4).short} per hour, halts after a ${amount(DEFAULT_LIMITS.maxDrawdown, 18, 4).short} loss or 3 failures). Every limit can be changed on the Vault page afterwards. It follows the watcher you just deployed, and no other.`} />
          )}
        </Step>

        <Step n={4} title="Follow the token" state={stateOf(3)}>
          {d3 ? <p className={styles.p}>{tokenSym} is configured against {baseSym}.</p> : pair && mk ? (
            <ActionCard action={configureTokenAction(pair, mk.remoteToken, mk.localToken, mk.tokenDecimals, mk.remoteBase, mk.fee, mk.tickSpacing, tokenSym, baseSym)} owners={vOwners} title={`Follow ${tokenSym} against ${baseSym}`} text="The vault checks the pool on Base Sepolia and starts to be able to mirror this token. It can be removed again later." />
          ) : <p className={styles.quiet}>Finish step 1 and deploy both contracts first.</p>}
        </Step>

        <Step n={5} title="Bind the watcher to the vault (permanent)" state={stateOf(4)}>
          {d4 && st ? (
            <p className={styles.p}>Bound in both directions: the watcher sends to {short(st.watcherVault)} and the vault listens to {short(st.vaultSender)}, and both follow {short(st.watcherLeader)}.</p>
          ) : pair ? (
            !same(st?.vaultSender, note.watcher) ? (
              <Banner kind="bad" title="This vault listens to a different watcher">The vault's callback sender is {short(st?.vaultSender)}, not the watcher above. Binding would never deliver. Stop here.</Banner>
            ) : (
              <ActionCard action={setVaultAction(pair, pair.vault)} owners={wOwners} title="Bind this watcher to this vault" text="Once and for good. The page then reads both directions and the leader on both sides before it counts the step as done." />
            )
          ) : <p className={styles.quiet}>Deploy both contracts first.</p>}
        </Step>

        <Step n={6} title="Warnings and funding" state={stateOf(5)}>
          {pair ? (
            <div className={styles.cards}>
              <ActionCard action={ok(thr) && ok(crit) ? setThresholdsAction(pair, thr.value, crit.value) : null} blocked="Fill in both marks." owners={wOwners} title="Reserve warning marks" text={`Now ${st?.lowMark !== undefined ? amount(st.lowMark, 18, 6).short : "unknown"} low and ${st?.critMark !== undefined ? amount(st.critMark, 18, 6).short : "unknown"} critical lREACT. Critical may not be above low. At about 0.039 lREACT a swap, 0.5 is about thirteen swaps.`}>
                <FormGrid>
                  <TextField label="Low mark" value={lowS} onChange={setLowS} unit="lREACT" error={"error" in thr ? thr.error : undefined} />
                  <TextField label="Critical mark" value={critS} onChange={setCritS} unit="lREACT" error={"error" in crit ? crit.error : undefined} />
                </FormGrid>
              </ActionCard>
              <ActionCard action={ok(eth) ? setEthWarningAction(pair, eth.value) : null} blocked="Fill in the amount." owners={vOwners} title="ETH warning" text={`Now ${st?.ethLow !== undefined ? amount(st.ethLow, 18, 8).short : "unknown"} ETH. The vault pays for each delivery from its own ETH, so it is warned before it runs dry.`}>
                <TextField label="Warn below" value={ethS} onChange={setEthS} unit="ETH" error={"error" in eth ? eth.error : undefined} />
              </ActionCard>
              <ActionCard action={ok(fund) ? fundValueAction(pair, "vault", fund.value) : null} blocked="Fill in the amount." owners={vOwners} title="Fund the vault with ETH" text={`The vault holds ${st?.vaultBalance !== undefined ? amount(st.vaultBalance, 18, 6).short : "unknown"} ETH. A plain transfer to the vault; it pays for deliveries from Reactive.`}>
                <TextField label="Send" value={fundS} onChange={setFundS} unit="ETH" error={"error" in fund ? fund.error : undefined} />
              </ActionCard>
              <ActionCard action={ok(top) ? fundValueAction(pair, "watcher", top.value) : null} blocked="Fill in the amount." owners={{}} title="Add to the watcher's reserve (optional)" text={`The watcher holds ${st?.watcherBalance !== undefined ? amount(st.watcherBalance, 18, 6).short : "unknown"} lREACT, from the deployment. A plain transfer.`}>
                <TextField label="Send" value={topS} onChange={setTopS} unit="lREACT" error={"error" in top ? top.error : undefined} />
              </ActionCard>
              <p className={styles.quiet}>This step is done when the low mark and the ETH warning are set and the vault holds more ETH than its warning.</p>
            </div>
          ) : <p className={styles.quiet}>Deploy both contracts first.</p>}
        </Step>

        <Step n={7} title="Verify and switch mirroring on" state={stateOf(6)}>
          {d6 ? (
            <p className={styles.p}>
              Mirroring is on. Open <a href={`/app/?vault=${note.vault}`}>the Overview of your pair</a> and <a href={`/app/deployments/?vault=${note.vault}`}>its Deployments checks</a>.
            </p>
          ) : pair ? (
            <ActionCard action={d4 && d5 ? setEnabledAction(pair, true) : null} blocked="Finish the steps before this one." owners={vOwners} title="Switch mirroring on" text="The vault starts following the leader's buys within the limits. You can freeze it again at any time on the Vault page." />
          ) : <p className={styles.quiet}>Deploy both contracts first.</p>}
        </Step>

        <Panel title="Resume by address" note="If this browser lost its note, or you use another browser.">
          <FormGrid>
            <TextField label="Watcher address (Reactive Lasna)" value={resW} onChange={setResW} />
            <TextField label="Vault address (Base Sepolia)" value={resV} onChange={setResV} />
          </FormGrid>
          <div className={styles.row}>
            <button
              type="button"
              className="btn btn-ghost"
              onClick={() => {
                const a = parseAddress(resW);
                const b = parseAddress(resV);
                patch({ ...(a && "value" in a ? { watcher: a.value } : {}), ...(b && "value" in b ? { vault: b.value } : {}) });
              }}
            >
              Resume with these
            </button>
          </div>
          <p className={styles.quiet}>You still fill in the market in step 1: the page cannot read it back from the contracts. The leader and the owners are read from the contracts.</p>
          <Rows>
            <Row label="Watcher">{note.watcher ? <AddressChip address={note.watcher} chain="lasna" label="watcher" /> : "Not deployed yet"}</Row>
            <Row label="Vault">{note.vault ? <AddressChip address={note.vault} chain="base" label="vault" /> : "Not deployed yet"}</Row>
          </Rows>
        </Panel>
        <p className={styles.quiet}>Not in this version: creating or seeding a pool, leader coverage, minting test tokens, mainnet, the price bands (they default on deployment and are editable on the Vault page). This page never holds a key: your wallet signs every transaction.</p>
      </div>
    </>
  );
}
