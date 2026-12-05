"use client";

import dynamic from "next/dynamic";
import { useEffect, useRef, useState, type ReactNode } from "react";
import styles from "./Enter.module.css";

// The live stage is a separate chunk. It loads when the section is within 800 px of the screen, and never under reduced motion.
const Stage = dynamic(() => import("./EnterStage"), { ssr: false });

export function EnterRings({ children }: { children: ReactNode }) {
  const ref = useRef<HTMLDivElement>(null);
  const [live, setLive] = useState(false);

  useEffect(() => {
    const el = ref.current;
    if (!el || window.matchMedia("(prefers-reduced-motion: reduce)").matches) return;
    const io = new IntersectionObserver(
      ([entry]) => {
        if (entry.isIntersecting) {
          setLive(true);
          io.disconnect();
        }
      },
      { rootMargin: "800px 0px" },
    );
    io.observe(el);
    return () => io.disconnect();
  }, []);

  // The still frame stays underneath, so nothing is blank while the chunk loads.
  return (
    <div ref={ref} className={styles.rings}>
      {live ? null : children}
      {live ? <Stage /> : null}
    </div>
  );
}
