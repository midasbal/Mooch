import type { Metadata } from "next";
import { Logo } from "@/components/Logo";
import { NOT_AUDITED } from "@/lib/copy";
import { REPO_URL } from "@/lib/deployments";
import { vars } from "@/lib/css";
import styles from "./page.module.css";

export const metadata: Metadata = {
  title: "Mooch app, opening soon",
  description: "The Mooch app is not open yet. Testnet only.",
  robots: { index: false, follow: false },
};

// A placeholder in the in-app page-header style: a serif italic label and a large heading that blur in.
export default function AppSoon() {
  return (
    <div className={styles.page}>
      <div className="wrap">
        <div className={styles.top}>
          <a href="/" className={styles.home} aria-label="Mooch, back to the landing page">
            <Logo variant="c" size={24} animated />
          </a>
        </div>
      </div>

      <main className={`wrap ${styles.main}`}>
        <p className={`${styles.label} reveal`}>the app</p>
        <h1 className={`${styles.title} reveal`} style={vars({ "--d": "220ms" })}>
          The app opens here soon.
        </h1>
        <p className={`${styles.text} reveal-soft`} style={vars({ "--d": "800ms" })}>
          There is no app yet, and nothing on this page can move funds. Mooch runs on testnet today: you can read how it works,
          check a recorded trade, and look at the code and the evidence.
        </p>
        <div className={`${styles.actions} reveal-soft`} style={vars({ "--d": "950ms" })}>
          <a href="/" className="btn btn-accent btn-lg">
            Back to the landing page
          </a>
          <a href={REPO_URL} className="btn btn-ghost btn-lg" target="_blank" rel="noopener noreferrer">
            Docs<span className="sr"> (opens GitHub)</span>
          </a>
        </div>
      </main>

      <footer className={styles.foot}>
        <div className="wrap">
          <p>{NOT_AUDITED}</p>
        </div>
      </footer>
    </div>
  );
}
