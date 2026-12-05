import styles from "./Highlight.module.css";

/**
 * The one accent highlight. Use at most once per heading, on a word or a short phrase (scripts/lint-copy.mjs enforces it).
 * Not in the hero, which keeps its underline. The text is real text; the ink copy that wipes with the block is hidden from
 * assistive technology.
 */
export function Highlight({ children }: { children: string }) {
  return (
    <span className={styles.hl} data-hlmark>
      <span className={styles.bg} aria-hidden />
      <span className={styles.txt}>{children}</span>
      <span className={styles.ink} aria-hidden>
        {children}
      </span>
    </span>
  );
}
