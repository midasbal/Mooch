"use client";

import { useEffect, useLayoutEffect, useRef, useState } from "react";
import { animate, motion, useMotionValue, type MotionValue } from "motion/react";
import { usePreview } from "@/lib/preview";

export type LogoVariant = "a" | "b" | "c";

interface Props {
  variant: LogoVariant;
  /** font size in px; the wordmark scales with it */
  size: number;
  animated?: boolean;
}

/**
 * The wordmark. The first o is the leader, the second o is the follower.
 *  a: second o in the accent
 *  b: second o as a hollow outline echo
 *  c: second o offset, joined to the first by a thin tether; on hover it lags the first by about 120 ms
 */
export function Logo({ variant, size, animated = false }: Props) {
  if (variant === "c") return <LogoTether size={size} animated={animated} />;
  return (
    <span className="logo" style={{ fontSize: size }} role="img" aria-label="Mooch">
      <span aria-hidden>M</span>
      <span aria-hidden>o</span>
      <span aria-hidden className={variant === "a" ? "o2-a" : "o2-b"}>
        o
      </span>
      <span aria-hidden>ch</span>
    </span>
  );
}

const LAG_SECONDS = 0.12;

function LogoTether({ size, animated }: { size: number; animated: boolean }) {
  const { reduced } = usePreview();
  const box = useRef<HTMLSpanElement>(null);
  const lead = useRef<HTMLSpanElement>(null);
  const follow = useRef<HTMLSpanElement>(null);
  const base = useRef<HTMLElement>(null);
  const line = useRef<SVGLineElement>(null);
  const [geo, setGeo] = useState({ x1: 0, x2: 0, y: 0, w: 0, h: 0 });

  const drop = size * 0.12; // the follower sits slightly lower than the leader
  const hop = size * 0.16; // how far both o's jump on hover
  const ly = useMotionValue(0);
  const fy = useMotionValue(drop);

  // Measure with offsetLeft and friends, which ignore transforms, so a running hover cannot skew the numbers.
  useLayoutEffect(() => {
    const measure = () => {
      const b = box.current;
      const l = lead.current;
      const f = follow.current;
      const r = base.current;
      if (!b || !l || !f || !r) return;
      setGeo({
        x1: l.offsetLeft + l.offsetWidth - size * 0.03,
        x2: f.offsetLeft + size * 0.03,
        y: r.offsetTop - size * 0.27,
        w: b.offsetWidth,
        h: b.offsetHeight,
      });
    };
    measure();
    const ro = new ResizeObserver(measure);
    if (box.current) ro.observe(box.current);
    void document.fonts?.ready.then(measure);
    return () => ro.disconnect();
  }, [size]);

  // Draw the tether between the two o's, following both motion values.
  useEffect(() => {
    const draw = () => {
      const el = line.current;
      if (!el) return;
      el.setAttribute("x1", String(geo.x1));
      el.setAttribute("x2", String(geo.x2));
      el.setAttribute("y1", String(geo.y + ly.get()));
      el.setAttribute("y2", String(geo.y + fy.get()));
    };
    draw();
    const a = ly.on("change", draw);
    const b = fy.on("change", draw);
    return () => {
      a();
      b();
    };
  }, [geo, ly, fy]);

  function hover() {
    if (!animated || reduced) return;
    const ease = [0.45, 0, 0.2, 1] as const;
    animate(ly, [0, -hop, 0], { duration: 0.5, ease });
    animate(fy, [drop, drop - hop, drop], { duration: 0.5, ease, delay: LAG_SECONDS });
  }

  return (
    <span
      ref={box}
      className="logo logo-c"
      style={{ fontSize: size }}
      role="img"
      aria-label="Mooch"
      onPointerEnter={hover}
    >
      <span aria-hidden>M</span>
      <MotionO refEl={lead} y={ly} />
      <MotionO refEl={follow} y={fy} follower />
      <span aria-hidden>ch</span>
      <i ref={base} aria-hidden style={{ display: "inline-block", width: 0, height: 0 }} />
      <svg className="tether" aria-hidden width={geo.w} height={geo.h} viewBox={`0 0 ${geo.w || 1} ${geo.h || 1}`}>
        <line ref={line} strokeWidth={Math.max(1, size * 0.035)} />
      </svg>
    </span>
  );
}


function MotionO({
  refEl,
  y,
  follower = false,
}: {
  refEl: React.RefObject<HTMLSpanElement | null>;
  y: MotionValue<number>;
  follower?: boolean;
}) {
  return (
    <motion.span ref={refEl} aria-hidden className={follower ? "fo" : "lo"} style={{ display: "inline-block", y }}>
      o
    </motion.span>
  );
}
