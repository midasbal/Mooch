import { NOT_AUDITED } from "@/lib/copy";
import { CONTRACTS, VERIFICATION } from "@/lib/deployments";
import styles from "./shell.module.css";

/** The light footer: one row. Deployments and Setup join it when those pages exist. */
export function AppFooter() {
  return (
    <footer className={styles.foot}>
      <div className="wrap">
        <div className={styles.footIn}>
          <p>{NOT_AUDITED}</p>
          <ul>
            <li>
              <a href="/">Landing page</a>
            </li>
            <li>
              <a href="/app/deployments/">Deployments</a>
            </li>
            <li>
              <a href="/app/start/">Try it yourself</a>
            </li>
            <li>
              <a href="/docs/">Docs</a>
            </li>
            <li>
              <a href={VERIFICATION.vault.explorer} target="_blank" rel="noopener noreferrer">
                Vault on {VERIFICATION.vault.explorerName}
                <span className="sr"> ({CONTRACTS.vault.address}, opens in a new tab)</span>
              </a>
            </li>
            <li>
              <a href={VERIFICATION.watcher.explorer} target="_blank" rel="noopener noreferrer">
                Watcher on {VERIFICATION.watcher.explorerName}
                <span className="sr"> ({CONTRACTS.watcher.address}, opens in a new tab)</span>
              </a>
            </li>
          </ul>
        </div>
      </div>
    </footer>
  );
}
