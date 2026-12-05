import styles from "./Highlight.module.css";

/**
 * The one accent highlight. Use at most once per heading, on a word or a short phrase (scripts/lint-copy.mjs enforces it).
 * Not in the hero, which keeps its underline. The text is real text, once. The ink copy that wipes with the block is not text at all: it
 * is a CSS pseudo-element that draws the phrase from `data-t`, so it is never read by a screen reader, never selected or copied, never in
 * innerText, and never found by the browser's find. (It used to be a second text node hidden with aria-hidden, which still copied twice.)
 */
export function Highlight({ children }: { children: string }) {
  return (
    <span className={styles.hl} data-hlmark>
      <span className={styles.bg} aria-hidden />
      <span className={styles.txt}>{children}</span>
      <span className={styles.ink} aria-hidden data-t={children} />
    </span>
  );
}
