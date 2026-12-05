"use client";

import { createContext, useCallback, useContext, useEffect, useMemo, useRef, useState, type ReactNode } from "react";

export type AccentKey = "orange" | "blue" | "chartreuse";
export type GroteskKey = "instrument" | "hanken" | "schibsted" | "geist";
export type MonoKey = "geist" | "plex";
export type BackdropKey = "dots" | "lanes" | "plain";
export type MotionKey = "system" | "reduce";

export interface PreviewState {
  accent: AccentKey;
  grotesk: GroteskKey;
  mono: MonoKey;
  backdrop: BackdropKey;
  motion: MotionKey;
}

// The decided choices. The panel can still switch away from them on /preview.
export const DEFAULTS: PreviewState = {
  accent: "orange",
  grotesk: "schibsted",
  mono: "geist",
  backdrop: "plain",
  motion: "system",
};

const STORAGE_KEY = "mooch-foundations-preview-v2";

interface Ctx {
  state: PreviewState;
  set: <K extends keyof PreviewState>(key: K, value: PreviewState[K]) => void;
  replay: number;
  bumpReplay: () => void;
  reduced: boolean;
}

const PreviewContext = createContext<Ctx | null>(null);

function apply(el: HTMLElement, state: PreviewState) {
  el.dataset.accent = state.accent;
  el.dataset.grotesk = state.grotesk;
  el.dataset.mono = state.mono;
  el.dataset.backdrop = state.backdrop;
  el.dataset.motion = state.motion;
}

// The choices are data attributes on one wrapper (.preview-root), not on <html>, so they cannot leak into the landing.
export function PreviewProvider({ children, fontClasses }: { children: ReactNode; fontClasses: string }) {
  const root = useRef<HTMLDivElement>(null);
  const [state, setState] = useState<PreviewState>(DEFAULTS);
  const [replay, setReplay] = useState(0);
  const [systemReduced, setSystemReduced] = useState(false);

  // Restore a saved choice after hydration, then keep the html data attributes in step with the state.
  useEffect(() => {
    try {
      const raw = window.localStorage.getItem(STORAGE_KEY);
      if (raw) setState({ ...DEFAULTS, ...(JSON.parse(raw) as Partial<PreviewState>) });
    } catch {
      /* storage can be blocked, the defaults are fine */
    }
  }, []);

  useEffect(() => {
    if (root.current) apply(root.current, state);
    try {
      window.localStorage.setItem(STORAGE_KEY, JSON.stringify(state));
    } catch {
      /* ignore */
    }
  }, [state]);

  useEffect(() => {
    const mq = window.matchMedia("(prefers-reduced-motion: reduce)");
    const on = () => setSystemReduced(mq.matches);
    on();
    mq.addEventListener("change", on);
    return () => mq.removeEventListener("change", on);
  }, []);

  const set = useCallback<Ctx["set"]>((key, value) => setState((s) => ({ ...s, [key]: value })), []);
  const bumpReplay = useCallback(() => setReplay((n) => n + 1), []);

  const value = useMemo<Ctx>(
    () => ({ state, set, replay, bumpReplay, reduced: systemReduced || state.motion === "reduce" }),
    [state, set, replay, bumpReplay, systemReduced],
  );

  return (
    <PreviewContext.Provider value={value}>
      <div
        ref={root}
        className={`preview-root ${fontClasses}`}
        data-accent={DEFAULTS.accent}
        data-grotesk={DEFAULTS.grotesk}
        data-mono={DEFAULTS.mono}
        data-backdrop={DEFAULTS.backdrop}
        data-motion={DEFAULTS.motion}
      >
        {children}
      </div>
    </PreviewContext.Provider>
  );
}

export function usePreview(): Ctx {
  const ctx = useContext(PreviewContext);
  if (!ctx) throw new Error("usePreview must be used inside PreviewProvider");
  return ctx;
}

/** Same as usePreview, but returns null outside the provider, so shared components also work on the landing. */
export function usePreviewOptional(): Ctx | null {
  return useContext(PreviewContext);
}
