import { CHAINS } from "@/lib/deployments";
import { RECORDED_BUY } from "@/lib/facts";
import { fmtInt, vars } from "@/lib/css";
import styles from "./LanesFigure.module.css";

// Where each step sits on its lane, and the point of the trade (0 to 1) at which the pulse reaches it.
const MARKERS = [
  { n: 1, left: 12, top: 16.667, th: 0 },
  { n: 2, left: 38, top: 50, th: 0.4667 },
  { n: 3, left: 52, top: 50, th: 0.58 },
  { n: 4, left: 86, top: 83.333, th: 0.8 },
];

const LANE_ROWS = [
  { chain: CHAINS.unichain, step: RECORDED_BUY[0], th: 0, top: 16.667 },
  { chain: CHAINS.lasna, step: RECORDED_BUY[1], th: 0.4667, top: 50 },
  { chain: CHAINS.base, step: RECORDED_BUY[3], th: 0.8, top: 83.333 },
];

/**
 * The three lanes of the recorded buy. Decorative: the steps next to it carry the same facts as text.
 * Reads --q and --qs from an ancestor. With none set it shows the finished trade.
 */
export function LanesFigure({ live = false }: { live?: boolean }) {
  return (
    <div className={styles.figure} aria-hidden data-live={live ? "true" : "false"}>
      <div className={styles.labels}>
        {LANE_ROWS.map((r) => (
          <div key={r.chain.key} className={styles.label} style={vars({ "--th": r.th })}>
            <b>{r.chain.name}</b>
            <span className="tnum">block {fmtInt(r.step.block)}</span>
          </div>
        ))}
      </div>
      <div className={styles.tracks}>
        {LANE_ROWS.map((r) => (
          <span key={r.chain.key} className={styles.line} style={{ top: `${r.top}%` }} />
        ))}
        {MARKERS.map((m) => (
          <span key={m.n} className={styles.marker} style={{ ...vars({ "--th": m.th }), left: `${m.left}%`, top: `${m.top}%` }}>
            {m.n}
          </span>
        ))}
        <span className={styles.pulse} />
      </div>
    </div>
  );
}
