// Small server-safe building blocks of the app: panels, rows, a meter, banners, empty and error states, stat tiles, skeletons and
// token amounts. Nothing here reads data or holds state.
import type { CSSProperties, ReactNode } from "react";
import { amount } from "@/lib/app/format";
import { Shape, type Kind } from "./StatePill";
import styles from "./ui.module.css";

export function Skeleton({ w = "100%", h = 14, r }: { w?: number | string; h?: number | string; r?: number }) {
  const style: CSSProperties = { width: w, height: h, borderRadius: r };
  return <span className={styles.sk} style={style} aria-hidden />;
}

/** Bone shapes standing where a stat tile will be. */
export function TileSkeleton({ label }: { label: string }) {
  return (
    <div className={styles.tile} aria-busy="true">
      <p className={styles.tileLabel}>{label}</p>
      <Skeleton w="62%" h={30} />
      <Skeleton w="90%" h={13} />
      <Skeleton w="46%" h={13} />
    </div>
  );
}

export function Panel({ title, note, children, id, headingLevel = 2 }: { title?: string; note?: ReactNode; children: ReactNode; id?: string; headingLevel?: 2 | 3 }) {
  const H = `h${headingLevel}` as "h2" | "h3";
  return (
    <section className={styles.panel} aria-labelledby={title && id ? `${id}-t` : undefined} id={id}>
      {title && (
        <div className={styles.panelHead}>
          <H className={styles.panelTitle} id={id ? `${id}-t` : undefined}>
            {title}
          </H>
          {note && <p className={styles.panelNote}>{note}</p>}
        </div>
      )}
      {children}
    </section>
  );
}

export function Rows({ children }: { children: ReactNode }) {
  return <dl className={styles.rows}>{children}</dl>;
}
export function Row({ label, children, hint }: { label: ReactNode; children: ReactNode; hint?: ReactNode }) {
  return (
    <div className={styles.row}>
      <dt>{label}</dt>
      <dd>
        {children}
        {hint && <small>{hint}</small>}
      </dd>
    </div>
  );
}

/** A bar for a ratio (0 to 1). It is drawn by scaling a layer, so updating it costs no layout. */
export function Meter({ ratio, tone, label }: { ratio: number; tone?: "warn" | "bad"; label: string }) {
  const r = Math.min(1, Math.max(0, ratio));
  return (
    <div className={styles.meter} data-tone={tone} role="meter" aria-label={label} aria-valuemin={0} aria-valuemax={100} aria-valuenow={Math.round(r * 100)}>
      <div className={styles.meterFill} style={{ transform: `scaleX(${r})` }} />
    </div>
  );
}

/** A message with a state shape: wrong network, a paused watcher, a rate limit. `role=alert` only for a fault. */
export function Banner({ kind, title, children, action }: { kind: Kind; title: string; children?: ReactNode; action?: ReactNode }) {
  return (
    <div className={styles.banner} data-kind={kind} role={kind === "bad" ? "alert" : "status"}>
      <Shape kind={kind} />
      <h3>{title}</h3>
      {children && <p>{children}</p>}
      {action && <div className={styles.act}>{action}</div>}
    </div>
  );
}

export function EmptyState({ title, children, actions }: { title: string; children?: ReactNode; actions?: ReactNode }) {
  return (
    <div className={styles.state} data-kind="empty">
      <h3>{title}</h3>
      {children && <p>{children}</p>}
      {actions && <div className={styles.actions}>{actions}</div>}
    </div>
  );
}

/** What failed, where, what was and was not changed, and a way to try again. `meta` names the endpoint and the last good read. */
export function ErrorState({ title, children, meta, actions }: { title: string; children?: ReactNode; meta?: ReactNode; actions?: ReactNode }) {
  return (
    <div className={styles.state} data-kind="error" role="alert">
      <h3>{title}</h3>
      {children && <p>{children}</p>}
      {meta && <p className={styles.meta}>{meta}</p>}
      {actions && <div className={styles.actions}>{actions}</div>}
    </div>
  );
}

/** Never rounds silently: the short form is underlined when it is cut, and the full precision shows on hover and on focus. */
export function TokenAmount({ value, decimals, symbol, max = 6 }: { value: bigint; decimals: number; symbol?: string; max?: number }) {
  const a = amount(value, decimals, max);
  return (
    <>
      <span className={styles.amt} data-trimmed={a.trimmed ? "true" : undefined} data-full={a.trimmed ? `${a.full}${symbol ? ` ${symbol}` : ""}` : undefined} tabIndex={a.trimmed ? 0 : undefined}>
        {a.short}
        {a.trimmed && <span className="sr"> (exactly {a.full})</span>}
      </span>
      {symbol ? ` ${symbol}` : ""}
    </>
  );
}

export function StatStrip({ children, label }: { children: ReactNode; label: string }) {
  return (
    <div className={styles.strip} role="group" aria-label={label}>
      {children}
    </div>
  );
}

export function StatTile({
  label,
  value,
  sub,
  state,
  foot,
}: {
  label: string;
  value: ReactNode;
  sub?: ReactNode;
  state?: ReactNode;
  foot?: ReactNode;
}) {
  return (
    <div className={styles.tile}>
      <p className={styles.tileLabel}>{label}</p>
      <p className={styles.tileValue}>{value}</p>
      {state}
      {sub && <p className={styles.tileSub}>{sub}</p>}
      {foot && <div className={styles.tileFoot}>{foot}</div>}
    </div>
  );
}

export { styles as uiStyles };

/**
 * The reserve bar with its two marks. Its right end is the larger of the balance and three times the low mark, so the marks sit
 * where they are on the same scale as the balance. Drawn by scaling a layer.
 */
export function Gauge({ value, low, critical, label }: { value: bigint; low?: bigint; critical?: bigint; label: string }) {
  const top = [value, (low ?? 0n) * 3n].reduce((a, b) => (a > b ? a : b), 1n);
  const pos = (v: bigint) => Number((v * 10_000n) / top) / 100;
  const tone = critical && value < critical ? "bad" : low && value < low ? "warn" : undefined;
  return (
    <div className={styles.gauge}>
      <Meter ratio={Number((value * 10_000n) / top) / 10_000} tone={tone} label={label} />
      {critical !== undefined && critical > 0n && <i className={styles.tick} style={{ left: `${pos(critical)}%` }} title="critical mark" aria-hidden />}
      {low !== undefined && low > 0n && <i className={styles.tick} style={{ left: `${pos(low)}%` }} title="low mark" aria-hidden />}
    </div>
  );
}
