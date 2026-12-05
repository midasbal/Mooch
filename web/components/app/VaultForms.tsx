"use client";

import { useMemo, useState } from "react";
import type { Address } from "viem";
import { StatePill } from "@/components/ui/StatePill";
import { Banner, Panel, TokenAmount } from "@/components/ui/Kit";
import { ActionCard } from "@/components/wallet/ActionCard";
import { FormGrid, SelectField, TextField } from "@/components/wallet/Fields";
import { amount, bpsText } from "@/lib/app/format";
import {
  configureBaseAction,
  configureTokenAction,
  removeBaseAction,
  removePoolAction,
  removeTokenAction,
  resetLeaderPositionAction,
  resumeBuysAction,
  setEthWarningAction,
  setExitBandAction,
  setLimitsAction,
  setRefBandAction,
  withdrawAction,
  fundTokenAction,
  fundValueAction,
  cancelOwnershipAction,
  transferOwnershipAction,
} from "@/lib/app/actions-owner";
import { acceptOwnershipAction } from "@/lib/app/actions";
import { DEPLOY_DEFAULTS } from "@/lib/appfacts";
import { useTokens } from "@/lib/app/hooks";
import type { ResolvedPair } from "@/lib/app/pairs";
import { poolPrice, type BasePosition } from "@/lib/app/positions";
import type { BaseState } from "@/lib/app/reads";
import { isSet, shortAddress, type Owners } from "@/lib/app/roles";
import { validateExitBand, validateLimits, validatePool, validateRefBand, parseAmount, MAX_BASES, MAX_SLIPPAGE, MAX_BAND, MIN_EXIT_BAND, MIN_POOL_FEE, MIN_TICK_SPACING, type LimitsInput } from "@/lib/app/validate";
import { useQuery } from "@tanstack/react-query";
import { withRpc } from "@/lib/app/clients";
import { erc20Abi } from "@/lib/abi/small";
import { parseAddress, toInput } from "./forms.shared";
import styles from "./vaultforms.module.css";

const LIMIT_KEYS: (keyof LimitsInput)[] = ["maxSlippageBps", "perTokenMaxSlippageBps", "rollingWindow", "failureStreakThreshold", "exitSlippageBps", "exitLeaderFloorBps", "perTradeCap", "perTokenCap", "maxOpenExposure", "rollingWindowBuyCap", "minBuySize", "maxDrawdown"];
const AMOUNT_KEYS = new Set<keyof LimitsInput>(["perTradeCap", "perTokenCap", "maxOpenExposure", "rollingWindowBuyCap", "minBuySize", "maxDrawdown"]);

function currentInput(b: BaseState, decimals: number): LimitsInput | null {
  const l = b.limits;
  if (!l) return null;
  const out = {} as LimitsInput;
  for (const k of LIMIT_KEYS) out[k] = AMOUNT_KEYS.has(k) ? toInput(l[k] as bigint, decimals) : String(l[k]);
  return out;
}

const same = (a: LimitsInput, b: LimitsInput) => LIMIT_KEYS.every((k) => a[k].trim() === b[k].trim());

