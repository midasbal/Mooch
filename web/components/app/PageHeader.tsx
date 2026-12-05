"use client";

import { usePathname } from "next/navigation";
import type { ReactNode } from "react";
import { Highlight } from "@/components/Highlight";
import { LastRead } from "@/components/ui/Live";
import { Popover } from "@/components/ui/Popover";
import { Shape } from "@/components/ui/StatePill";
import { useSourceHealth, type SourceId } from "@/lib/app/health";
import { forget, appHref, usePair, useRemembered, useVaultParam, useNow } from "@/lib/app/hooks";
import { endpoints } from "@/lib/app/clients";
import { ago } from "@/lib/app/format";
import { DEMO, TEST } from "@/lib/app/pairs";
import { BASE_MS } from "@/lib/app/poll";
import { CHAINS, type ChainKey } from "@/lib/deployments";
import { BLOCKSCOUT_API } from "@/lib/registry";
import { shortAddr } from "@/lib/css";
import { vars } from "@/lib/css";
import styles from "./shell.module.css";

const Caret = () => (
  <svg className={styles.caret} viewBox="0 0 10 10" aria-hidden focusable="false">
    <path d="M1.5 3.5 5 7l3.5-3.5" fill="none" stroke="currentColor" strokeWidth="1.6" strokeLinecap="round" strokeLinejoin="round" />
  </svg>
);

function PairSelector() {
  const vault = useVaultParam();
  const pathname = usePathname() ?? "/app/";
  const { resolution } = usePair();
  const remembered = useRemembered();
  const pair = resolution?.state === "ok" ? resolution.pair : null;
  const current = pair ? pair.label : vault ? "Checking vault…" : DEMO.label;
  const leader = pair ? pair.leader : DEMO.leader;

  return (
    <Popover
      panelLabel="Choose a pair to follow"
      buttonClassName={styles.trigger}
      button={
        <>
          <span>
            <b>{current}</b>
            <span className="muted-small"> following {shortAddr(leader)} on Unichain</span>
          </span>
          <Caret />
        </>
      }
    >
      <p className={styles.popTitle}>Pairs</p>
      <ul className={styles.list}>
        <li>
          <a href={pathname} aria-current={!vault ? "true" : undefined}>
            {DEMO.label}
            <small>{shortAddr(DEMO.vault)} on Base, the one the project runs</small>
          </a>
          <span />
        </li>
        <li>
          <a href={appHref(pathname, TEST.vault)} aria-current={vault?.toLowerCase() === TEST.vault.toLowerCase() ? "true" : undefined}>
            {TEST.label}
            <small>{shortAddr(TEST.vault)} on Base, for trying owner actions</small>
          </a>
          <span />
        </li>
        {remembered.map((r) => (
          <li key={r.vault}>
            <a href={appHref(pathname, r.vault)} aria-current={vault?.toLowerCase() === r.vault.toLowerCase() ? "true" : undefined}>
              {r.label}
              <small>{r.vault}</small>
            </a>
            <button type="button" className={styles.forget} onClick={() => forget(r.vault)} aria-label={`Forget ${r.label}`}>
              Forget
            </button>
          </li>
        ))}
      </ul>
      <form className={styles.openForm} action={pathname} method="get">
        <label htmlFor="open-vault">Open another vault on Base Sepolia</label>
        <div className={styles.row}>
          <input id="open-vault" name="vault" placeholder="0x…" autoComplete="off" spellCheck={false} inputMode="text" pattern="0[xX][0-9a-fA-F]{40}" title="A 42-character address starting with 0x" required />
          <button type="submit" className="btn btn-ghost">
            Open
          </button>
        </div>
      </form>
      <p className={styles.popNote}>The app reads the vault and the watcher it names, and opens the pair only if each points at the other. Addresses you open are remembered in this browser only.</p>
    </Popover>
  );
}

