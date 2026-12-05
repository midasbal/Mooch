"use client";

import { useEffect, useRef, useState } from "react";

/** Copies `value`. Shows "Copied" for a moment and says so to screen readers. */
export function CopyButton({
  value,
  label = "Copy",
  ariaLabel,
  className = "copy",
}: {
  value: string;
  label?: string;
  /** what a screen reader hears; defaults to the label plus the value */
  ariaLabel?: string;
  className?: string;
}) {
  const [copied, setCopied] = useState(false);
  const timer = useRef<ReturnType<typeof setTimeout> | null>(null);

  useEffect(
    () => () => {
      if (timer.current) clearTimeout(timer.current);
    },
    [],
  );

  async function copy() {
    try {
      await navigator.clipboard.writeText(value);
    } catch {
      const ta = document.createElement("textarea");
      ta.value = value;
      ta.setAttribute("readonly", "");
      ta.style.position = "fixed";
      ta.style.opacity = "0";
      document.body.appendChild(ta);
      ta.select();
      document.execCommand("copy");
      document.body.removeChild(ta);
    }
    setCopied(true);
    if (timer.current) clearTimeout(timer.current);
    timer.current = setTimeout(() => setCopied(false), 1600);
  }

  return (
    <>
      <button type="button" className={className} onClick={copy} aria-label={ariaLabel ?? `${label} ${value}`}>
        {copied ? "Copied" : label}
      </button>
      <span className="sr" role="status" aria-live="polite">
        {copied ? "Copied to clipboard" : ""}
      </span>
    </>
  );
}