/** Every limit of one base, with each bound beside its field in the contract's words. Nothing is sent until the confirmation. */
export function LimitsForm({ pair, base, sym, decimals, owners }: { pair: ResolvedPair; base: BaseState; sym: string; decimals: number; owners: Owners }) {
  const cur = useMemo(() => currentInput(base, decimals), [base, decimals]);
  const [draft, setDraft] = useState<Partial<LimitsInput>>({});
  if (!cur) return <p className={styles.note}>The limits of this base could not be read, so they cannot be edited right now.</p>;
  const v = { ...cur, ...draft } as LimitsInput;
  const set = (k: keyof LimitsInput) => (s: string) => setDraft((d) => ({ ...d, [k]: s }));
  const r = validateLimits(v, decimals, sym);
  const errors = "errors" in r ? r.errors : {};
  const unchanged = same(v, cur);
  const fmt = (x: bigint) => `${amount(x, decimals, 8).short} ${sym}`;
  const action = "value" in r && !unchanged ? setLimitsAction(pair, base.remote, sym, r.value, fmt) : null;
  const blocked = "errors" in r ? "Fix the fields marked above first." : unchanged ? "These are the limits already set." : undefined;
  const bps = (k: keyof LimitsInput) => (/^\d+$/.test(v[k].trim()) ? bpsText(Number(v[k])) : "");
  return (
    <ActionCard action={action} blocked={blocked} owners={owners} title={`Limits for ${sym}`} state={Object.keys(draft).length ? <StatePill kind="info">Edited, not sent</StatePill> : undefined} text="Every limit of this base. The form refuses what the contract would refuse, and the simulation checks the rest before anything is signed.">
      <FormGrid cols={2}>
        <TextField label="Per trade, at most" unit={sym} inputMode="decimal" value={v.perTradeCap} onChange={set("perTradeCap")} error={errors.perTradeCap} hint="The most one mirrored buy may spend. It cannot be zero." />
        <TextField label="Open exposure, at most" unit={sym} inputMode="decimal" value={v.maxOpenExposure} onChange={set("maxOpenExposure")} error={errors.maxOpenExposure} hint="The most the vault may have deployed at cost. 0 means no limit." />
        <TextField label="Per token, at most" unit={sym} inputMode="decimal" value={v.perTokenCap} onChange={set("perTokenCap")} error={errors.perTokenCap} hint="The most deployed into any one token. 0 means no cap." />
        <TextField label="No buy under" unit={sym} inputMode="decimal" value={v.minBuySize} onChange={set("minBuySize")} error={errors.minBuySize} hint="A buy clipped below this is skipped. 0 means none. It cannot be above the per-trade limit." />
        <TextField label="Window length" unit="seconds" inputMode="numeric" value={v.rollingWindow} onChange={set("rollingWindow")} error={errors.rollingWindow} hint="0 turns the window cap off. Set this and its cap together, or neither." />
        <TextField label="Bought per window, at most" unit={sym} inputMode="decimal" value={v.rollingWindowBuyCap} onChange={set("rollingWindowBuyCap")} error={errors.rollingWindowBuyCap} hint="The most bought in one window. 0 means off." />
        <TextField label="Halt after a loss of" unit={sym} inputMode="decimal" value={v.maxDrawdown} onChange={set("maxDrawdown")} error={errors.maxDrawdown} hint="Realized loss since the last resume that latches the halt. 0 means never." />
        <TextField label="Failed swaps in a row before the breaker latches" inputMode="numeric" value={v.failureStreakThreshold} onChange={set("failureStreakThreshold")} error={errors.failureStreakThreshold} hint="0 turns the breaker off." />
        <TextField label="Buy tolerance" unit="bps" inputMode="numeric" value={v.maxSlippageBps} onChange={set("maxSlippageBps")} error={errors.maxSlippageBps} hint={`${bps("maxSlippageBps") || "In basis points"}. At most ${MAX_SLIPPAGE} bps (5%), and not above the exit tolerance.`} />
        <TextField label="Per-token buy tolerance" unit="bps" inputMode="numeric" value={v.perTokenMaxSlippageBps} onChange={set("perTokenMaxSlippageBps")} error={errors.perTokenMaxSlippageBps} hint={`${bps("perTokenMaxSlippageBps") || "In basis points"}. 0 uses the buy tolerance. At most ${MAX_SLIPPAGE} bps.`} />
        <TextField label="Exit tolerance" unit="bps" inputMode="numeric" value={v.exitSlippageBps} onChange={set("exitSlippageBps")} error={errors.exitSlippageBps} hint={`${bps("exitSlippageBps") || "In basis points"}. From the buy tolerance up to ${MAX_SLIPPAGE} bps: exits are never tighter than buys.`} />
        <TextField label="Exit floor against the leader" unit="bps" inputMode="numeric" value={v.exitLeaderFloorBps} onChange={set("exitLeaderFloorBps")} error={errors.exitLeaderFloorBps} hint={`${bps("exitLeaderFloorBps") || "In basis points"}. 0 turns it off. At most 5,000 bps (50%).`} />
      </FormGrid>
      {Object.keys(draft).length > 0 && (
        <div>
          <button type="button" className="btn btn-ghost" style={{ minHeight: 40 }} onClick={() => setDraft({})}>
            Discard my edits
          </button>
        </div>
      )}
    </ActionCard>
  );
}

