"use client";

import { useEffect, useRef, type ReactNode } from "react";
import { Spring } from "@/lib/anim";
import styles from "./Beat2.module.css";

// Pinned only where there is room and motion is allowed. Everywhere else the section stays an ordinary stack.
const PIN_QUERY = "(min-width: 900px) and (min-height: 700px) and (prefers-reduced-motion: no-preference)";

// Scroll progress p (0 to 1 through the section) to progress of the trade q (0 to 1): a short hold at each end.
const Q_START = 0.06;
const Q_END = 0.92;
// Where each step begins, in p. Must match the step windows in Beat2.module.css.
const STEP_START = [0, 0.3467, 0.6333];
const CONTROL_ON = 0.9;
const SMOOTH = { stiffness: 180, damping: 30, mass: 0.6 };

const clamp = (v: number, lo: number, hi: number) => Math.min(hi, Math.max(lo, v));

/**
 * The section shell of beat 2. The content is server-rendered and passed in as children.
 * This component only measures scroll and writes four things on the section: --p, --q, --qs and data-active on the
 * current step. It never re-renders React.
 */
export function Beat2Scroll({ children }: { children: ReactNode }) {
  const ref = useRef<HTMLElement>(null);

  useEffect(() => {
    const el = ref.current;
    if (!el) return;
    const mq = window.matchMedia(PIN_QUERY);
    let stopPinned: (() => void) | null = null;

    function pin(root: HTMLElement): () => void {
      root.dataset.pinned = "true";
      const steps = Array.from(root.querySelectorAll<HTMLElement>("[data-step]"));
      const control = root.querySelector<HTMLElement>("[data-control]");
      const spring = new Spring(0, SMOOTH);
      let active = -1;
      let controlOn = false;
      let raf = 0;
      let last = 0;
      let ticking = false;

      const total = () => Math.max(1, root.offsetHeight - window.innerHeight);

      const smooth = (now: number) => {
        const dt = Math.min((now - last) / 1000, 1 / 20);
        last = now;
        spring.step(dt);
        if (spring.settled) {
          spring.value = spring.target;
          raf = 0;
        } else raf = requestAnimationFrame(smooth);
        root.style.setProperty("--qs", spring.value.toFixed(4));
      };

      const read = (first = false) => {
        const top = root.getBoundingClientRect().top;
        const p = clamp(-top / total(), 0, 1);
        const q = clamp((p - Q_START) / (Q_END - Q_START), 0, 1);
        root.style.setProperty("--p", p.toFixed(4));
        root.style.setProperty("--q", q.toFixed(4));
        spring.target = q;
        if (first) {
          spring.value = q;
          root.style.setProperty("--qs", q.toFixed(4));
        } else if (!raf) {
          last = performance.now();
          raf = requestAnimationFrame(smooth);
        }
        const a = p < STEP_START[1] ? 0 : p < STEP_START[2] ? 1 : 2;
        if (a !== active) {
          steps.forEach((s, i) => s.toggleAttribute("data-active", i === a));
          steps[a]?.setAttribute("data-seen", ""); // latched: a highlight inside a step wipes once, the first time its step shows
          active = a;
        }
        const c = p >= CONTROL_ON;
        if (c !== controlOn) {
          control?.toggleAttribute("data-active", c);
          controlOn = c;
        }
      };

      const onScroll = () => {
        if (ticking) return;
        ticking = true;
        requestAnimationFrame(() => {
          ticking = false;
          read();
        });
      };

      // A keyboard user can tab into a step that is not on screen. Take the page to the place where that step is shown.
      const onFocusIn = (e: FocusEvent) => {
        const t = e.target as HTMLElement | null;
        const stepEl = t?.closest<HTMLElement>("[data-step]");
        const inControl = !!t?.closest("[data-control]");
        let targetP: number | null = null;
        if (stepEl) {
          const i = Number(stepEl.dataset.step);
          if (i !== active) targetP = i === 0 ? 0.02 : STEP_START[i] + 0.06;
        } else if (inControl && !controlOn) targetP = 0.96;
        if (targetP === null) return;
        const rootTop = root.getBoundingClientRect().top + window.scrollY;
        // The page scrolls smoothly by default. A focus jump should not animate, so switch that off for this one move.
        const html = document.documentElement;
        html.style.scrollBehavior = "auto";
        window.scrollTo(0, rootTop + targetP * total());
        html.style.removeProperty("scroll-behavior");
        read();
      };

      window.addEventListener("scroll", onScroll, { passive: true });
      window.addEventListener("resize", onScroll);
      root.addEventListener("focusin", onFocusIn);
      read(true);

      return () => {
        window.removeEventListener("scroll", onScroll);
        window.removeEventListener("resize", onScroll);
        root.removeEventListener("focusin", onFocusIn);
        if (raf) cancelAnimationFrame(raf);
        delete root.dataset.pinned;
        for (const v of ["--p", "--q", "--qs"]) root.style.removeProperty(v);
        steps.forEach((s) => {
          s.removeAttribute("data-active");
          s.removeAttribute("data-seen");
        });
        control?.removeAttribute("data-active");
      };
    }

    const sync = () => {
      if (mq.matches && !stopPinned) stopPinned = pin(el);
      else if (!mq.matches && stopPinned) {
        stopPinned();
        stopPinned = null;
      }
    };
    sync();
    mq.addEventListener("change", sync);
    return () => {
      mq.removeEventListener("change", sync);
      stopPinned?.();
    };
  }, []);

  return (
    <section ref={ref} id="recorded-trade" className={styles.root} aria-labelledby="proof-title">
      {children}
    </section>
  );
}
