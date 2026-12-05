import styles from "./NetworkPill.module.css";

/** Testnet is active. Mainnet is greyed and blocked with a title and aria-disabled: "Mainnet is planned". Used by the app, not the landing. */
export function NetworkPill() {
  return (
    <div className={styles.net} role="group" aria-label="Network">
      <span className={`${styles.opt} ${styles.on}`} aria-current="true">
        <i aria-hidden />
        Testnet
      </span>
      <button
        type="button"
        className={`${styles.opt} ${styles.off}`}
        aria-disabled="true"
        aria-describedby="net-tip"
        title="Mainnet is planned"
      >
        Mainnet
      </button>
      <span id="net-tip" role="tooltip" className={styles.tip}>
        Mainnet is planned
      </span>
    </div>
  );
}