/** The two bands of one base, each its own small action. */
export function BandCards({ pair, base, sym, owners }: { pair: ResolvedPair; base: BaseState; sym: string; owners: Owners }) {
  const [ref, setRef] = useState<string | null>(null);
  const [exit, setExit] = useState<string | null>(null);
  const refV = ref ?? String(base.refBandBps ?? "");
  const exitV = exit ?? String(base.exitBandBps ?? "");
  const rr = validateRefBand(refV);
  const er = validateExitBand(exitV);
  const refAction = "value" in rr && rr.value !== base.refBandBps ? setRefBandAction(pair, base.remote, rr.value) : null;
  const exitAction = "value" in er && er.value !== base.exitBandBps ? setExitBandAction(pair, base.remote, er.value) : null;
  return (
    <div className={styles.stack}>
      <ActionCard action={refAction} blocked={"error" in rr ? "Fix the field above first." : "This is the band already set."} owners={owners} title={`Price band, ${sym}`} state={<StatePill kind="info" quiet>{base.refBandBps === undefined ? "Unknown" : base.refBandBps === 0 ? "Off" : bpsText(base.refBandBps)}</StatePill>} text="How far a leader buy's implied price may sit from this vault's own pool before the buy is skipped.">
        <TextField label="Price band" unit="bps" inputMode="numeric" value={refV} onChange={setRef} error={"error" in rr ? rr.error : undefined} hint={`0 turns the check off. At most ${MAX_BAND.toLocaleString("en-US")} bps (50%).`} />
      </ActionCard>
      <ActionCard action={exitAction} blocked={"error" in er ? "Fix the field above first." : "This is the band already set."} owners={owners} title={`Exit band, ${sym}`} state={<StatePill kind="info" quiet>{base.exitBandBps === undefined ? "Unknown" : base.exitBandBps === 0 ? "Off" : bpsText(base.exitBandBps)}</StatePill>} text="The same check for the leader's sales. A skipped exit still counts in the tracked leader position.">
        <TextField label="Exit band" unit="bps" inputMode="numeric" value={exitV} onChange={setExit} error={"error" in er ? er.error : undefined} hint={`Off (0), or from ${MIN_EXIT_BAND.toLocaleString("en-US")} to ${MAX_BAND.toLocaleString("en-US")} bps.`} />
      </ActionCard>
    </div>
  );
}

export function ResumeCard({ pair, base, sym, owners }: { pair: ResolvedPair; base: BaseState; sym: string; owners: Owners }) {
  const c = base.health?.controls;
  const latched = !!c && (c.breakerTripped || c.drawdownTripped);
  return (
    <ActionCard
      action={resumeBuysAction(pair, base.remote, sym)}
      owners={owners}
      title={`Resume buys, ${sym}`}
      state={c ? <StatePill kind={latched ? "warn" : "ok"}>{latched ? `${c.breakerTripped ? "Breaker latched" : ""}${c.breakerTripped && c.drawdownTripped ? " and " : ""}${c.drawdownTripped ? "drawdown halt latched" : ""}` : "No halt is latched"}</StatePill> : undefined}
      text="After the failure breaker or the drawdown halt latches, buys stay halted until you resume them. Changing a limit never does it."
      unavailable={c && !latched ? "No halt is latched, so there is nothing to resume." : undefined}
    />
  );
}

