// Small animation helpers so the landing needs no animation library on first load.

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

export interface SpringConfig {
  stiffness: number;
  damping: number;
  mass: number;
}

/** One number chasing a target. Semi-implicit Euler in fixed 1/240 s steps, so the result does not depend on frame rate. */
export class Spring {
  value: number;
  velocity = 0;
  target: number;
  constructor(
    value: number,
    private readonly cfg: SpringConfig,
  ) {
    this.value = value;
    this.target = value;
  }
  step(dt: number): void {
    const h = 1 / 240;
    let left = dt;
    while (left > 1e-9) {
      const s = Math.min(h, left);
      const force = -this.cfg.stiffness * (this.value - this.target) - this.cfg.damping * this.velocity;
      this.velocity += (force / this.cfg.mass) * s;
      this.value += this.velocity * s;
      left -= s;
    }
  }
  get settled(): boolean {
    return Math.abs(this.value - this.target) < 0.02 && Math.abs(this.velocity) < 0.02;
  }
}
