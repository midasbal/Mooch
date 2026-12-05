"use client";

import { useRef } from "react";
import { motion, useMotionValue, useSpring, type MotionValue } from "motion/react";
import { Section } from "@/components/preview/Section";
import { usePreview } from "@/lib/preview/preview";

// Eight follower orbs on an ellipse around the middle column. Sizes vary so the ring does not look mechanical.
const FOLLOWERS = [
  { size: 34, angle: -90 },
  { size: 24, angle: -45 },
  { size: 44, angle: 0 },
  { size: 28, angle: 45 },
  { size: 36, angle: 90 },
  { size: 22, angle: 135 },
  { size: 42, angle: 180 },
  { size: 30, angle: 225 },
];
const RX = 43; // percent of the width
const RY = 40; // percent of the height

const SPRING = { stiffness: 420, damping: 30, mass: 1 };

export function Enter() {
  const { reduced } = usePreview();
  const area = useRef<HTMLDivElement>(null);
  const x = useMotionValue(0);
  const y = useMotionValue(0);

  return (
    <Section
      id="enter"
      n="7"
      title="Enter"
      lede="A rough prototype. The leader orb sits in the middle. Drag it and the follower orbs copy its motion as a chain of springs, each one a little behind the one before. Let go and it springs back. It is a toy, and the real loop is above."
    >
      <div className="enter" ref={area}>
        {/* The followers, as a chain: each spring follows the one before it, the first follows the leader. */}
        <div aria-hidden style={{ position: "absolute", inset: 0 }}>
          <Chain index={0} srcX={x} srcY={y} still={reduced} />
        </div>

        <div className="enter-center">
          <p className="enter-statement serif">Ready when you are.</p>
          <motion.div
            aria-hidden
            className="orb-leader"
            style={{ x, y }}
            drag={!reduced}
            dragConstraints={area}
            dragElastic={0.12}
            dragMomentum={false}
            dragSnapToOrigin
            whileTap={reduced ? undefined : { scale: 0.96 }}
          />
          <a href="#top" className="btn btn-accent btn-lg">
            Open App
          </a>
          <p className="enter-hint">{reduced ? "Reduced motion: the orbs stay still." : "Drag the white orb."}</p>
        </div>
      </div>
    </Section>
  );
}

function Chain({
  index,
  srcX,
  srcY,
  still,
}: {
  index: number;
  srcX: MotionValue<number>;
  srcY: MotionValue<number>;
  still: boolean;
}) {
  const f = FOLLOWERS[index];
  const x = useSpring(srcX, SPRING);
  const y = useSpring(srcY, SPRING);
  const rad = (f.angle * Math.PI) / 180;
  const left = 50 + RX * Math.cos(rad);
  const top = 50 + RY * Math.sin(rad);

  return (
    <>
      <div className="orb-slot" style={{ left: `${left}%`, top: `${top}%` }}>
        <motion.div
          className="orb"
          style={{
            width: f.size,
            height: f.size,
            left: -f.size / 2,
            top: -f.size / 2,
            x: still ? 0 : x,
            y: still ? 0 : y,
          }}
        />
      </div>
      {index + 1 < FOLLOWERS.length ? <Chain index={index + 1} srcX={x} srcY={y} still={still} /> : null}
    </>
  );
}