export function EthWarningCard({ pair, current, balance, owners }: { pair: ResolvedPair; current?: bigint; balance?: bigint; owners: Owners }) {
  const [s, setS] = useState<string | null>(null);
  const v = s ?? (current !== undefined ? toInput(current, 18) : "");
  const r = parseAmount(v === "" ? "0" : v, 18, "ETH");
  const bad = "error" in r ? r.error : r.value >= 2n ** 128n ? "That is larger than the contract can hold." : undefined;
  const action = !bad && "value" in r && r.value !== current ? setEthWarningAction(pair, r.value) : null;
  return (
    <ActionCard action={action} blocked={bad ? "Fix the field above first." : "This is the warning already set."} owners={owners} title="ETH warning" state={<StatePill kind="info" quiet>{current === undefined ? "Unknown" : current === 0n ? "Off" : `${amount(current, 18, 8).short} ETH`}</StatePill>} text="The vault raises an EthLow event when its ETH falls under this, at its next delivery. A warning is only an event: nobody is told unless they watch for it.">
      <TextField label="Warn when the vault's ETH is under" unit="ETH" inputMode="decimal" value={v} onChange={setS} error={bad} hint={`0 turns it off.${balance !== undefined ? ` The vault holds ${amount(balance, 18, 8).short} ETH now.` : ""}`} />
    </ActionCard>
  );
}

export function FundingCards({ pair, base, sym, decimals, owners }: { pair: ResolvedPair; base?: BaseState; sym: string; decimals: number; owners: Owners }) {
  const [eth, setEth] = useState("");
  const [tok, setTok] = useState("");
  const e = eth.trim() === "" ? null : parseAmount(eth, 18, "ETH");
  const t = tok.trim() === "" ? null : parseAmount(tok, decimals, sym);
  const ethAction = e && "value" in e && e.value > 0n ? fundValueAction(pair, "vault", e.value) : null;
  const tokAction = base?.local && t && "value" in t && t.value > 0n ? fundTokenAction(pair, base.local, sym, decimals, t.value) : null;
  return (
    <div className={styles.stack}>
      <ActionCard action={ethAction} blocked={e && "error" in e ? "Fix the field above first." : "Enter an amount."} owners={owners} title="Send ETH to the vault" text="A plain transfer from your wallet to the vault's address, which is fixed. The vault's ETH pays for each delivery from Reactive, and the vault needs some before it can be followed.">
        <TextField label="Amount" unit="ETH" inputMode="decimal" value={eth} onChange={setEth} error={e && "error" in e ? e.error : undefined} hint={`To ${shortAddress(pair.vault)} on Base Sepolia. The demo vault was funded with ${DEPLOY_DEFAULTS_ETH} ETH.`} />
      </ActionCard>
      {base?.local && (
        <ActionCard action={tokAction} blocked={t && "error" in t ? "Fix the field above first." : "Enter an amount."} owners={owners} title={`Send ${sym} to the vault`} text={`A plain token transfer from your wallet to the vault's address, which is fixed. ${sym} is the base asset the vault buys with.`}>
          <TextField label="Amount" unit={sym} inputMode="decimal" value={tok} onChange={setTok} error={t && "error" in t ? t.error : undefined} hint={`To ${shortAddress(pair.vault)} on Base Sepolia. The demo vault was funded with 1 ${sym}.`} />
        </ActionCard>
      )}
    </div>
  );
}
const DEPLOY_DEFAULTS_ETH = "0.003";

// ------------------------------------------------------------------------------------------------ bases and tokens

function useErc20(address: Address | undefined, chain: "base" | "unichain") {
  return useQuery({
    queryKey: ["erc20", chain, address],
    enabled: !!address,
    retry: 0,
    staleTime: Infinity,
    queryFn: async () => {
      const [symbol, decimals] = await withRpc(chain, async (c) => Promise.all([c.readContract({ address: address!, abi: erc20Abi, functionName: "symbol" }), c.readContract({ address: address!, abi: erc20Abi, functionName: "decimals" })]));
      return { symbol: symbol as string, decimals: Number(decimals) };
    },
  });
}

