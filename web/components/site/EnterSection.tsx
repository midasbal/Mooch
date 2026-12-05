import { EnterRings } from "@/components/site/EnterRings";
import { RingsStill } from "@/components/site/RingsStill";
import styles from "./Enter.module.css";

export function EnterSection() {
  return (
    <section id="enter" className={styles.section} aria-labelledby="enter-title">
      <div className="wrap">
        <div className={styles.copy}>
          <h2 id="enter-title" className={styles.statement} data-reveal="blur">
            Ready when you are.
          </h2>
          <a href="#recorded-trade" className="btn btn-accent btn-lg">
            See a recorded trade
          </a>
        </div>
        <EnterRings>
          <RingsStill />
        </EnterRings>
        <p className={styles.caption}>An illustration, not data. The leader moves, the followers follow a moment later.</p>
      </div>
    </section>
  );
}
