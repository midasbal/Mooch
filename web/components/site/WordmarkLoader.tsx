"use client";

import dynamic from "next/dynamic";
import { useEffect, useRef, useState, type ReactNode } from "react";

// The footer wordmark's motion is its own chunk. It loads when the footer is within 600 px of the screen, and never under
// reduced motion. Until then (and always, with no script or reduced motion) the wordmark is the server-rendered one at rest.
const Motion = dynamic(() => import("./WordmarkMotion"), { ssr: false });

export function WordmarkLoader({ children }: { children: ReactNode }) {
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
      { rootMargin: "600px 0px" },
    );
    io.observe(el);
    return () => io.disconnect();
  }, []);

  return (
    <div ref={ref}>
      {children}
      {live ? <Motion /> : null}
    </div>
  );
}