/** Add a base asset: both addresses, and the token's own symbol and decimals read from the chain, never typed. */
export function AddBaseForm({ pair, count, owners }: { pair: ResolvedPair; count: number; owners: Owners }) {
  const [remote, setRemote] = useState("");
  const [local, setLocal] = useState("");
  const r = parseAddress(remote);
  const l = parseAddress(local);
  const rv = r && "value" in r ? r.value : undefined;
  const lv = l && "value" in l ? l.value : undefined;
  const lTok = useErc20(lv, "base");
  const rTok = useErc20(rv, "unichain");
  const dec = lTok.data?.decimals;
  const limits = useMemo(() => {
    if (dec === undefined) return null;
    const d = DEPLOY_DEFAULTS;
    const inp: LimitsInput = { maxSlippageBps: String(d.buyTolerancePercent * 100), perTokenMaxSlippageBps: "0", rollingWindow: "3600", failureStreakThreshold: String(d.haltAfterFailures), exitSlippageBps: String(d.exitTolerancePercent * 100), exitLeaderFloorBps: "0", perTradeCap: d.perTrade, perTokenCap: "0", maxOpenExposure: d.openExposure, rollingWindowBuyCap: d.boughtPerRollingHour, minBuySize: d.minBuy, maxDrawdown: d.haltAfterLoss };
    const v = validateLimits(inp, dec, lTok.data?.symbol ?? "");
    return "value" in v ? v.value : null;
  }, [dec, lTok.data?.symbol]);
  const tooMany = count >= MAX_BASES;
  const problems: string[] = [];
  if (tooMany) problems.push(`A vault can have at most ${MAX_BASES} bases in its life, and this one already has ${count}.`);
  if (rv && lv && rv.toLowerCase() === lv.toLowerCase()) problems.push("The leader's address and the vault's address of the same asset are different contracts on different chains: they cannot be the same address here.");
  if (lv && lTok.isError) problems.push("There is no token at that address on Base Sepolia.");
  if (rv && rTok.isError) problems.push("There is no token at that address on Unichain Sepolia.");
  if (dec !== undefined && rTok.data && rTok.data.decimals !== dec) problems.push(`The decimals differ (${dec} on Base, ${rTok.data.decimals} on the leader's chain): the leader's price would not carry over in raw units.`);
  const action = !problems.length && rv && lv && dec !== undefined && rTok.data && limits ? configureBaseAction(pair, rv, lv, dec, limits, lTok.data!.symbol) : null;
  return (
    <ActionCard action={action} blocked={problems[0] ?? "Enter both addresses."} owners={owners} title="Add a base asset" text="The base asset the vault buys with. The limits start at the deploy defaults and can be edited afterwards. The watcher must also be told to watch the base on the leader's chain.">
      <FormGrid cols={2}>
        <TextField label="On the leader's chain (Unichain Sepolia)" value={remote} onChange={setRemote} placeholder="0x…" error={r && "error" in r ? r.error : undefined} hint={rTok.data ? `${rTok.data.symbol}, ${rTok.data.decimals} decimals (read from the chain)` : rv && rTok.isPending ? "Reading the token…" : "The base asset's address where the leader swaps."} />
        <TextField label="On the vault's chain (Base Sepolia)" value={local} onChange={setLocal} placeholder="0x…" error={l && "error" in l ? l.error : undefined} hint={lTok.data ? `${lTok.data.symbol}, ${lTok.data.decimals} decimals (read from the chain)` : lv && lTok.isPending ? "Reading the token…" : "The same asset on Base, which the vault holds."} />
      </FormGrid>
      {problems.map((p) => (
        <p key={p} className={styles.small} role="alert">
          {p}
        </p>
      ))}
    </ActionCard>
  );
}

