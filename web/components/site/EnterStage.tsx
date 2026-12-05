"use client";

import { useEffect, useRef } from "react";
import { Spring, type SpringConfig } from "@/lib/anim";
import { ECHOES, ECHO_OFFSETS, ECHO_OPACITY, FOLLOWER_SCALES, followerOffsets, pathAt, strokeFor, tether, trailAt } from "@/lib/rings";
import styles from "./Enter.module.css";

// Each follower chases its resting place on the path behind the leader. Damping ratio about 0.9, so almost no overshoot.
// Further followers are softer, so they lag more: about 150 ms for the first and about 260 ms for the last.
// Echoes are stiffer, so they sit just behind the leader.
const spring = (stiffness: number): SpringConfig => ({ stiffness, damping: 1.8 * Math.sqrt(stiffness), mass: 1 });
const FOLLOW: SpringConfig[] = [150, 120, 95, 75].map(spring);
const LEADER: SpringConfig = { stiffness: 120, damping: 20, mass: 1 };
const ECHO: SpringConfig = { stiffness: 400, damping: 40, mass: 1 };
const NS = "http://www.w3.org/2000/svg";

const clamp = (v: number, lo: number, hi: number) => Math.min(hi, Math.max(lo, v));

interface Node {
  g: SVGGElement;
  d: number;
  x: Spring;
  y: Spring;
}

function el<K extends keyof SVGElementTagNameMap>(tag: K, attrs: Record<string, string | number>, cls?: string): SVGElementTagNameMap[K] {
  const e = document.createElementNS(NS, tag);
  for (const [k, v] of Object.entries(attrs)) e.setAttribute(k, String(v));
  if (cls) e.setAttribute("class", cls);
  return e;
}

/**
 * The live rings. The leader's position is a function of how far the section has crossed the screen, so scrolling back
 * reverses it. The followers are springs that chase it, so a quick scroll stretches the tethers and they settle after you
 * stop. Nothing is pinned, nothing draws on a canvas, and nothing runs when the section is off screen.
 * Built with plain DOM calls, not React state, so a scroll frame never re-renders anything.
 */
