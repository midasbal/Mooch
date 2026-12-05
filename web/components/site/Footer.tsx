import { Logo } from "@/components/Logo";
import { shortAddr } from "@/lib/css";
import { BUILDATHON, NOT_AUDITED } from "@/lib/copy";
import { CONTRACTS, REPO_EVIDENCE_URL, REPO_URL, VERIFICATION } from "@/lib/deployments";
import styles from "./Footer.module.css";

export function Footer() {
  return (
    <footer className={styles.footer}>
      <div className="wrap">
        <div className={styles.grid}>
          <div className={styles.brand}>
            <Logo variant="c" size={28} animated />
            <p>Cross-chain copy trading, on testnet.</p>
          </div>

          <div>
            <p className={styles.tag}>Read</p>
            <ul className={styles.list}>
              <li>
                <a href={REPO_URL} target="_blank" rel="noopener noreferrer">
                  GitHub<span className="sr"> (opens in a new tab)</span>
                </a>
              </li>
              <li>
                <a href={REPO_EVIDENCE_URL} target="_blank" rel="noopener noreferrer">
                  docs/evidence<span className="sr"> (opens in a new tab)</span>
                </a>
              </li>
            </ul>
          </div>

          <div>
            <p className={styles.tag}>Verified contracts</p>
            <ul className={styles.contracts}>
              <li>
                <span className={styles.name}>{CONTRACTS.vault.name}, Base Sepolia</span>
                <span className={styles.addr} title={CONTRACTS.vault.address}>
                  {shortAddr(CONTRACTS.vault.address)}
                </span>
                <span className={styles.links}>
                  <a href={VERIFICATION.vault.sourcify} target="_blank" rel="noopener noreferrer">
                    Sourcify (partial match)
                  </a>
                  <a href={VERIFICATION.vault.explorer} target="_blank" rel="noopener noreferrer">
                    {VERIFICATION.vault.explorerName}
                  </a>
                </span>
              </li>
              <li>
                <span className={styles.name}>{CONTRACTS.watcher.name}, Reactive Lasna</span>
                <span className={styles.addr} title={CONTRACTS.watcher.address}>
                  {shortAddr(CONTRACTS.watcher.address)}
                </span>
                <span className={styles.links}>
                  <a href={VERIFICATION.watcher.sourcify} target="_blank" rel="noopener noreferrer">
                    Sourcify (partial match)
                  </a>
                  <a href={VERIFICATION.watcher.explorer} target="_blank" rel="noopener noreferrer">
                    {VERIFICATION.watcher.explorerName}
                  </a>
                </span>
              </li>
            </ul>
          </div>
        </div>
        <p className={styles.small}>
          <span>{BUILDATHON}</span>
          <span>{NOT_AUDITED}</span>
        </p>
      </div>
    </footer>
  );
}
