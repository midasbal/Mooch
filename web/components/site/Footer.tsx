import { Logo } from "@/components/Logo";
import { WordmarkLoader } from "@/components/site/WordmarkLoader";
import { FOOTER_COLUMNS, LICENSE_URL } from "@/lib/deployments";
import { NOT_AUDITED } from "@/lib/copy";
import styles from "./Footer.module.css";

// The wordmark wrapper's class list. Add styles.outline to compare the ink-outline follower with the bone one.
const WORDMARK = styles.word;

export function Footer() {
  return (
    <footer className={styles.footer}>
      <div className="wrap">
        <div className={styles.top}>
          <div>
            <p className={styles.statement}>Follow a wallet. Keep your keys.</p>
            <p className={styles.desc}>
              A vault on Base that follows a wallet on Unichain, driven by a Reactive contract. {NOT_AUDITED}
            </p>
            <a href="/app/" className={styles.button}>
              Open App
            </a>
          </div>

          <nav className={styles.cols} aria-label="Footer">
            {FOOTER_COLUMNS.map((c) => (
              <div key={c.label}>
                <h2 className={styles.label}>{c.label}</h2>
                <ul className={`${styles.list} ${c.dots ? styles.dots : ""}`}>
                  {c.links.map((l) => (
                    <li key={l.label}>
                      <a href={l.href}>{l.label}</a>
                    </li>
                  ))}
                </ul>
              </div>
            ))}
          </nav>
        </div>

        <hr className={styles.divider} />
        <p className={styles.bottom}>
          <span>&copy; 2026 Mooch</span> &middot; <span>Testnet prototype built for the Reactive Omni Buildathon</span> &middot;{" "}
          <span>
            <a href={LICENSE_URL}>MIT licensed</a>
          </span>{" "}
          &middot; <span>Not financial advice</span>
        </p>

        <div className={WORDMARK} aria-hidden>
          <WordmarkLoader>
            <Logo variant="c" size="1em" decorative id="footer-wordmark" />
          </WordmarkLoader>
        </div>
      </div>
    </footer>
  );
}
