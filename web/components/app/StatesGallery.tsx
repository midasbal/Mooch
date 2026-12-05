"use client";

import { useState, type ReactNode } from "react";
import type { Address } from "viem";
import { AddressChip, HashChip } from "@/components/ui/Chips";
import { Banner, EmptyState, ErrorState, Gauge, Meter, Panel, Row, Rows, Skeleton, StatStrip, StatTile, TileSkeleton, TokenAmount } from "@/components/ui/Kit";
import { LastRead, Live, LiveDot } from "@/components/ui/Live";
import { StatePill } from "@/components/ui/StatePill";
import { amount } from "@/lib/app/format";
import { useNow } from "@/lib/app/hooks";
import { attention, mirroring, reserveState } from "@/lib/app/overview";
import type { VaultSnapshot, WatcherSnapshot } from "@/lib/app/reads";
import { CONTRACTS } from "@/lib/deployments";
import { AMOUNTS } from "@/lib/facts";
import { VAULT_REASONS, WATCHER_REASONS, type Tone } from "@/lib/reasons";
import { RECORDED_BUY } from "@/lib/facts";
import { vars } from "@/lib/css";
import { Unanswered } from "./OverviewParts";
import styles from "./gallery.module.css";

const E18 = 10n ** 18n;
const lreact = (v: bigint) => `${amount(v, 18, 4).short} lREACT`;
const eth = (v: bigint) => `${amount(v, 18, 6).short} ETH`;
const toneKind = (t: Tone) => (t === "fault" ? "bad" : t === "attention" ? "warn" : "info");

function Block({ id, title, children, note }: { id: string; title: string; children: ReactNode; note?: string }) {
  return (
    <section className={styles.block} aria-labelledby={`${id}-t`}>
      <h2 id={`${id}-t`} className={styles.h2}>
        {title}
      </h2>
      {note && <p className={styles.note}>{note}</p>}
      {children}
    </section>
  );
}

// A worst case: everything the attention list can say, at once, to show the order (faults first) and every wording.
const vaultBad = {
  chain: "base",
  address: CONTRACTS.vault.address as Address,
  enabled: false,
  exitOnly: false,
  owner: "0x0000000000000000000000000000000000000001",
  pendingOwner: "0x0000000000000000000000000000000000000002",
  callbackSender: "0x0000000000000000000000000000000000000003",
  leader: "0x0000000000000000000000000000000000000004",
  ethBalance: E18 / 10_000n,
  ethLowThreshold: E18 / 1_000n,
  proxyDebt: E18 / 100n,
  bases: [{ remote: "0x0000000000000000000000000000000000000005", health: { proxyDebtKnown: false, controls: { breakerTripped: true, drawdownTripped: true } } }],
  missing: [],
} as unknown as VaultSnapshot;
const watcherBad = {
  chain: "lasna",
  address: CONTRACTS.watcher.address as Address,
  paused: false,
  retired: false,
  balance: E18 / 5n,
  reserveLow: E18,
  reserveCritical: (E18 * 4n) / 10n,
  systemDebt: E18 / 50n,
  vault: "0x0000000000000000000000000000000000000006",
  owner: "0x0000000000000000000000000000000000000007",
  pendingOwner: "0x0000000000000000000000000000000000000008",
  leader: "0x0000000000000000000000000000000000000009",
  missing: [],
} as unknown as WatcherSnapshot;

