"use client";

import { Fragment, type ReactNode } from "react";
import { usePreview } from "@/lib/preview/preview";

// Remounts its children when the control panel's replay button is pressed, so CSS reveals run again.
export function Replayable({ children }: { children: ReactNode }) {
  const { replay } = usePreview();
  return <Fragment key={replay}>{children}</Fragment>;
}

export function ReplayButton({ label = "Replay reveals" }: { label?: string }) {
  const { bumpReplay } = usePreview();
  return (
    <button type="button" className="btn btn-ghost" onClick={bumpReplay}>
      {label}
    </button>
  );
}
