"use client";

import { useId, useRef, type ReactNode } from "react";
import styles from "./ui.module.css";

/**
 * A button and a native popover (the `popover` attribute): light dismiss, Escape and focus return come from the platform. The
 * panel is in the top layer, so it is placed with fixed coordinates under the button each time it opens.
 */
export function Popover({
  button,
  buttonClassName,
  buttonLabel,
  children,
  align = "left",
  sheet = false,
  panelLabel,
}: {
  button: ReactNode;
  buttonClassName?: string;
  buttonLabel?: string;
  children: ReactNode;
  align?: "left" | "right";
  /** a full-width sheet under the page's pill (the small-screen menu) */
  sheet?: boolean;
  panelLabel: string;
}) {
  const id = useId();
  const trigger = useRef<HTMLButtonElement>(null);

  function place(e: React.ToggleEvent<HTMLDivElement>) {
    if (e.newState !== "open") return;
    const el = e.currentTarget;
    const t = trigger.current;
    if (!t) return;
    const r = t.getBoundingClientRect();
    if (sheet) {
      el.style.top = `${Math.round(r.bottom + 10)}px`;
      el.style.left = "12px";
      el.style.right = "12px";
      el.style.maxWidth = "none";
      el.style.width = "auto"; // the browser default for a popover is fit-content, which would ignore left and right
      return;
    }
    el.style.top = `${Math.round(r.bottom + 8)}px`;
    const w = el.offsetWidth;
    const left = align === "right" ? r.right - w : r.left;
    el.style.left = `${Math.round(Math.max(12, Math.min(left, window.innerWidth - w - 12)))}px`;
  }

  return (
    <>
      <button ref={trigger} type="button" className={buttonClassName} popoverTarget={id} aria-label={buttonLabel}>
        {button}
      </button>
      <div id={id} popover="auto" className={styles.pop} onToggle={place} role="dialog" aria-label={panelLabel}>
        {children}
      </div>
    </>
  );
}
