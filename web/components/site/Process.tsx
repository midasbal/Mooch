"use client";

import { useEffect, useRef } from "react";
import { vars } from "@/lib/css";
import styles from "./Process.module.css";

// The loop in words. Each row is backed by a receipt in the next section.
const ROWS = [
  "Leader swap seen on Unichain",
  "Both transfers paired on Reactive",
  "Callback delivered to Base",
  "Checked against your limits",
  "Traded in your vault, or skipped with a reason",
];
const STEP = 0.17; // progress between one row starting and the next

const clamp = (v: number, lo: number, hi: number) => Math.min(hi, Math.max(lo, v));

/**
 * Progress u is 0 when the card's top edge is 85 percent of the way down the screen and 1 when the card's centre reaches the
 * middle of the screen. Not pinned, not a timer: scrolling back reverses it. Writes one custom property, never re-renders.
 */
export function Process({ recordedDate }: { recordedDate: string }) {
  const ref = useRef<HTMLDivElement>(null);

  useEffect(() => {
    const el = ref.current;
    if (!el || window.matchMedia("(prefers-reduced-motion: reduce)").matches) return;
    let ticking = false;
    const read = () => {
      ticking = false;
      const r = el.getBoundingClientRect();
      const ih = window.innerHeight;
      const start = 0.85 * ih;
      const end = 0.5 * ih - r.height / 2;
      el.style.setProperty("--u", clamp((start - r.top) / Math.max(1, start - end), 0, 1).toFixed(4));
    };
    const onScroll = () => {
      if (!ticking) {
        ticking = true;
        requestAnimationFrame(read);
      }
    };
    read();
    window.addEventListener("scroll", onScroll, { passive: true });
    window.addEventListener("resize", onScroll);
    return () => {
      window.removeEventListener("scroll", onScroll);
      window.removeEventListener("resize", onScroll);
      el.style.removeProperty("--u");
    };
  }, []);

  return (
    <div ref={ref} className={styles.clean}>
      <p className={styles.tag}>With Mooch, on testnet</p>
      <ul className={styles.rows}>
        {ROWS.map((text, i) => (
          <li
            key={text}
            className={`${styles.row} ${i === 0 ? styles.first : ""} ${i === ROWS.length - 1 ? styles.last : ""}`}
            style={vars({ "--s": (i * STEP).toFixed(3) })}
          >
            <span className={`${styles.seg} ${styles.up}`} aria-hidden>
              <i />
            </span>
            <span className={`${styles.seg} ${styles.down}`} aria-hidden>
              <i />
            </span>
            <span className={styles.mark} aria-hidden>
              <span className={styles.pending} />
              <span className={styles.done}>
                <svg viewBox="0 0 12 12" focusable="false">
                  <path d="M2.2 6.4 4.8 9 9.8 3.2" />
                </svg>
              </span>
            </span>
            <span className={styles.text}>{text}</span>
          </li>
        ))}
      </ul>
      <p className={styles.after}>A recorded testnet trade follows ({recordedDate}).</p>
    </div>
  );
}
