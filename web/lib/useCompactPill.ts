"use client";

import { useEffect, useState, type RefObject } from "react";

const COMPACT_AFTER = 80; // px scrolled before the pill shrinks
const EXPAND_BELOW = 40; // px from the top at which it expands again (a gap so it does not flicker at the edge)

/**
 * The app pill's compact rule: after about 80 px of scroll it compacts, near the top it expands, and while keyboard focus is
 * inside it it stays full so every link can be reached. It is the same rule as the landing header's. The landing keeps its own
 * copy in components/site/Header.tsx, so that sharing a module with the app cannot change the landing's bundle.
 */
export function useCompactPill(ref: RefObject<HTMLElement | null>): boolean {
  const [compact, setCompact] = useState(false);

  useEffect(() => {
    const el = ref.current;
    let frame = 0;
    const focusInside = () => !!el && el.contains(document.activeElement);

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
  }, [ref]);

  return compact;
}
