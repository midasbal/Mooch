"use client";

import { createContext, useCallback, useContext, useEffect, useMemo, useState, type ReactNode } from "react";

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

export const DEFAULTS: PreviewState = {
  accent: "orange",
  grotesk: "instrument",
  mono: "geist",
  backdrop: "dots",
  motion: "system",
};

const STORAGE_KEY = "mooch-foundations-preview";

interface Ctx {
  state: PreviewState;
  set: <K extends keyof PreviewState>(key: K, value: PreviewState[K]) => void;
  replay: number;
  bumpReplay: () => void;
  reduced: boolean;
}

const PreviewContext = createContext<Ctx | null>(null);

function apply(state: PreviewState) {
  const el = document.documentElement;
  el.dataset.accent = state.accent;
  el.dataset.grotesk = state.grotesk;
  el.dataset.mono = state.mono;
  el.dataset.backdrop = state.backdrop;
  el.dataset.motion = state.motion;
}

export function PreviewProvider({ children }: { children: ReactNode }) {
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
    apply(state);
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

  return <PreviewContext.Provider value={value}>{children}</PreviewContext.Provider>;
}

export function usePreview(): Ctx {
  const ctx = useContext(PreviewContext);
  if (!ctx) throw new Error("usePreview must be used inside PreviewProvider");
  return ctx;
}
