"use client";

import { useEffect } from "react";
import { Spring, type SpringConfig } from "@/lib/anim";

// The footer wordmark settles. The leader stays still. The follower starts below the cropped edge and a little to the right,
// with the tether long and steep, and chases its resting place along a spring (about 150 ms of lag), driven by how much of the
// footer is visible. Scrolling back reverses it. Values are in hundredths of an em so the spring's rest test is fine enough.
const SPRING: SpringConfig = { stiffness: 120, damping: 20, mass: 1 };
const REST_FY = 12; // the follower rests slightly lower than the leader at large sizes, as in the logo's own CSS
const DROP = 50; // hundredths of an em below its rest, at the start
const SLIDE = 25; // hundredths of an em to the right, at the start
const FULL_AT = 0.6; // the wordmark is fully settled once 60 percent of the footer is visible

const clamp = (v: number, lo: number, hi: number) => Math.min(hi, Math.max(lo, v));

export default function WordmarkMotion() {
  useEffect(() => {
    const el = document.getElementById("footer-wordmark");
    const footer = el?.closest("footer");
    if (!el || !footer) return;

    const fy = new Spring(REST_FY + DROP, SPRING);
    const fx = new Spring(SLIDE, SPRING);
    let raf = 0;
    let last = 0;
    let ticking = false;

    const draw = () => {
      el.style.setProperty("--fy", (fy.value / 100).toFixed(4));
      el.style.setProperty("--fx", (fx.value / 100).toFixed(4));
    };
    const read = (first = false) => {
      const r = footer.getBoundingClientRect();
      const v = clamp((window.innerHeight - r.top) / Math.max(1, FULL_AT * r.height), 0, 1);
      fy.target = REST_FY + DROP * (1 - v);
      fx.target = SLIDE * (1 - v);
      if (first) {
        fy.value = fy.target;
        fx.value = fx.target;
        draw();
      } else if (!raf) {
        last = performance.now();
        raf = requestAnimationFrame(frame);
      }
    };
    const frame = (now: number) => {
      const dt = Math.min((now - last) / 1000, 1 / 20);
      last = now;
      fy.step(dt);
      fx.step(dt);
      draw();
      if (fy.settled && fx.settled) {
        fy.value = fy.target;
        fx.value = fx.target;
        draw();
        raf = 0;
      } else raf = requestAnimationFrame(frame);
    };
    const onScroll = () => {
      if (ticking) return;
      ticking = true;
      requestAnimationFrame(() => {
        ticking = false;
        read();
      });
    };

    read(true);
    window.addEventListener("scroll", onScroll, { passive: true });
    window.addEventListener("resize", onScroll);
    return () => {
      window.removeEventListener("scroll", onScroll);
      window.removeEventListener("resize", onScroll);
      if (raf) cancelAnimationFrame(raf);
      el.style.removeProperty("--fy");
      el.style.removeProperty("--fx");
    };
  }, []);
  return null;
}
