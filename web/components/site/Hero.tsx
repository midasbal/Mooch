import { Receipt } from "@/components/site/Receipt";
import { vars } from "@/lib/css";
import { REPO_URL } from "@/lib/deployments";
import { CLAIMS, LATENCY, README_LINKS } from "@/lib/facts";
import styles from "./Hero.module.css";

// 370 x 10 viewBox. The path is hand-set so the line is not a perfect curve.
const UNDERLINE = "M2 6.6 C 38 3.2, 72 8.4, 112 5.2 S 182 2.6, 224 6 S 300 8.1, 368 3.4";

export function Hero() {
  return (
    <section id="top" className={styles.hero} aria-labelledby="hero-title">
      <div className="wrap">
        <h1 id="hero-title" className={styles.hl}>
          <span className={`${styles.line} reveal`} style={vars({ "--i": 0 })}>
            A wallet you follow
          </span>{" "}
          <span className={`${styles.line} reveal`} style={vars({ "--i": 1 })}>
            swaps on Unichain.
          </span>{" "}
          <span className={`${styles.line} ${styles.muted} reveal`} style={vars({ "--i": 2 })}>
            Your vault follows on Base
          </span>{" "}
          <span className={`${styles.line} ${styles.last} reveal`} style={vars({ "--i": 3 })}>
            <span className={styles.phrase}>
              in about a second
              <svg className={styles.underline} viewBox="0 0 370 10" preserveAspectRatio="none" aria-hidden focusable="false">
                <path className="draw" pathLength={1} d={UNDERLINE} style={vars({ "--d": "1000ms" })} />
              </svg>
            </span>
            .
          </span>
        </h1>

        <p className={`${styles.sub} reveal-soft`} style={vars({ "--d": "700ms" })}>
          Cross-chain copy trading on testnet. Your funds stay in {CLAIMS.onlyOwnerWithdraws.text}, and {CLAIMS.noOffchain.text}.
        </p>

        <div className={`${styles.actions} reveal-soft`} style={vars({ "--d": "850ms" })}>
          <a href="#recorded-trade" className="btn btn-accent btn-lg">
            See a recorded trade
          </a>
          <a href={REPO_URL} className="btn btn-ghost btn-lg" target="_blank" rel="noopener noreferrer">
            Docs<span className="sr"> (opens GitHub)</span>
          </a>
        </div>

        <div className={`${styles.facts} reveal-soft`} style={vars({ "--d": "950ms" })}>
          <p>
            Measured on testnet: the vault&rsquo;s event came {LATENCY.fastSeconds} second after the leader&rsquo;s swap in {LATENCY.ratio}{" "}
            delivered callbacks, {LATENCY.slowSeconds} seconds in one. Block timestamps, whole seconds.
            <span className={styles.receipt}>
              <Receipt kind="source" label="README, What you get" href={README_LINKS.whatYouGet} />
            </span>
          </p>
          <p>Demo market: {CLAIMS.demoMarket.text}.</p>
        </div>
      </div>
    </section>
  );
}
