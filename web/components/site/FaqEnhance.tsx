"use client";

import { useEffect } from "react";

/**
 * Two small things the native <details> cannot do:
 *  - deep links: #faq-<slug> opens that question and brings it into view, on load and when the hash changes
 *  - keys: Arrow Down and Arrow Up move between the questions, Home and End jump to the first and the last
 * Enter and Space already toggle a summary. Renders nothing.
 */
export function FaqEnhance() {
  useEffect(() => {
    const open = () => {
      const id = decodeURIComponent(window.location.hash.slice(1));
      if (!id.startsWith("faq-")) return;
      const el = document.getElementById(id);
      if (el instanceof HTMLDetailsElement) {
        el.open = true; // the browser closes the others (same name)
        el.scrollIntoView({ block: "start" });
        // The row that was open closes with a height animation, which moves this one up. Settle on it once that has finished.
        window.setTimeout(() => el.scrollIntoView({ block: "start" }), 400);
      }
    };

    const onKey = (e: KeyboardEvent) => {
      const t = e.target as HTMLElement | null;
      if (!t || t.tagName !== "SUMMARY") return;
      const list = t.closest("[data-faq-list]");
      if (!list) return;
      const rows = Array.from(list.querySelectorAll<HTMLElement>(":scope > details > summary"));
      const i = rows.indexOf(t);
      let next = -1;
      if (e.key === "ArrowDown") next = Math.min(rows.length - 1, i + 1);
      else if (e.key === "ArrowUp") next = Math.max(0, i - 1);
      else if (e.key === "Home") next = 0;
      else if (e.key === "End") next = rows.length - 1;
      if (next < 0) return;
      e.preventDefault();
      rows[next].focus();
    };

    open();
    window.addEventListener("hashchange", open);
    document.addEventListener("keydown", onKey);
    return () => {
      window.removeEventListener("hashchange", open);
      document.removeEventListener("keydown", onKey);
    };
  }, []);
  return null;
}
