"use client";

import { useEffect, useRef, useState, type ReactNode } from "react";
import { ago } from "@/lib/app/format";
import { useNow } from "@/lib/app/hooks";
import { useSystemReduced } from "@/lib/useReduced";
import styles from "./ui.module.css";

/**
 * A number that is read from the chain. When a later read returns a different `text`, the new value crossfades in and a 1 px
 * accent underline marks it for 1.2 s (4 s under reduced motion, with no fade, as in APP-plan 5.5). Nothing counts up from zero:
 * the first value appears as it is.
 */
export function Live({ text, children }: { text: string; children?: ReactNode }) {
  const prev = useRef(text);
  const [flash, setFlash] = useState(false);
  const reduced = useSystemReduced();
  useEffect(() => {
    if (prev.current === text) return;
    prev.current = text;
    setFlash(true);
    const t = setTimeout(() => setFlash(false), reduced ? 4000 : 1200);
    return () => clearTimeout(t);
  }, [text, reduced]);
  return (
    <span className={styles.live} data-flash={flash ? "true" : "false"}>
      <span key={text}>{children ?? text}</span>
    </span>
  );
}

export type DotState = "live" | "stale" | "fail" | "idle";

export function LiveDot({ state }: { state: DotState }) {
  return <i className={styles.dot} data-state={state} aria-hidden />;
}

/** "last read 4 s ago", with a dot: pulsing while reads are healthy, a ring when they are old, a square when the last attempt failed. */
export function LastRead({ at, everyMs, failing = false, prefix = "Last read" }: { at: number | null | undefined; everyMs: number; failing?: boolean; prefix?: string }) {
  const now = useNow();
  if (!at) {
    return (
      <span className={styles.lr}>
        <LiveDot state={failing ? "fail" : "idle"} />
        <span>{failing ? `${prefix}: no answer yet` : "Reading…"}</span>
      </span>
    );
  }
  const age = Math.max(0, (now || at) - at);
  const stale = age > everyMs * 3;
  return (
    <span className={styles.lr}>
      <LiveDot state={failing ? "fail" : stale ? "stale" : "live"} />
      <span>
        {prefix} {ago(age)}
        {stale && !failing ? ", older than expected" : ""}
        {failing ? ", the latest attempt failed" : ""}
      </span>
    </span>
  );
}
