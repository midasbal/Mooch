import { vars } from "@/lib/css";
import { CLAIMS, LATENCY } from "@/lib/facts";
import styles from "./Hero.module.css";

// 370 x 10 viewBox. The path is hand-set so the line is not a perfect curve.
const UNDERLINE = "M2 6.6 C 38 3.2, 72 8.4, 112 5.2 S 182 2.6, 224 6 S 300 8.1, 368 3.4";

// One line of the headline: the sharp text plus an aria-hidden blurred copy that the reveal cross-fades from (see styles/motion.css).
function Line({ i, className = "", ghost, children }: { i: number; className?: string; ghost: string; children: React.ReactNode }) {
  return (
    <span className={`${styles.line} ${className} reveal-line`} style={vars({ "--i": i })}>
      <span className="rl-sharp">{children}</span>
      <span className="rl-ghost" aria-hidden>
        {ghost}
      </span>
    </span>
  );
}

export function Hero() {
  return (
    <section id="top" className={styles.hero} aria-labelledby="hero-title">
      <div className="wrap">
        <h1 id="hero-title" className={styles.hl}>
          <Line i={0} ghost="A wallet you follow">
            A wallet you follow
          </Line>{" "}
          <Line i={1} ghost="swaps on Unichain.">
            swaps on Unichain.
          </Line>{" "}
          <Line i={2} className={styles.muted} ghost="Your vault follows on Base">
            Your vault follows on Base
          </Line>{" "}
          <Line i={3} className={styles.last} ghost="in about a second.">
            <span className={styles.phrase}>
              in about a second
              <svg className={styles.underline} viewBox="0 0 370 10" preserveAspectRatio="none" aria-hidden focusable="false">
                <path d={UNDERLINE} />
              </svg>
              {/* Uncovers the underline from left to right. A transform animation, so it runs on the compositor. */}
              <span className={`${styles.cover} cover`} aria-hidden />
            </span>
            .
          </Line>
        </h1>

        <p className={`${styles.sub} reveal-soft`} style={vars({ "--d": "700ms" })}>
          Cross-chain copy trading on testnet. Your funds stay in {CLAIMS.onlyOwnerWithdraws.text}, and {CLAIMS.noOffchain.text}.
        </p>

        <div className={`${styles.actions} reveal-soft`} style={vars({ "--d": "850ms" })}>
          <a href="/app/" className="btn btn-accent btn-lg">
            Open App
          </a>
        </div>

        <div className={`${styles.facts} reveal-soft`} style={vars({ "--d": "950ms" })}>
          <p>
            Measured on testnet: the vault&rsquo;s event came {LATENCY.fastSeconds} second after the leader&rsquo;s swap in {LATENCY.ratio}{" "}
            delivered callbacks, {LATENCY.slowSeconds} seconds in one. Block timestamps, whole seconds.
          </p>
          <p>Demo market: {CLAIMS.demoMarket.text}.</p>
        </div>
      </div>
    </section>
  );
}