function SourceRow({ id, name, hosts, everyMs }: { id: SourceId; name: string; hosts: string[]; everyMs: number }) {
  const h = useSourceHealth(id);
  const now = useNow();
  const failing = h.error !== null;
  const stale = !!h.lastOkAt && now - h.lastOkAt > everyMs * 3;
  const kind = failing ? "bad" : stale ? "warn" : h.lastOkAt ? "ok" : "info";
  return (
    <li>
      <span className={styles.name}>
        <span style={{ color: `var(--${kind})`, display: "inline-flex" }}>
          <Shape kind={kind} />
        </span>
        {name}
      </span>
      <p className={styles.detail}>{h.lastHost ?? hosts.join(" or ")}</p>
      <p className={styles.err}>
        {failing
          ? `No answer from ${h.triedHosts.join(", ") || hosts.join(", ")}. ${h.lastOkAt ? `Last good read ${ago(now - h.lastOkAt)}.` : "Nothing read yet."}`
          : h.lastOkAt
            ? `Last read ${ago(now - h.lastOkAt)}`
            : "Not read yet"}
      </p>
    </li>
  );
}

/** Whose servers are being asked: the visitor's IP address reaches each of them. */
function ReadingFrom() {
  const chainRow = (k: ChainKey, every: number) => ({ id: k as SourceId, name: CHAINS[k].name, hosts: endpoints(k).map((e) => e.host), everyMs: every });
  const rows = [chainRow("base", BASE_MS.base), chainRow("lasna", BASE_MS.lasna), chainRow("unichain", BASE_MS.unichain)];
  return (
    <Popover panelLabel="Where the numbers come from" buttonClassName={styles.trigger} button={<><span>Reading from</span><Caret /></>} align="right">
      <p className={styles.popTitle}>Reading from</p>
      <ul className={styles.sources}>
        {rows.map((r) => (
          <SourceRow key={r.id} {...r} />
        ))}
        <SourceRow id="blockscout" name="Blockscout (history only)" hosts={[new URL(BLOCKSCOUT_API.base!).host]} everyMs={5 * 60_000} />
      </ul>
      <p className={styles.popNote}>
        Public endpoints, asked straight from your browser, so each sees your IP address. Your wallet is never used for reading. Nothing here is sent anywhere else.
      </p>
    </Popover>
  );
}

/**
 * The in-app page header (APP-plan 2.1): a serif italic label, a large heading with the landing's blur reveal and one highlight, and
 * a thin status line. Blur is only here, never on data.
 */
/** One line of the heading. An object puts the accent highlight on `mark` (one per heading; the copy lint enforces it). */
export type HeaderLine = string | { before?: string; mark: string; after?: string };

export function PageHeader({
  label,
  lines,
  readAt,
  everyMs,
  failing,
  status,
  neutralPair,
}: {
  label: string;
  lines: HeaderLine[];
  /** when the page's data was last read, and how often it is read */
  readAt?: number | null;
  everyMs?: number;
  failing?: boolean;
  status?: ReactNode;
  /** the setup wizard has no pair yet: a neutral label replaces the pair selector */
  neutralPair?: boolean;
}) {
  return (
    <div className={styles.ph}>
      <p className={`${styles.phLabel} reveal`}>{label}</p>
      <h1 className={styles.phTitle}>
        {lines.map((l, i) => (
          <span key={i} className={`reveal ${styles.line}`} style={vars({ "--i": i + 1 })}>
            {typeof l === "string" ? (
              l
            ) : (
              <>
                {l.before}
                <Highlight>{l.mark}</Highlight>
                {l.after}
              </>
            )}
          </span>
        ))}
      </h1>
      <div className={`${styles.status} reveal-soft`} style={vars({ "--d": "900ms" })}>
        {neutralPair ? <span className={styles.statusItem}><b>New pair</b> <span className="muted-small">chosen in step 1</span></span> : <PairSelector />}
        {everyMs !== undefined && (
          <span className={styles.statusItem}>
            <LastRead at={readAt} everyMs={everyMs} failing={failing} />
          </span>
        )}
        {status}
        <ReadingFrom />
      </div>
    </div>
  );
}
