import { STILL_BOX, STILL_PROGRESS, stillRings, tether } from "@/lib/rings";
import styles from "./Enter.module.css";

/**
 * The rings at rest: the leader in bone, the followers in the accent, tied by thin tethers. Server-rendered, so it is the
 * picture with no script, under reduced motion and before the live stage loads. No glow, no echoes, nothing turning.
 */
export function RingsStill() {
  const { w, h } = STILL_BOX;
  const rings = stillRings(STILL_PROGRESS, w, h, 120);
  return (
    <svg className={styles.still} viewBox={`0 0 ${w} ${h}`} preserveAspectRatio="xMidYMid slice" aria-hidden focusable="false">
      {rings.slice(1).map((r, i) => {
        const t = tether(rings[i], r);
        return t ? <line key={`t${i}`} className={styles.tether} x1={t.x1} y1={t.y1} x2={t.x2} y2={t.y2} /> : null;
      })}
      {rings.map((r, i) => (
        <circle
          key={i}
          className={`${styles.ring} ${r.leader ? styles.leader : styles.follower}`}
          cx={r.x}
          cy={r.y}
          r={r.d / 2 - r.stroke / 2}
          strokeWidth={r.stroke}
        />
      ))}
    </svg>
  );
}
