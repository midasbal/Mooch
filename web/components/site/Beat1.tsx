import { Highlight } from "@/components/Highlight";
import { Process } from "@/components/site/Process";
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

export function Beat1() {
  return (
    <section id="how-it-works" className={styles.beat} aria-labelledby="how-title">
      <div className="wrap">
        <p className={styles.kicker} data-reveal>
          the short version
        </p>
        <h2 id="how-title" className={styles.title} data-reveal="blur">
          Following a wallet on another chain is <Highlight>a job</Highlight>.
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
          </div>
          <div className={styles.mooch}>
            <Process recordedDate={RECORDED_DATE} />
          </div>
        </div>
      </div>
    </section>
  );
}
