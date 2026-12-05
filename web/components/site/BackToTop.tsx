"use client";

import { useEffect, useRef } from "react";
import styles from "./BackToTop.module.css";

const REDUCED_MOTION = "(prefers-reduced-motion: reduce)";

export function BackToTop() {
  const btn = useRef<HTMLButtonElement>(null);

  useEffect(() => {
    const el = btn.current;
    if (!el) return;
    const sentinel = el.previousElementSibling as HTMLElement | null;
    const footer = document.querySelector("footer");

    // Visible once the page has scrolled about one viewport: the sentinel sits one viewport below the top, so it has left
    // the screen, upwards, exactly then.
    const showIo = new IntersectionObserver(([e]) => {
      el.dataset.show = String(!e.isIntersecting && e.boundingClientRect.top < 0);
    });
    if (sentinel) showIo.observe(sentinel);

    // Over the orange footer the accent would vanish, so the button turns ink. The footer counts as behind the button while it
    // reaches into the bottom sixth of the screen, where the button sits.
    const toneIo = footer
      ? new IntersectionObserver(([e]) => {
          el.dataset.tone = e.isIntersecting ? "ink" : "accent";
        }, { rootMargin: "-84% 0px 0px 0px" })
      : null;
    if (footer) toneIo?.observe(footer);

    // Where scroll-driven animations are missing, drive the ring from the scroll position. The scrollable distance is measured
    // on resize, not in the scroll path.
    let stop = () => {};
    if (!CSS.supports("animation-timeline", "scroll()")) {
      let max = 1;
      let ticking = false;
      const measure = () => {
        max = Math.max(1, document.documentElement.scrollHeight - window.innerHeight);
      };
      const paint = () => {
        ticking = false;
        el.style.setProperty("--p", String(Math.min(1, window.scrollY / max)));
      };
      const onScroll = () => {
        if (!ticking) {
          ticking = true;
          requestAnimationFrame(paint);
        }
      };
      measure();
      paint();
      const ro = new ResizeObserver(measure);
      ro.observe(document.documentElement);
      window.addEventListener("scroll", onScroll, { passive: true });
      stop = () => {
        ro.disconnect();
        window.removeEventListener("scroll", onScroll);
      };
    }
    return () => {
      showIo.disconnect();
      toneIo?.disconnect();
      stop();
    };
  }, []);

  // Scrolls to the top (smoothly, or at once under reduced motion: the stylesheet decides), then puts keyboard focus on the page's
  // first control, the logo link in the header, so a keyboard user lands at the top and not where the button was.
  function toTop() {
    window.scrollTo(0, 0);
    const focusTop = () => (document.querySelector("header a") as HTMLElement | null)?.focus({ preventScroll: true });
    if (window.matchMedia(REDUCED_MOTION).matches) return focusTop();
    const t0 = performance.now();
    const wait = () => {
      if (window.scrollY <= 1 || performance.now() - t0 > 1800) focusTop();
      else requestAnimationFrame(wait);
    };
    requestAnimationFrame(wait);
  }

  return (
    <>
      <span className={styles.sentinel} aria-hidden />
      <button ref={btn} type="button" className={styles.btt} data-show="false" data-tone="accent" aria-label="Back to top" onClick={toTop}>
        <svg className={styles.ring} viewBox="0 0 48 48" aria-hidden focusable="false">
          <circle className={styles.track} cx="24" cy="24" r="23" />
          <circle className={styles.fill} cx="24" cy="24" r="23" pathLength="1" />
        </svg>
        <span className={styles.disc}>
          <svg className={styles.arrow} viewBox="0 0 16 16" aria-hidden focusable="false">
            <path d="M8 13V3M3.5 7.5 8 3l4.5 4.5" />
          </svg>
        </span>
      </button>
    </>
  );
}
