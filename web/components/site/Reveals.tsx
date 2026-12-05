"use client";

import { useEffect } from "react";

/**
 * Below-the-fold reveals, once per element. Anything on screen at load, and everything without script, stays visible:
 * only elements that start off screen are marked pre, then in when a quarter of them has entered the viewport.
 * Blur is only on headings (data-reveal="blur"), never on data. Skipped under reduced motion.
 */
export function Reveals() {
  useEffect(() => {
    if (window.matchMedia("(prefers-reduced-motion: reduce)").matches) return;
    const items = Array.from(document.querySelectorAll<HTMLElement>("[data-reveal]"));
    const below = items.filter((e) => e.getBoundingClientRect().top > window.innerHeight * 0.92);
    if (!below.length) return;
    const io = new IntersectionObserver(
      (entries) => {
        for (const entry of entries) {
          if (!entry.isIntersecting) continue;
          (entry.target as HTMLElement).dataset.rv = "in";
          io.unobserve(entry.target);
        }
      },
      { threshold: 0.25 },
    );
    for (const e of below) {
      e.dataset.rv = "pre";
      io.observe(e);
    }
    return () => io.disconnect();
  }, []);
  return null;
}
