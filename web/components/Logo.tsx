"use client";

import { useEffect, useRef } from "react";
import { vars } from "@/lib/css";
import { useSystemReduced } from "@/lib/useReduced";
import styles from "./Logo.module.css";

export type LogoVariant = "a" | "b" | "c";

interface Props {
  variant: LogoVariant;
  /** font size in px, or a CSS length such as "min(26vw, 22rem)" for a fluid size; the wordmark scales with it */
  size: number | string;
  /** variant c only: the second o lags the first on hover */
  animated?: boolean;
  /** decorative copies (the giant footer wordmark) are hidden from assistive technology */
  decorative?: boolean;
  id?: string;
}

const LARGE = 64; // px; from here up the follower keeps its resting offset and the tether always shows
const DROP = 0.12; // em, how far the follower sits below the leader at rest at large sizes

/**
 * The wordmark.
 *  a: second o in the accent
 *  b: second o as a hollow outline echo
 *  c: second o offset, joined to the first by a thin tether; on hover it lags the first by about 120 ms (the brand mark)
 */
export function Logo({ variant, size, animated = false, decorative = false, id }: Props) {
  const root = useRef<HTMLSpanElement>(null);
  const stop = useRef<(() => void) | null>(null);
  const loading = useRef(false);
  const system = useSystemReduced();
  const reduced = system;

  useEffect(() => () => stop.current?.(), []);

  const large = typeof size === "string" || size >= LARGE;
  const rest = { ly: 0, fy: large ? DROP : 0, fx: 0, gap: large ? 0.3 : 0, tether: large ? 1 : 0 };

  async function hover() {
    const el = root.current;
    // /preview can emulate reduced motion with data-motion="reduce" on its root; look for it in the DOM, not through its React context
    if (!animated || reduced || !el || el.closest('[data-motion="reduce"]')) return;
    // The animation is its own chunk, fetched on the first hover. Its timeline starts when it is ready, so the lag is unchanged.
    // Further hovers that arrive while it is loading are ignored, so the first one does not play twice.
    if (loading.current) return;
    loading.current = true;
    try {
      const motion = await import("@/lib/logoMotion");
      stop.current?.();
      stop.current = motion.playHover(el, large, rest);
    } finally {
      loading.current = false;
    }
  }

  if (variant === "c") {
    return (
      <span
        ref={root}
        id={id}
        className={`${styles.logo} ${styles.c}`}
        style={{ fontSize: size, ...vars({ "--fy": rest.fy, "--gapw": rest.gap, "--tether": rest.tether }) }}
        {...(decorative ? { "aria-hidden": true } : { role: "img", "aria-label": "Mooch" })}
        onPointerEnter={hover}
      >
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
