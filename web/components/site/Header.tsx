"use client";

import { useEffect, useRef, useState } from "react";
import { Logo } from "@/components/Logo";
import { REPO_URL } from "@/lib/deployments";
import styles from "./Header.module.css";

const START_HIDING_AT = 80; // px scrolled before the header may hide
const DIRECTION_THRESHOLD = 12; // px of travel in one direction before it reacts

export function Header() {
  const ref = useRef<HTMLElement>(null);
  const [hidden, setHidden] = useState(false);

  useEffect(() => {
    let lastY = window.scrollY;
    let travel = 0; // signed distance since the direction last changed
    let frame = 0;

    const focusInside = () => !!ref.current && ref.current.contains(document.activeElement);

    const update = () => {
      frame = 0;
      const y = window.scrollY;
      const dy = y - lastY;
      lastY = y;
      if (dy === 0) return;
      if (Math.sign(dy) !== Math.sign(travel)) travel = 0;
      travel += dy;

      if (y <= START_HIDING_AT || focusInside()) {
        setHidden(false);
        travel = 0;
        return;
      }
      if (travel >= DIRECTION_THRESHOLD) setHidden(true);
      else if (travel <= -DIRECTION_THRESHOLD) setHidden(false);
    };

    const onScroll = () => {
      if (!frame) frame = window.requestAnimationFrame(update);
    };
    const onFocusIn = () => setHidden(false);

    window.addEventListener("scroll", onScroll, { passive: true });
    const el = ref.current;
    el?.addEventListener("focusin", onFocusIn);
    return () => {
      window.removeEventListener("scroll", onScroll);
      el?.removeEventListener("focusin", onFocusIn);
      if (frame) window.cancelAnimationFrame(frame);
    };
  }, []);

  return (
    <header ref={ref} className={styles.hdr} data-hidden={hidden ? "true" : "false"}>
      <a href="#top" className={styles.home} aria-label="Mooch, back to the top">
        <Logo variant="c" size={24} animated />
      </a>
      <nav className={styles.nav} aria-label="Sections">
        <a href="#how-it-works">How it works</a>
        <a href="#limits">Limits</a>
        <a href={REPO_URL} target="_blank" rel="noopener noreferrer">
          Docs<span className="sr"> (opens GitHub)</span>
        </a>
      </nav>
      <NetworkPill />
      <a href="#recorded-trade" className="btn btn-accent">
        <span className={styles.long}>See a recorded trade</span>
        <span className={styles.short}>Recorded trade</span>
      </a>
    </header>
  );
}

function NetworkPill() {
  return (
    <div className={styles.net} role="group" aria-label="Network">
      <span className={`${styles.opt} ${styles.on}`} aria-current="true">
        <i aria-hidden />
        Testnet
      </span>
      <button
        type="button"
        className={`${styles.opt} ${styles.off}`}
        aria-disabled="true"
        aria-describedby="net-tip"
        title="Mainnet is planned"
        onClick={(e) => e.preventDefault()}
      >
        Mainnet
      </button>
      <span id="net-tip" role="tooltip" className={styles.tip}>
        Mainnet is planned
      </span>
    </div>
  );
}