export default function EnterStage() {
  const host = useRef<HTMLDivElement>(null);

  useEffect(() => {
    const box = host.current;
    if (!box) return;
    const root = box;

    let svg: SVGSVGElement | null = null;
    let w = 0;
    let h = 0;
    let leader: Node;
    let followers: Node[] = [];
    let echoes: Node[] = [];
    let offsets: number[] = [];
    let tethers: SVGLineElement[] = [];
    let p = 0;
    let raf = 0;
    let last = 0;

    // p is 0 when the stage's top edge reaches the bottom of the screen and 1 when it has risen to 12 percent from the top.
    // The page ends soon after the stage, so on a tall window the end of the path is the end of the page instead.
    function readP() {
      const r = root.getBoundingClientRect();
      const ih = window.innerHeight;
      const topAtPageEnd = r.top - (document.documentElement.scrollHeight - ih - window.scrollY);
      const topEnd = Math.max(topAtPageEnd, 0.12 * ih);
      p = clamp((ih - r.top) / Math.max(1, ih - topEnd), 0, 1);
      return r;
    }

    function node(parent: SVGElement, d: number, stroke: number, cls: string, cfg: SpringConfig, at: { x: number; y: number }): Node {
      const g = el("g", {});
      const dashed = cls === styles.echo;
      g.appendChild(el("circle", { r: dashed ? d / 2 - 0.75 : d / 2 - stroke / 2, "stroke-width": dashed ? 1.5 : stroke }, `${dashed ? "" : styles.ring + " "}${cls}`));
      parent.appendChild(g);
      const x = new Spring(at.x, cfg);
      const y = new Spring(at.y, cfg);
      return { g, d, x, y };
    }

    function build() {
      svg?.remove();
      w = root.clientWidth;
      h = root.clientHeight;
      svg = el("svg", { width: w, height: h, viewBox: `0 0 ${w} ${h}`, "aria-hidden": "true", focusable: "false" });
      root.appendChild(svg);
      const d = w < 600 ? 88 : 120;
      readP();
      const lead = pathAt(p, w, h);
      offsets = followerOffsets(d);

      tethers = FOLLOWER_SCALES.map(() => svg!.appendChild(el("line", {}, styles.tether)));
      echoes = [];
      for (let k = 0; k < ECHOES; k++) {
        const at = trailAt(lead.x, ECHO_OFFSETS[k], w, h);
        const n = node(svg, d, 1.5, styles.echo, ECHO, at);
        n.g.setAttribute("opacity", String(ECHO_OPACITY[k]));
        echoes.push(n);
      }
      followers = FOLLOWER_SCALES.map((s, k) => {
        const fd = d * s;
        return node(svg!, fd, strokeFor(fd, false), styles.follower, FOLLOW[k], trailAt(lead.x, offsets[k], w, h));
      });
      leader = node(svg, d, strokeFor(d, true), styles.leader, LEADER, lead);
      leader.x.value = leader.x.target = lead.x;
      leader.y.value = leader.y.target = lead.y;
      draw();
    }

    function draw() {
      const all = [leader, ...followers];
      for (const n of [...echoes, ...all]) n.g.setAttribute("transform", `translate(${n.x.value.toFixed(1)} ${n.y.value.toFixed(1)})`);
      for (let i = 0; i < tethers.length; i++) {
        const a = all[i];
        const b = all[i + 1];
        const t = tether({ x: a.x.value, y: a.y.value, d: a.d }, { x: b.x.value, y: b.y.value, d: b.d });
        const line = tethers[i];
        if (!t) line.setAttribute("visibility", "hidden");
        else {
          line.setAttribute("visibility", "visible");
          line.setAttribute("x1", t.x1.toFixed(1));
          line.setAttribute("y1", t.y1.toFixed(1));
          line.setAttribute("x2", t.x2.toFixed(1));
          line.setAttribute("y2", t.y2.toFixed(1));
        }
      }
    }

    function frame(now: number) {
      const dt = Math.min((now - last) / 1000, 1 / 20);
      last = now;
      const lead = pathAt(p, w, h);
      leader.x.value = lead.x;
      leader.y.value = lead.y;

      let moving = false;
      echoes.forEach((n, k) => {
        const at = trailAt(lead.x, ECHO_OFFSETS[k], w, h);
        n.x.target = at.x;
        n.y.target = at.y;
        n.x.step(dt);
        n.y.step(dt);
        if (!n.x.settled || !n.y.settled) moving = true;
      });
      followers.forEach((n, k) => {
        const at = trailAt(lead.x, offsets[k], w, h);
        n.x.target = at.x;
        n.y.target = at.y;
        n.x.step(dt);
        n.y.step(dt);
        if (!n.x.settled || !n.y.settled) moving = true;
      });
      draw();
      raf = moving ? requestAnimationFrame(frame) : 0;
    }

    function wake() {
      if (!raf) {
        last = performance.now();
        raf = requestAnimationFrame(frame);
      }
    }

    let ticking = false;
    function onScroll() {
      if (ticking) return;
      ticking = true;
      requestAnimationFrame(() => {
        ticking = false;
        const r = readP();
        if (r.bottom < -200 || r.top > window.innerHeight + 200) return; // off screen: do nothing
        wake();
      });
    }

    build();
    const ro = new ResizeObserver(() => {
      if (root.clientWidth !== w || root.clientHeight !== h) {
        if (raf) cancelAnimationFrame(raf);
        raf = 0;
        build();
      }
    });
    ro.observe(root);
    window.addEventListener("scroll", onScroll, { passive: true });
    window.addEventListener("resize", onScroll);
    return () => {
      ro.disconnect();
      window.removeEventListener("scroll", onScroll);
      window.removeEventListener("resize", onScroll);
      if (raf) cancelAnimationFrame(raf);
      svg?.remove();
    };
  }, []);

  return <div ref={host} className={styles.live} />;
}
