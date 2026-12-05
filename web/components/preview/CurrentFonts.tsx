"use client";

import { usePreview, type GroteskKey, type MonoKey } from "@/lib/preview/preview";

const GROTESK: Record<GroteskKey, string> = {
  instrument: "Instrument Sans",
  hanken: "Hanken Grotesk",
  schibsted: "Schibsted Grotesk",
  geist: "Geist",
};
const MONO: Record<MonoKey, string> = { geist: "Geist Mono", plex: "IBM Plex Mono" };

export function CurrentFonts() {
  const { state } = usePreview();
  return (
    <span>
      Now showing: {GROTESK[state.grotesk]} for headlines and UI, {MONO[state.mono]} for mono, Instrument Serif for statements.
    </span>
  );
}
