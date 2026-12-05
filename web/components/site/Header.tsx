"use client";

import { useEffect, useRef, useState } from "react";
import { Logo } from "@/components/Logo";
import styles from "./Header.module.css";

const COMPACT_AFTER = 80; // px scrolled before the pill shrinks
const EXPAND_BELOW = 40; // px from the top at which it expands again (a gap so it does not flicker at the edge)

// docsHref is passed in, so this client component does not pull the deployments module into the browser bundle.
export function Header({ docsHref }: { docsHref: string }) {
  const ref = useRef<HTMLElement>(null);
  const [compact, setCompact] = useState(false);

  useEffect(() => {
    const el = ref.current;
    let frame = 0;
    const focusInside = () => !!el && el.contains(document.activeElement);

    // Keyboard rule: while focus is inside the pill it stays full, so every link can be reached.
    const update = () => {
      frame = 0;
      const y = window.scrollY;
      setCompact((was) => {
        if (focusInside()) return false;
        if (y > COMPACT_AFTER) return true;
        if (y < EXPAND_BELOW) return false;
        return was;
      });
    };
    const onScroll = () => {
      if (!frame) frame = window.requestAnimationFrame(update);
    };
    const onFocusIn = () => setCompact(false);
    const onFocusOut = () => {
      // after focus has moved on, settle to the state the scroll position asks for
      window.requestAnimationFrame(update);
    };

    update();
    window.addEventListener("scroll", onScroll, { passive: true });
    el?.addEventListener("focusin", onFocusIn);
    el?.addEventListener("focusout", onFocusOut);
    return () => {
      window.removeEventListener("scroll", onScroll);
      el?.removeEventListener("focusin", onFocusIn);
      el?.removeEventListener("focusout", onFocusOut);
      if (frame) window.cancelAnimationFrame(frame);
    };
  }, []);

  return (
    <header ref={ref} className={styles.hdr} data-compact={compact ? "true" : "false"}>
      <a href="#top" className={styles.home} aria-label="Mooch, back to the top">
        <Logo variant="c" size={24} animated />
      </a>
      <nav className={styles.nav} aria-label="Sections">
        <a href="#how-it-works">How it works</a>
        <a href="#limits">Limits</a>
        <a href="#faq">FAQ</a>
        <a href={docsHref} target="_blank" rel="noopener noreferrer">
          Docs<span className="sr"> (opens GitHub)</span>
        </a>
      </nav>
      <a href="/app/" className="btn btn-accent">
        Open App
      </a>
    </header>
  );
}