/** Follow a token against a base: the pool must already exist, so the form reads its price before it lets anything go. */
export function AddTokenForm({ pair, bases, symbols, owners }: { pair: ResolvedPair; bases: BaseState[]; symbols: Record<string, { symbol: string; decimals: number }>; owners: Owners }) {
  const active = bases.filter((b) => b.active !== false && b.local);
  const [remote, setRemote] = useState("");
  const [local, setLocal] = useState("");
  const [baseKey, setBaseKey] = useState<string>(active[0]?.remote ?? "");
  const [fee, setFee] = useState("3000");
  const [ts, setTs] = useState("1000");
  const base = active.find((b) => b.remote === baseKey) ?? active[0];
  const r = parseAddress(remote);
  const l = parseAddress(local);
  const rv = r && "value" in r ? r.value : undefined;
  const lv = l && "value" in l ? l.value : undefined;
  const lTok = useErc20(lv, "base");
  const rTok = useErc20(rv, "unichain");
  const pool = validatePool(fee, ts);
  const poolQ = useQuery({
    queryKey: ["pool-check", base?.local, lv, fee, ts],
    enabled: !!base?.local && !!lv && "value" in pool,
    retry: 0,
    staleTime: 15_000,
    queryFn: () => poolPrice("base", base!.local as Address, lv as Address, (pool as { value: { fee: number } }).value.fee, (pool as { value: { tickSpacing: number } }).value.tickSpacing),
  });
  const baseSym = base ? (base.local ? symbols[base.local.toLowerCase()]?.symbol : undefined) ?? shortAddress(base.remote) : "";
  const problems: string[] = [];
  if (!base) problems.push("The vault has no active base to follow a token against. Add a base asset first.");
  if (lv && lTok.isError) problems.push("There is no token at that address on Base Sepolia.");
  if (rv && rTok.isError) problems.push("There is no token at that address on Unichain Sepolia.");
  if (lTok.data && rTok.data && lTok.data.decimals !== rTok.data.decimals) problems.push(`The decimals differ (${lTok.data.decimals} on Base, ${rTok.data.decimals} on the leader's chain).`);
  if ("value" in pool && poolQ.data && poolQ.data.wad === null) problems.push("That pool does not exist yet. The vault refuses a pool that has not been initialized.");
  if ("value" in pool && poolQ.isError) problems.push("The pool could not be read, so it cannot be checked now.");
  const action = !problems.length && base && rv && lv && lTok.data && rTok.data && "value" in pool && poolQ.data?.wad ? configureTokenAction(pair, rv, lv, lTok.data.decimals, base.remote, pool.value.fee, pool.value.tickSpacing, lTok.data.symbol, baseSym) : null;
  const pe = "errors" in pool ? pool.errors : ({} as Record<string, string>);
  return (
    <ActionCard action={action} blocked={problems[0] ?? "Fill in the fields above."} owners={owners} title="Follow a token" text="Mirror swaps of a token against one of the vault's bases. The pool must already exist, with a fee and tick spacing the contract's containment rules accept. The watcher must also watch the token on the leader's chain.">
      <FormGrid cols={2}>
        <TextField label="Token on the leader's chain" value={remote} onChange={setRemote} placeholder="0x…" error={r && "error" in r ? r.error : undefined} hint={rTok.data ? `${rTok.data.symbol}, ${rTok.data.decimals} decimals (read from the chain)` : rv && rTok.isPending ? "Reading the token…" : undefined} />
        <TextField label="The same token on Base Sepolia" value={local} onChange={setLocal} placeholder="0x…" error={l && "error" in l ? l.error : undefined} hint={lTok.data ? `${lTok.data.symbol}, ${lTok.data.decimals} decimals (read from the chain)` : lv && lTok.isPending ? "Reading the token…" : undefined} />
        <SelectField label="Against the base" value={base?.remote ?? ""} onChange={setBaseKey} options={active.map((b) => ({ value: b.remote, label: (b.local ? symbols[b.local.toLowerCase()]?.symbol : undefined) ?? shortAddress(b.remote) }))} />
        <div />
        <TextField label="Pool fee" inputMode="numeric" value={fee} onChange={setFee} error={pe.fee} hint={`In hundredths of a basis point: 3000 is 0.30%. At least ${MIN_POOL_FEE.toLocaleString("en-US")}.`} />
        <TextField label="Pool tick spacing" inputMode="numeric" value={ts} onChange={setTs} error={pe.tickSpacing} hint={`At least ${MIN_TICK_SPACING.toLocaleString("en-US")}.`} />
      </FormGrid>
      {"value" in pool && lv && (
        <p className={styles.small} role="status">
          {poolQ.isPending ? "Reading the pool…" : poolQ.data?.wad ? `The pool exists. Price ${poolQ.data.tokenPerBase} per ${baseSym}.` : poolQ.data ? "That pool does not exist yet." : ""}
        </p>
      )}
      {problems.map((p) => (
        <p key={p} className={styles.small} role="alert">
          {p}
        </p>
      ))}
    </ActionCard>
  );
}

