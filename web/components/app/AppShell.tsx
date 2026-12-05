import { NetworkPill } from "@/components/NetworkPill";
import { TxToastHost } from "@/components/wallet/TxToastHost";
import { AppFooter } from "./AppFooter";
import { AppHeader } from "./AppHeader";
import styles from "./shell.module.css";

/** The pill, the network corner (its own control, top right, not in the pill), the page and the light footer. */
export function AppShell({ children }: { children: React.ReactNode }) {
  return (
    <div className={styles.shell}>
      <a href="#main" className="skip">
        Skip to content
      </a>
      <AppHeader />
      <div className={styles.corner}>
        <NetworkPill />
      </div>
      <main id="main" className={styles.main}>
        <div className="wrap">{children}</div>
      </main>
      <AppFooter />
      <TxToastHost />
    </div>
  );
}
