import { Highlight } from "@/components/Highlight";
import { FaqEnhance } from "@/components/site/FaqEnhance";
import { FAQ } from "@/lib/faq";
import styles from "./Faq.module.css";

// Server-rendered native <details name="faq">. The first row is open. With no script every row still opens and closes, and
// the browser keeps one open at a time. FaqEnhance adds deep links (#faq-<slug>) and the arrow, Home and End keys.
export function Faq() {
  return (
    <section id="faq" className={styles.section} aria-labelledby="faq-title">
      <div className="wrap">
        <div className={styles.grid}>
          <div className={styles.side}>
            <p className={styles.pill}>{FAQ.length} FAQ</p>
            <h2 id="faq-title" className={styles.title} data-reveal="blur">
              The <Highlight>awkward</Highlight> questions, answered plainly.
            </h2>
            <p className={styles.sub} data-reveal>
              Asked the way a careful person would ask them. Every answer links to where it comes from.
            </p>
          </div>

          <div className={styles.list} data-faq-list>
            {FAQ.map((f, i) => (
              <details key={f.id} id={f.id} name="faq" className={styles.item} open={i === 0}>
                <summary className={styles.q}>
                  <span>{f.question}</span>
                  <span className={styles.icon} aria-hidden />
                </summary>
                <div className={styles.answer}>
                  <p>{f.answer}</p>
                  <div className={styles.chips}>
                    {f.sources.map((s) => (
                      <a key={s.href} className={styles.chip} href={s.href} target="_blank" rel="noopener noreferrer">
                        {s.label}
                      </a>
                    ))}
                  </div>
                </div>
              </details>
            ))}
          </div>
        </div>
      </div>
      <FaqEnhance />
    </section>
  );
}