/** The bases, tokens and pools the vault is configured with, each with its own removal. */
export function ConfigList({ pair, bases, positions, symbols, owners }: { pair: ResolvedPair; bases: BaseState[]; positions: BasePosition[] | undefined; symbols: Record<string, { symbol: string; decimals: number }>; owners: Owners }) {
  const sym = (a?: Address) => (a ? symbols[a.toLowerCase()]?.symbol : undefined) ?? (a ? shortAddress(a) : "?");
  return (
    <div className={styles.stack}>
      {bases.map((b) => {
        const bp = positions?.find((p) => p.remote.toLowerCase() === b.remote.toLowerCase());
        return (
          <div key={b.remote} className={styles.stack}>
            <ActionCard
              action={b.active === false ? null : removeBaseAction(pair, b.remote, sym(b.local))}
              blocked="This base is already removed."
              owners={owners}
              title={`Base: ${sym(b.local)}`}
              state={<StatePill kind={b.active === false ? "info" : "ok"} quiet={b.active === false}>{b.active === false ? "Removed" : "Active"}</StatePill>}
              text="Removing it stops mirroring against it. Inventory held against it is kept, and can still be withdrawn."
            />
            {bp?.tokens.map((t) => (
              <div key={t.remote} className={styles.sub}>
                {t.pool?.active && (
                  <ActionCard
                    action={removePoolAction(pair, t.remote, b.remote, t.symbol ?? shortAddress(t.remote), sym(b.local))}
                    owners={owners}
                    title={`Pool: ${t.symbol ?? shortAddress(t.remote)} against ${sym(b.local)}`}
                    state={<StatePill kind="ok">Active, fee {t.pool.fee.toLocaleString("en-US")}</StatePill>}
                    text="Stops following this token against this base. Its other pools stay."
                  />
                )}
                {t.active !== false && (
                  <ActionCard
                    action={removeTokenAction(pair, t.remote, t.symbol ?? shortAddress(t.remote))}
                    owners={owners}
                    title={`Token: ${t.symbol ?? shortAddress(t.remote)}`}
                    state={<StatePill kind="ok">Followed</StatePill>}
                    text="Removing it hides the token's exits from the vault's view. The inventory stays in the vault, and a withdrawal recovers it."
                  />
                )}
              </div>
            ))}
          </div>
        );
      })}
    </div>
  );
}

// ------------------------------------------------------------------------------------------------------------ positions

/** Withdraw a token or ETH from the vault to the owner. The amount is typed in the token's own units and never rounded. */
export function WithdrawForm({ pair, options, owner, owners }: { pair: ResolvedPair; options: { id: string; token: Address | null; symbol: string; decimals: number; held: bigint }[]; owner: Address | undefined; owners: Owners }) {
  const [pick, setPick] = useState("eth");
  const [amt, setAmt] = useState("");
  const o = options.find((x) => x.id === pick) ?? options[0];
  if (!o || !owner) return <p className={styles.small}>The vault's holdings or its owner could not be read, so a withdrawal cannot be set up right now.</p>;
  const parsed = amt.trim() === "" ? null : parseAmount(amt, o.decimals, o.symbol);
  const over = parsed && "value" in parsed && parsed.value > o.held;
  const bad = parsed && "error" in parsed ? parsed.error : over ? `The vault holds only ${amount(o.held, o.decimals, o.decimals).full} ${o.symbol}.` : parsed && "value" in parsed && parsed.value === 0n ? "Enter more than zero." : undefined;
  const action = parsed && "value" in parsed && parsed.value > 0n && !over ? withdrawAction(pair, o.token, parsed.value, o.symbol, o.decimals, owner) : null;
  return (
    <ActionCard action={action} blocked={bad ? "Fix the field above first." : "Enter an amount."} owners={owners} title="Withdraw to the owner" text={`Sends funds from the vault to the owner's address (${shortAddress(owner)}), never to anyone else.`}>
      <FormGrid cols={2}>
        <SelectField label="What to withdraw" value={o.id} onChange={setPick} options={options.map((x) => ({ value: x.id, label: x.symbol }))} />
        <TextField label="Amount" unit={o.symbol} inputMode="decimal" value={amt} onChange={setAmt} error={bad} hint={`The vault holds ${amount(o.held, o.decimals, 8).short} ${o.symbol}.`} action={<button type="button" className="btn btn-ghost" style={{ minHeight: 44 }} onClick={() => setAmt(toInput(o.held, o.decimals))}>All of it</button>} />
      </FormGrid>
    </ActionCard>
  );
}

