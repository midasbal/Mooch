// Small animation helpers so the landing needs no animation library on first load.
// (cubicBezier and frames, used only by the logo's hover, live in logoMotion.ts and load on the first hover.)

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
