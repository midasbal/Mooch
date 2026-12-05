"use client";

import { useEffect, useRef, useState } from "react";
import styles from "./docs.module.css";

export function CopyMarkdown({ md }: { md: string }) {
  const [state, setState] = useState<"idle" | "done" | "fail">("idle");
  const t = useRef<ReturnType<typeof setTimeout> | null>(null);
  useEffect(() => () => { if (t.current) clearTimeout(t.current); }, []);
  async function copy() {
    try {
      await navigator.clipboard.writeText(md);
      setState("done");
    } catch {
      setState("fail");
    }
    if (t.current) clearTimeout(t.current);
    t.current = setTimeout(() => setState("idle"), 2200);
  }
  return (
    <button type="button" className={styles.pill} onClick={() => void copy()}>
      {state === "done" ? "Copied" : state === "fail" ? "Could not copy" : "Copy Markdown"}
      <span className="sr" role="status">{state === "done" ? "The page source was copied." : state === "fail" ? "Copying was refused by the browser." : ""}</span>
    </button>
  );
}
