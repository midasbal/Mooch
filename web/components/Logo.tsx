"use client";

import { useEffect, useRef } from "react";
import { cubicBezier, frames } from "@/lib/anim";
import { usePreviewOptional } from "@/lib/preview/preview";
import { useSystemReduced } from "@/lib/useReduced";
import styles from "./Logo.module.css";

export type LogoVariant = "a" | "b" | "c";

interface Props {
  variant: LogoVariant;
  /** font size in px; the wordmark scales with it */
  size: number;
  /** variant c only: the second o lags the first on hover */
  animated?: boolean;
}

const HOP = 0.16; // em, how far both o's jump on hover
const DROP = 0.12; // em, how far the follower sits below the leader at rest
const LAG = 0.12; // seconds, the follower starts this much later
const DURATION = 0.5; // seconds, one o's whole move
const ease = cubicBezier(0.45, 0, 0.2, 1);

function hopAt(t: number): number {
  if (t <= 0 || t >= DURATION) return 0;
  const half = DURATION / 2;
  const h = t < half ? ease(t / half) : 1 - ease((t - half) / half);
  return -HOP * h;
}

/**
 * The wordmark.
 *  a: second o in the accent
 *  b: second o as a hollow outline echo
 *  c: second o offset, joined to the first by a thin tether; on hover it lags the first by about 120 ms (the brand mark)
 */
export function Logo({ variant, size, animated = false }: Props) {
  const root = useRef<HTMLSpanElement>(null);
  const stop = useRef<(() => void) | null>(null);
  const system = useSystemReduced();
  const preview = usePreviewOptional();
  const reduced = system || !!preview?.reduced;

  useEffect(() => () => stop.current?.(), []);

  function hover() {
    const el = root.current;
    if (!animated || reduced || !el) return;
    stop.current?.();
    stop.current = frames((elapsed) => {
      el.style.setProperty("--ly", String(hopAt(elapsed)));
      el.style.setProperty("--fy", String(DROP + hopAt(elapsed - LAG)));
      if (elapsed > DURATION + LAG) {
        el.style.removeProperty("--ly");
        el.style.removeProperty("--fy");
        return false;
      }
    });
  }

  if (variant === "c") {
    return (
      <span ref={root} className={`${styles.logo} ${styles.c}`} style={{ fontSize: size }} role="img" aria-label="Mooch" onPointerEnter={hover}>
        <span aria-hidden>M</span>
        <span aria-hidden className={styles.lo}>
          o
        </span>
        <span aria-hidden className={styles.gap}>
          <span className={styles.tether} />
        </span>
        <span aria-hidden className={styles.fo}>
          o
        </span>
        <span aria-hidden>ch</span>
      </span>
    );
  }
  return (
    <span className={styles.logo} style={{ fontSize: size }} role="img" aria-label="Mooch">
      <span aria-hidden>M</span>
      <span aria-hidden>o</span>
      <span aria-hidden className={variant === "a" ? styles.o2a : styles.o2b}>
        o
      </span>
      <span aria-hidden>ch</span>
    </span>
  );
}
