import { Highlight } from "@/components/Highlight";
import { EnterRings } from "@/components/site/EnterRings";
import { RingsStill } from "@/components/site/RingsStill";
import styles from "./Enter.module.css";

export function EnterSection() {
  return (
    <section id="enter" className={styles.section} aria-labelledby="enter-title">
      <div className="wrap">
        <div className={styles.copy}>
          <h2 id="enter-title" className={styles.statement} data-reveal="blur">
            <Highlight>Ready</Highlight> when you are.
          </h2>
          <a href="/app/" className="btn btn-accent btn-lg">
            Open App
          </a>
        </div>
        <EnterRings>
          <RingsStill />
        </EnterRings>
      </div>
    </section>
  );
}
