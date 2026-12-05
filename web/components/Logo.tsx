"use client";

import { useEffect, useRef } from "react";
import { cubicBezier, frames } from "@/lib/anim";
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

const HOP = 0.16; // em, how far the leader jumps on hover
const SLIDE = 0.12; // em, how far the follower slides away from the leader in motion at small sizes
const LARGE = 64; // px; from here up the follower keeps its resting offset and the tether always shows
const DROP = 0.12; // em, how far the follower sits below the leader at rest
const LAG = 0.12; // seconds, the follower starts this much later
const DURATION = 0.5; // seconds, one o's whole move
const ease = cubicBezier(0.45, 0, 0.2, 1);

/** 0 to 1 and back to 0 over one move */
function bell(t: number): number {
  if (t <= 0 || t >= DURATION) return 0;
  const half = DURATION / 2;
  return t < half ? ease(t / half) : 1 - ease((t - half) / half);
}

/**
 * The wordmark.
 *  a: second o in the accent
 *  b: second o as a hollow outline echo
 *  c: second o offset, joined to the first by a thin tether; on hover it lags the first by about 120 ms (the brand mark)
 */
export function Logo({ variant, size, animated = false, decorative = false, id }: Props) {
  const root = useRef<HTMLSpanElement>(null);
  const stop = useRef<(() => void) | null>(null);
  const system = useSystemReduced();
  const reduced = system;

  useEffect(() => () => stop.current?.(), []);

  const large = typeof size === "string" || size >= LARGE;
  const rest = { ly: 0, fy: large ? DROP : 0, fx: 0, gap: large ? 0.3 : 0, tether: large ? 1 : 0 };

  function hover() {
    const el = root.current;
    // /preview can emulate reduced motion with data-motion="reduce" on its root; look for it in the DOM, not through its React context
    if (!animated || reduced || !el || el.closest('[data-motion="reduce"]')) return;
    stop.current?.();
    const set = (ly: number, fy: number, fx: number, tether: number) => {
      el.style.setProperty("--ly", String(ly));
      el.style.setProperty("--fy", String(fy));
      el.style.setProperty("--fx", String(fx));
      el.style.setProperty("--tether", String(tether));
    };
    stop.current = frames((elapsed) => {
      if (elapsed > DURATION + LAG) {
        set(rest.ly, rest.fy, rest.fx, rest.tether);
        return false;
      }
      if (large) {
        // both o's jump; the follower is 120 ms behind
        set(-HOP * bell(elapsed), DROP - HOP * bell(elapsed - LAG), 0, 1);
      } else {
        // the leader rises, the follower drops and slides away 120 ms later, and the tether shows while they move
        const lead = bell(elapsed);
        const follow = bell(elapsed - LAG);
        set(-HOP * lead, DROP * follow, SLIDE * follow, Math.min(1, 1.6 * Math.max(lead, follow)));
      }
    });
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