export function StatesGallery() {
  const now = useNow();
  const [n, setN] = useState(0);
  const received = BigInt(AMOUNTS.vaultReceives.replace(".", "")) ;
  const items = attention(vaultBad, watcherBad, { vault: CONTRACTS.vault.address, watcher: CONTRACTS.watcher.address }, { lreact, eth });
  const retired = attention(undefined, { ...watcherBad, retired: true, paused: true, systemDebt: 0n, vault: CONTRACTS.vault.address, owner: undefined, pendingOwner: undefined, leader: undefined } as unknown as WatcherSnapshot, { vault: CONTRACTS.vault.address, watcher: CONTRACTS.watcher.address }, { lreact, eth });

  return (
    <main id="main" className={styles.page}>
      <div className="wrap">
        <p className={styles.eyebrow}>Not the product</p>
        <h1 className={styles.h1}>Every state of every shared component</h1>
        <p className={styles.lede}>
          Each state the app can show, made from the same components as the Overview. Nothing here reads a chain. Every state is a word and a shape, never colour alone.
        </p>

        <Block id="pills" title="State pills" note="A circle is fine, a triangle needs a look, a square is wrong, a ring is neutral or off. Buy and sell colours mean direction only.">
          <div className={styles.row}>
            <StatePill kind="ok">On</StatePill>
            <StatePill kind="warn">Below the low mark</StatePill>
            <StatePill kind="bad">Frozen</StatePill>
            <StatePill kind="info">Exit-only</StatePill>
            <StatePill kind="info" quiet>
              Not latched
            </StatePill>
            <StatePill kind="info" muted>
              Pool cannot fill
            </StatePill>
          </div>
        </Block>

        <Block id="dots" title="Read markers" note="The dot pulses while reads are healthy, becomes a ring when they are older than three intervals, and a square when the latest attempt failed.">
          <div className={styles.row}>
            <span className={styles.cell}>
              <LastRead at={(now || Date.now()) - 2000} everyMs={4000} />
            </span>
            <span className={styles.cell}>
              <LastRead at={(now || Date.now()) - 40000} everyMs={4000} />
            </span>
            <span className={styles.cell}>
              <LastRead at={(now || Date.now()) - 9000} everyMs={4000} failing />
            </span>
            <span className={styles.cell}>
              <LastRead at={null} everyMs={4000} />
            </span>
            <span className={styles.cell}>
              <LastRead at={null} everyMs={4000} failing />
            </span>
            <span className={styles.cell}>
              <LiveDot state="live" /> live <LiveDot state="stale" /> stale <LiveDot state="fail" /> failing <LiveDot state="idle" /> idle
            </span>
          </div>
        </Block>

        <Block id="live" title="A changed number" note="A read that returns a different value crossfades in and gets a 1 px accent underline for 1.2 s (4 s and no fade under reduced motion). Nothing counts up from zero.">
          <div className={styles.row}>
            <span className={styles.big}>
              <Live text={String(n)}>{(4 - n * 0.04).toFixed(2)} lREACT</Live>
            </span>
            <button type="button" className="btn btn-ghost" onClick={() => setN((x) => x + 1)}>
              Simulate a new read
            </button>
          </div>
        </Block>

        <Block id="tiles" title="Stat tiles">
          <StatStrip label="Tile states">
            <StatTile label="Mirroring" value="On" state={<StatePill kind="ok">Buys and sells follow the leader.</StatePill>} foot={<LastRead at={(now || Date.now()) - 3000} everyMs={4000} />} />
            <StatTile label="Mirroring" value="Exit-only" state={<StatePill kind="info">{mirroring({ enabled: true, exitOnly: true })!.text}</StatePill>} />
            <StatTile label="Mirroring" value="Frozen" state={<StatePill kind="bad">{mirroring({ enabled: false, exitOnly: false })!.text}</StatePill>} />
            <StatTile
              label="Watcher reserve"
              value="0.3 lREACT"
              state={
                <>
                  <StatePill kind={reserveState({ balance: (E18 * 3n) / 10n, reserveLow: E18, reserveCritical: (E18 * 4n) / 10n, retired: false })!.kind}>Below the critical mark</StatePill>
                  <Gauge value={(E18 * 3n) / 10n} low={E18} critical={(E18 * 4n) / 10n} label="Reserve, critical" />
                </>
              }
              sub="About 7 more leader swaps at the measured testnet cost."
            />
            <StatTile
              label="Watcher reserve"
              value="0.8 lREACT"
              state={
                <>
                  <StatePill kind="warn">Below the low mark</StatePill>
                  <Gauge value={(E18 * 8n) / 10n} low={E18} critical={(E18 * 4n) / 10n} label="Reserve, low" />
                </>
              }
            />
            <StatTile label="Vault ETH" value="No answer" state={<StatePill kind="bad">Base Sepolia did not answer</StatePill>} sub={<Unanswered source="base" retry={() => undefined} />} />
            <TileSkeleton label="Loading" />
            <StatTile label="Vault ETH" value="Unknown" state={<StatePill kind="warn">The vault did not report this</StatePill>} />
          </StatStrip>
        </Block>

        <Block id="last" title="The last trade" note="Four ways the tile can end up: followed, skipped by a rule, nothing yet, and the explorer failing (the live numbers do not depend on it).">
          <StatStrip label="Last trade states">
            <StatTile label="Last trade" value="Sold" state={<StatePill kind="ok">Followed the leader</StatePill>} sub={<><TokenAmount value={received} decimals={18} symbol="SBA" max={8} /> for 0.00 SBB</>} />
            <StatTile label="Last trade" value="Skipped" state={<StatePill kind="info" muted>Not followed</StatePill>} sub={VAULT_REASONS.InsufficientInventory.text} />
            <StatTile label="Last trade" value="None yet" state={<StatePill kind="info">Nothing mirrored or skipped</StatePill>} sub="This vault has not followed or skipped a leader swap yet." />
            <StatTile label="Last trade" value="Not available" state={<StatePill kind="warn">History is rate limited</StatePill>} sub="Blockscout asked us to wait about 40 s. The live numbers on this page are not affected." foot={<button type="button" className="btn btn-ghost" style={{ minHeight: 34, padding: "0 12px", fontSize: 13 }}>Try again</button>} />
          </StatStrip>
        </Block>

        <Block id="amounts" title="Amounts, chips and meters" note="An amount is never rounded silently: when its short form is cut it is underlined, and the exact value shows on hover and on focus.">
          <div className={styles.cols}>
            <Panel title="Token amounts">
              <Rows>
                <Row label="Cut, exact on hover or focus">
                  <TokenAmount value={received} decimals={18} symbol="SBA" max={8} />
                </Row>
                <Row label="Exact as it is">
                  <TokenAmount value={E18 / 20n} decimals={18} symbol="SBB" />
                </Row>
                <Row label="Smaller than the short form">
                  <TokenAmount value={5n} decimals={18} symbol="SBB" />
                </Row>
                <Row label="Negative (a loss)">
                  <TokenAmount value={-(E18 / 100n)} decimals={18} symbol="SBB" />
                </Row>
                <Row label="No limit">Unlimited</Row>
              </Rows>
            </Panel>
            <Panel title="Chips and meters">
              <div className={styles.chips}>
                <AddressChip address={CONTRACTS.vault.address} chain="base" />
                <AddressChip address={CONTRACTS.watcher.address} chain="lasna" />
                <HashChip hash={RECORDED_BUY[3].hash} chain="base" />
                <Meter ratio={0.2} label="Exposure, low use" />
                <Meter ratio={0.7} label="Exposure, higher use" />
                <Meter ratio={1} tone="warn" label="Exposure, limit reached" />
                <Skeleton h={14} w="70%" />
              </div>
            </Panel>
          </div>
        </Block>

        <Block id="banners" title="Banners">
          <div className={styles.stack}>
            <Banner kind="bad" title="The watcher is retired">A retired watcher never reacts again, so nothing is mirrored. Retiring is permanent.</Banner>
            <Banner kind="warn" title="Only the newest part of this vault's history was read">Its configuration comes from 300 events, and there are more.</Banner>
            <Banner kind="info" title="The vault has a pending owner" action={<button type="button" className="btn btn-ghost">An action</button>}>An ownership transfer was started on the vault and is not accepted yet.</Banner>
            <Banner kind="ok" title="Nothing to do">A banner can also report that something worked.</Banner>
          </div>
        </Block>

        <Block id="attention" title="The needs-attention list" note="Built by the same function the Overview uses, from a made-up worst case: every condition at once, faults first. Then a retired watcher on its own.">
          <div className={styles.stack}>
            {items.map((a) => (
              <Banner key={a.id} kind={a.kind} title={a.title}>
                {a.text}
              </Banner>
            ))}
          </div>
          <div className={styles.stack} style={vars({ marginTop: 16 })}>
            {retired.map((a) => (
              <Banner key={a.id} kind={a.kind} title={a.title}>
                {a.text}
              </Banner>
            ))}
          </div>
        </Block>

        <Block id="empty" title="Empty and error states" note="Each says what happened, what was and was not read or sent, and what to do.">
          <div className={styles.stack}>
            <EmptyState title="No base asset is configured">Nothing can be mirrored until the owner configures one. The vault holds no limits for a base it does not have.</EmptyState>
            <EmptyState title="This base is not active">The vault lists it as removed, so nothing is bought with it. Its limits are not shown.</EmptyState>
            <ErrorState title="That is not an address" meta="0x12" actions={<a className="btn btn-ghost" href="/app/">Open the demo pair</a>}>A vault address is 42 characters: 0x followed by 40 letters and digits. Nothing was read.</ErrorState>
            <ErrorState title="This address is not a Mooch vault on Base Sepolia" meta={CONTRACTS.leader.address} actions={<a className="btn btn-ghost" href="/app/">Open the demo pair</a>}>Base Sepolia answered, and nothing at this address reports a watcher or a leader. Nothing was read beyond that.</ErrorState>
            <ErrorState title="The vault and its watcher do not point at each other" meta={`the watcher is bound to ${CONTRACTS.vault.address}`} actions={<a className="btn btn-ghost" href="/app/">Open the demo pair</a>}>The vault accepts callbacks from one watcher, but that watcher reports a different vault. A pair is only shown when both sides agree.</ErrorState>
            <ErrorState title="No chain is answering" actions={<button type="button" className="btn btn-ghost">Retry all</button>}>
              Every public endpoint failed on its last attempt, so no live number can be shown. Your funds are not affected: this page only reads.
              <br />
              <Unanswered source="unichain" />
              <br />
              <Unanswered source="lasna" />
              <br />
              <Unanswered source="base" />
            </ErrorState>
          </div>
        </Block>

        <Block id="reasons" title="Every reason, in plain words" note="The 21 vault reasons and 2 watcher reasons, from the enums in the contracts. A ring is as set or market, a triangle needs a look, a square is a fault.">
          <div className={styles.reasons}>
            {[...Object.entries(VAULT_REASONS), ...Object.entries(WATCHER_REASONS)].map(([name, r], i) => (
              <div key={name} className={styles.reason}>
                <StatePill kind={toneKind(r.tone)} muted={r.tone === "market"}>
                  {r.label}
                </StatePill>
                <p>{r.text}</p>
                <small>{i < 21 ? "vault" : "watcher"} · {name}</small>
              </div>
            ))}
          </div>
        </Block>
      </div>
    </main>
  );
}
