import { BUILT_ON, HONEST_LINE } from "@/lib/copy";
import styles from "./BuiltOn.module.css";

// A slim row that works as a divider. The names are text. When a logo is added later it goes in .mark, beside the name,
// and the name stays as visible text.
export function BuiltOn() {
  return (
    <section aria-label="Built on" className={styles.row}>
      <div className="wrap">
        <div className={styles.inner}>
          <p className={styles.label}>Built on</p>
          <ul className={styles.list}>
            {BUILT_ON.map((b) => (
              <li key={b.name} className={styles.item}>
                <span className={styles.mark} aria-hidden />
                <span>{b.name}</span>
              </li>
            ))}
          </ul>
        </div>
        <p className={styles.note}>Mooch is built on these. {HONEST_LINE}</p>
      </div>
    </section>
  );
}
