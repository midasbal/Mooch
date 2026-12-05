// Geometry of the Enter rings. Shared by the server-rendered still frame and the scroll-linked stage.

/** The leader's path as [x percent, y percent] of the stage at progress 0, 0.2, 0.4, 0.6, 0.8 and 1. The same every visit. */
export const PATH: [number, number][] = [
  [8, 72],
  [26, 30],
  [44, 62],
  [62, 24],
  [80, 58],
  [94, 34],
];

/** Followers, as a share of the leader's diameter. Smaller means further behind, which reads as depth. */
export const FOLLOWER_SCALES = [0.85, 0.7, 0.58, 0.48];

/** How many echo rings trail the leader. */
export const ECHOES = 3;
export const ECHO_OPACITY = [0.28, 0.16, 0.08];

export const STILL_PROGRESS = 0.5;
export const STILL_BOX = { w: 1000, h: 420 };

/** Stroke of the leader as a share of its diameter, taken from the weight of the logo's o. */
export const LEADER_STROKE = 0.085;

/**
 * The leader's position at progress p. Before 0 the path continues straight to the left, so a follower that trails the
 * leader by more than the leader has travelled sits off screen instead of piling up at the start.
 */
export function pathAt(p: number, w: number, h: number): { x: number; y: number } {
  const last = PATH.length - 1;
  const t = Math.min(1, p) * last;
  if (t < 0) {
    const [x0, y0] = PATH[0];
    const [x1] = PATH[1];
    return { x: ((x0 + (x1 - x0) * t) / 100) * w, y: (y0 / 100) * h };
  }
  const i = Math.min(last - 1, Math.floor(t));
  const f = t - i;
  const ease = (1 - Math.cos(f * Math.PI)) / 2; // smooth turns at the peaks, like a price swinging
  const [x0, y0] = PATH[i];
  const [x1, y1] = PATH[i + 1];
  return { x: ((x0 + (x1 - x0) * f) / 100) * w, y: ((y0 + (y1 - y0) * ease) / 100) * h };
}

/** The progress at which the leader's x is `x`. x only ever increases along the path, so this is a plain inverse. */
export function pFromX(x: number, w: number): number {
  const px = (x / w) * 100;
  const last = PATH.length - 1;
  if (px <= PATH[0][0]) return ((px - PATH[0][0]) / (PATH[1][0] - PATH[0][0])) / last;
  for (let i = 0; i < last; i++) {
    const [xa] = PATH[i];
    const [xb] = PATH[i + 1];
    if (px <= xb) return (i + (px - xa) / (xb - xa)) / last;
  }
  return 1;
}

/** How far behind the leader, in px along x, each follower rests: just far enough that the rings do not overlap. */
export function followerOffsets(leaderD: number): number[] {
  const offsets: number[] = [];
  let prevD = leaderD;
  let total = 0;
  for (const s of FOLLOWER_SCALES) {
    const d = leaderD * s;
    total += ((prevD + d) / 2) * 1.1;
    offsets.push(total);
    prevD = d;
  }
  return offsets;
}

/** Echo rings rest a few px behind the leader. */
export const ECHO_OFFSETS = [14, 28, 42];

/** A point on the path `back` px behind the leader's x. */
export function trailAt(leaderX: number, back: number, w: number, h: number): { x: number; y: number } {
  return pathAt(pFromX(leaderX - back, w), w, h);
}

export function strokeFor(diameter: number, leader: boolean): number {
  return leader ? diameter * LEADER_STROKE : Math.max(3, diameter * 0.07);
}

export interface RingSpec {
  x: number;
  y: number;
  d: number;
  stroke: number;
  leader: boolean;
}

/** The leader and the followers at rest for progress p, with the followers riding the path behind the leader. */
export function stillRings(p: number, w: number, h: number, leaderD: number): RingSpec[] {
  const lead = pathAt(p, w, h);
  const rings: RingSpec[] = [{ ...lead, d: leaderD, stroke: strokeFor(leaderD, true), leader: true }];
  const offsets = followerOffsets(leaderD);
  FOLLOWER_SCALES.forEach((s, k) => {
    const d = leaderD * s;
    rings.push({ ...trailAt(lead.x, offsets[k], w, h), d, stroke: strokeFor(d, false), leader: false });
  });
  return rings;
}

/** The tether between two rings, edge to edge. Null when they overlap. */
export function tether(a: { x: number; y: number; d: number }, b: { x: number; y: number; d: number }) {
  const dx = b.x - a.x;
  const dy = b.y - a.y;
  const dist = Math.hypot(dx, dy);
  const ra = a.d / 2;
  const rb = b.d / 2;
  if (dist < ra + rb + 4) return null;
  const ux = dx / dist;
  const uy = dy / dist;
  return { x1: a.x + ux * ra, y1: a.y + uy * ra, x2: b.x - ux * rb, y2: b.y - uy * rb };
}
