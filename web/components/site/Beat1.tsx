import { RECORDED_DATE } from "@/lib/facts";
import styles from "./Beat1.module.css";

// The manual job. True by construction, with no competitor named and no figure on it (design review 2.3).
const MANUAL = [
  "Watch a wallet on another chain.",
  "Notice the swap.",
  "Switch networks.",
  "Work out the size by hand.",
  "Swap at the price your chain has by then.",
];

// The loop in words. Each row is backed by a receipt in the next section.
const WITH_MOOCH = [
  "Leader swap seen on Unichain",
  "Both transfers paired on Reactive",
  "Callback delivered to Base",
  "Checked against your limits",
  "Traded in your vault, or skipped with a reason",
];

export function Beat1() {
  return (
    <section id="how-it-works" className={styles.beat} aria-labelledby="how-title">
      <div className="wrap">
        <p className={styles.kicker} data-reveal>
          the short version
        </p>
        <h2 id="how-title" className={styles.title} data-reveal="blur">
          Following a wallet on another chain is a job.
        </h2>
        <div className={styles.cols}>
          <div className={styles.manual} data-reveal>
            <p className={styles.tag}>The manual way</p>
            <ol className={styles.cards}>
              {MANUAL.map((m) => (
                <li key={m} className={styles.card}>
                  {m}
                </li>
              ))}
            </ol>
            <p className={styles.caption}>An illustration of the manual way.</p>
          </div>
          <div className={styles.mooch} data-reveal>
            <div className={styles.clean}>
              <p className={styles.tag}>With Mooch, on testnet</p>
              <ul className={styles.rows}>
                {WITH_MOOCH.map((r) => (
                  <li key={r}>{r}</li>
                ))}
              </ul>
              <p className={styles.after}>A recorded testnet trade follows ({RECORDED_DATE}).</p>
            </div>
          </div>
        </div>
      </div>
    </section>
  );
}
