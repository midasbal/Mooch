import type { Metadata } from "next";
import { Highlight } from "@/components/Highlight";
import styles from "./not-found.module.css";

export const metadata: Metadata = { title: "Page not found", robots: { index: false, follow: false } };

/**
 * The 404 (the static export writes it to out/404.html, which Vercel serves for unknown paths). The wordmark's follower "o" has lost its
 * leader: a large orange ring drifts on a thin tether with nothing at the other end, where a faint dashed ring marks the missing leader.
 * Server-rendered, CSS-only motion, static under reduced motion.
 */
export default function NotFound() {
  return (
    <main className={styles.page} id="main">
      <div className={styles.fig} aria-hidden>
        <svg viewBox="0 0 360 200" width="360" height="200" focusable="false">
          <circle cx="62" cy="100" r="38" fill="none" stroke="#24262C" strokeWidth="9" strokeDasharray="7 9" />
          <g className={styles.drift}>
            <path d="M110 112 L212 128" stroke="#9A99A1" strokeWidth="2.5" strokeLinecap="round" fill="none" />
            <circle cx="262" cy="134" r="44" fill="none" stroke="#FF6A2B" strokeWidth="18" />
          </g>
        </svg>
      </div>
      <p className={`${styles.label} reveal`}>404</p>
      <h1 className={`${styles.title} reveal`} style={{ ["--i" as string]: 1 }}>
        This page has <Highlight>no leader</Highlight> to follow.
      </h1>
      <p className={styles.line}>The address you asked for does not exist, so there is nothing here to mirror.</p>
      <nav className={styles.links} aria-label="Where to go instead">
        <a href="/" className="btn btn-ghost">Back to the landing</a>
        <a href="/app/" className="btn btn-accent">Open App</a>
        <a href="/docs/" className="btn btn-ghost">Docs</a>
      </nav>
    </main>
  );
}
