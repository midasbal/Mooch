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
    // Accent highlights (components/Highlight.tsx) wipe in once, when they come into view.
    const marks = Array.from(document.querySelectorAll<HTMLElement>("[data-hlmark]")).filter(
      (e) => e.getBoundingClientRect().top > window.innerHeight * 0.92,
    );
    const hio = new IntersectionObserver(
      (entries) => {
        for (const entry of entries) {
          if (!entry.isIntersecting) continue;
          (entry.target as HTMLElement).dataset.hl = "in";
          hio.unobserve(entry.target);
        }
      },
      { threshold: 0.5 },
    );
    for (const m of marks) {
      m.dataset.hl = "pre";
      hio.observe(m);
    }
    if (!below.length) return () => hio.disconnect();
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
    return () => {
      io.disconnect();
      hio.disconnect();
    };
  }, []);
  return null;
}
