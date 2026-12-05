// The logo's hover animation. Loaded on the first hover or focus (components/Logo.tsx imports it dynamically), so it is not in
// the first-load JavaScript. The timeline starts when this module is ready, so the follower's 120 ms lag behind the leader is
// the same on the first hover as on every later one.

/** Standard cubic-bezier easing, solved with a few Newton steps. */
export function cubicBezier(x1: number, y1: number, x2: number, y2: number): (t: number) => number {
  const cx = 3 * x1;
  const bx = 3 * (x2 - x1) - cx;
  const ax = 1 - cx - bx;
  const cy = 3 * y1;
  const by = 3 * (y2 - y1) - cy;
  const ay = 1 - cy - by;
  const sx = (t: number) => ((ax * t + bx) * t + cx) * t;
  const sy = (t: number) => ((ay * t + by) * t + cy) * t;
  const dx = (t: number) => (3 * ax * t + 2 * bx) * t + cx;
  return (x: number) => {
    if (x <= 0) return 0;
    if (x >= 1) return 1;
    let t = x;
    for (let i = 0; i < 6; i++) {
      const err = sx(t) - x;
      if (Math.abs(err) < 1e-5) break;
      const d = dx(t);
      if (Math.abs(d) < 1e-6) break;
      t -= err / d;
    }
    return sy(Math.min(1, Math.max(0, t)));
  };
}

/** Runs onFrame(elapsedSeconds) every frame until it returns false. Returns a cancel function. */
export function frames(onFrame: (elapsed: number, dt: number) => boolean | void): () => void {
  let id = 0;
  let last = 0;
  let start = 0;
  const tick = (now: number) => {
    if (!start) {
      start = now;
      last = now;
    }
    const keep = onFrame((now - start) / 1000, Math.min((now - last) / 1000, 1 / 20));
    last = now;
    if (keep !== false) id = requestAnimationFrame(tick);
  };
  id = requestAnimationFrame(tick);
  return () => cancelAnimationFrame(id);
}

const HOP = 0.16; // em, how far the leader jumps on hover
const DROP = 0.12; // em, how far the follower sits below the leader at rest, and how far it drops in motion at small sizes
const SLIDE = 0.12; // em, how far the follower slides away from the leader in motion at small sizes
const LAG = 0.12; // seconds, the follower starts this much later
const DURATION = 0.5; // seconds, one o's whole move
const ease = cubicBezier(0.45, 0, 0.2, 1);

/** 0 to 1 and back to 0 over one move */
function bell(t: number): number {
  if (t <= 0 || t >= DURATION) return 0;
  const half = DURATION / 2;
  return t < half ? ease(t / half) : 1 - ease((t - half) / half);
}

export interface Rest {
  ly: number;
  fy: number;
  fx: number;
  tether: number;
}

/** Plays one hover on the logo element, then puts the custom properties back to `rest`. Returns a cancel function. */
export function playHover(el: HTMLElement, large: boolean, rest: Rest): () => void {
  const set = (ly: number, fy: number, fx: number, tether: number) => {
    el.style.setProperty("--ly", String(ly));
    el.style.setProperty("--fy", String(fy));
    el.style.setProperty("--fx", String(fx));
    el.style.setProperty("--tether", String(tether));
  };
  return frames((elapsed) => {
    if (elapsed > DURATION + LAG) {
      set(rest.ly, rest.fy, rest.fx, rest.tether);
      return false;
    }
    if (large) {
      // both o's jump; the follower is 120 ms behind
      set(-HOP * bell(elapsed), DROP - HOP * bell(elapsed - LAG), 0, 1);
    } else {
      // the leader rises, the follower drops and slides away 120 ms later, and the tether shows while they move
      const lead = bell(elapsed);
      const follow = bell(elapsed - LAG);
      set(-HOP * lead, DROP * follow, SLIDE * follow, Math.min(1, 1.6 * Math.max(lead, follow)));
    }
  });
}
