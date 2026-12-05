import styles from "./ui.module.css";

export type Kind = "ok" | "warn" | "bad" | "info";

/** Four silhouettes, so a state never depends on colour alone: circle (fine), triangle (needs a look), square (wrong), ring (neutral or off). */
export function Shape({ kind }: { kind: Kind }) {
  switch (kind) {
    case "ok":
      return (
        <svg viewBox="0 0 12 12" aria-hidden focusable="false">
          <circle cx="6" cy="6" r="5" fill="currentColor" />
        </svg>
      );
    case "warn":
      return (
        <svg viewBox="0 0 12 12" aria-hidden focusable="false">
          <path d="M6 0.8 L11.4 10.8 H0.6 Z" fill="currentColor" />
        </svg>
      );
    case "bad":
      return (
        <svg viewBox="0 0 12 12" aria-hidden focusable="false">
          <rect x="1" y="1" width="10" height="10" fill="currentColor" />
        </svg>
      );
    case "info":
      return (
        <svg viewBox="0 0 12 12" aria-hidden focusable="false">
          <circle cx="6" cy="6" r="4.2" fill="none" stroke="currentColor" strokeWidth="1.8" />
        </svg>
      );
  }
}

/** A state: one of the four shapes and a word. `quiet` mutes the word, `muted` mutes the shape too (conditions, not faults). */
export function StatePill({
  kind,
  children,
  muted = false,
  quiet = false,
  outlined = false,
}: {
  kind: Kind;
  children: React.ReactNode;
  muted?: boolean;
  quiet?: boolean;
  /** a bordered pill, as in the foundations preview */
  outlined?: boolean;
}) {
  return (
    <span className={styles.pill} data-kind={muted ? "muted" : kind} data-quiet={quiet ? "true" : undefined} data-outlined={outlined ? "true" : undefined}>
      <Shape kind={kind} />
      <span>{children}</span>
    </span>
  );
}
