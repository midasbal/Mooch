import { Highlight } from "@/components/Highlight";
import { LanesFigure } from "@/components/LanesFigure";
import { Receipt } from "@/components/site/Receipt";
import { Beat2Scroll } from "@/components/site/Beat2Scroll";
import { AMOUNTS, EQUAL_PRICE, README_LINKS, RECORDED_BUY, RECORDED_DATE, TRADE_GAP } from "@/lib/facts";
import { NOT_AUDITED } from "@/lib/copy";
import styles from "./Beat2.module.css";

const [LEADER, WATCHER_A, WATCHER_B, VAULT] = RECORDED_BUY;

export function Beat2() {
  return (
    <Beat2Scroll>
      <div className={styles.stage}>
        <div className={`wrap ${styles.grid}`}>
          <div>
            <p className={styles.kicker} data-reveal>
              the proof
            </p>
            <h2 id="proof-title" className={styles.title} data-reveal="blur">
              One <Highlight>recorded trade</Highlight>, step by step.
            </h2>
            <div className={styles.lanes}>
              <LanesFigure />
            </div>
            <p className={styles.total}>
              From the leader&rsquo;s swap to the vault&rsquo;s event: {TRADE_GAP.seconds} second, block timestamps.
              <span className={styles.receipt}>
                <Receipt kind="source" label="full-loop.md, example 1" href={README_LINKS.fullLoop} />
              </span>
            </p>
            <p className={styles.caption}>
              A recorded testnet trade ({RECORDED_DATE}). Checked on each chain&rsquo;s explorer. The steps are in order of
              cause: block timestamps from three chains are not one clock, so no per-step times are shown.
            </p>
          </div>

          <div>
            <ol className={styles.steps}>
              <li className={styles.step} data-step="0">
                <p className={styles.stepLabel}>
                  <span className={styles.number}>one</span>
                  <span>Unichain Sepolia</span>
                </p>
                <h3 className={styles.stepTitle}>The leader swaps on Unichain.</h3>
                <p className={styles.stepBody}>
                  The leader&rsquo;s wallet sends one token to the Uniswap v4 PoolManager and gets a different one back. On this
                  demo the leader is a wallet we drive with a script.
                </p>
                <div className={styles.receipts}>
                  <Receipt kind="tx" step={LEADER} />
                </div>
              </li>

              <li className={styles.step} data-step="1">
                <p className={styles.stepLabel}>
                  <span className={styles.number}>two</span>
                  <span>Reactive Lasna</span>
                </p>
                <h3 className={styles.stepTitle}>The watcher pairs the two transfers.</h3>
                <p className={styles.stepBody}>
                  A contract on the Reactive network runs once for each transfer. The second run finds the pair, records the
                  exact amounts and asks the network to call your vault.
                </p>
                <div className={styles.receipts}>
                  <Receipt kind="tx" step={WATCHER_A} />
                  <Receipt kind="tx" step={WATCHER_B} />
                </div>
              </li>

              <li className={styles.step} data-step="2">
                <p className={styles.stepLabel}>
                  <span className={styles.number}>three</span>
                  <span>Base Sepolia</span>
                </p>
                <h3 className={styles.stepTitle}>
                  Your vault checks <Highlight>your limits</Highlight>, then trades on Base.
                </h3>
                <p className={styles.stepBody}>
                  The callback arrives through the Reactive callback proxy. The vault checks it against your switches and
                  limits, then trades in its own v4 pool, or skips and says why. Here it spent {AMOUNTS.vaultSpends}{" "}
                  {AMOUNTS.vaultSpendsToken} and received {AMOUNTS.vaultReceivesShort} {AMOUNTS.vaultReceivesToken}: mock
                  tokens, {EQUAL_PRICE.text}.
                </p>
                <div className={styles.receipts}>
                  <Receipt kind="tx" step={VAULT} />
                </div>
              </li>
            </ol>

            <div className={styles.control} data-control>
              <p className={styles.controlText}>
                Buys are capped by the limits you set. Exits are not capped, on purpose. Exit-only mode stops new buys, freeze
                stops exits too, and you can always withdraw. Withdrawing moves your tokens to you; it does not sell them.
              </p>
              <p className={styles.closing}>
                {NOT_AUDITED} <a href="#limits">What it does not do</a>
              </p>
            </div>
          </div>
        </div>
        <div className={styles.cue} aria-hidden>
          <span>Scroll</span>
          <i />
        </div>
      </div>
    </Beat2Scroll>
  );
}