/** Reset the tracked leader position of a token. Typed, with the README's warning; a recent CapacityExceeded skip is shown when there is one. */
export function ResetPositionCard({ pair, token, sym, tracked, decimals, owners, capacityHint }: { pair: ResolvedPair; token: Address; sym: string; tracked: bigint; decimals: number; owners: Owners; capacityHint?: string }) {
  return (
    <ActionCard
      action={resetLeaderPositionAction(pair, token, sym, tracked, decimals)}
      owners={owners}
      title={`Reset the tracked leader position in ${sym}`}
      state={<StatePill kind="info" quiet>Tracked: {amount(tracked, decimals, 8).short} {sym}</StatePill>}
      text="Recovery for an over-counted position. It can leave the vault holding more, and must not be used while exits report CapacityExceeded: withdraw instead."
      unavailable={tracked === 0n ? "The tracked position is already zero." : undefined}
    >
      {capacityHint && <Banner kind="warn" title="A recent exit reported CapacityExceeded">{capacityHint}</Banner>}
    </ActionCard>
  );
}

// ------------------------------------------------------------------------------------------------------------ ownership

/** Offer, cancel and accept ownership of one contract. An offer is typed; accepting is on the nominated account. */
export function OwnershipCards({ pair, contract, owners }: { pair: ResolvedPair; contract: "vault" | "watcher"; owners: Owners }) {
  const [to, setTo] = useState("");
  const p = parseAddress(to);
  const pv = p && "value" in p ? p.value : undefined;
  const pending = isSet(owners.pending);
  const sameAsOwner = !!pv && !!owners.owner && pv.toLowerCase() === owners.owner.toLowerCase();
  const err = p && "error" in p ? p.error : sameAsOwner ? "That is already the owner." : undefined;
  return (
    <div className={styles.stack}>
      <ActionCard action={pv && !err ? transferOwnershipAction(pair, contract, pv) : null} blocked={err ? "Fix the field above first." : "Enter the new owner's address."} owners={owners} title="Offer ownership" text="A transfer takes two steps. You offer it here; the new owner accepts it from their own wallet. Until then you stay the owner and can cancel.">
        <TextField label="New owner's address" value={to} onChange={setTo} placeholder="0x…" error={err} hint="Check it twice: if the wrong account accepts, you lose control of this contract." />
      </ActionCard>
      <ActionCard action={pending ? cancelOwnershipAction(pair, contract, owners.pending!) : null} blocked="No offer is pending, so there is nothing to cancel." owners={owners} title="Cancel the offer" state={<StatePill kind="info" quiet={!pending}>{pending ? `Offered to ${shortAddress(owners.pending)}` : "No offer"}</StatePill>} text="Withdraws a pending offer: the nominated account can no longer accept." />
      <ActionCard action={acceptOwnershipAction(pair, contract)} owners={owners} title="Accept ownership" state={<StatePill kind="info" quiet={!pending}>{pending ? "An offer is waiting" : "No offer"}</StatePill>} text={`Only the account that was offered ownership can accept. The ${contract === "vault" ? "watcher is accepted separately, on Reactive Lasna" : "vault is accepted separately, on Base Sepolia"}.`} />
    </div>
  );
}

export { Panel, TokenAmount };
