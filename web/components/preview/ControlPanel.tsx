"use client";

import { useId, useState } from "react";
import {
  usePreview,
  type AccentKey,
  type BackdropKey,
  type GroteskKey,
  type MonoKey,
  type MotionKey,
  type PreviewState,
} from "@/lib/preview/preview";

interface Option<T extends string> {
  value: T;
  label: string;
}

const ACCENT: Option<AccentKey>[] = [
  { value: "orange", label: "A orange" },
  { value: "blue", label: "B blue" },
  { value: "chartreuse", label: "C chartreuse" },
];
const GROTESK: Option<GroteskKey>[] = [
  { value: "instrument", label: "Instrument Sans" },
  { value: "hanken", label: "Hanken Grotesk" },
  { value: "schibsted", label: "Schibsted Grotesk" },
  { value: "geist", label: "Geist" },
];
const MONO: Option<MonoKey>[] = [
  { value: "geist", label: "Geist Mono" },
  { value: "plex", label: "IBM Plex Mono" },
];
const BACKDROP: Option<BackdropKey>[] = [
  { value: "dots", label: "Dot grid" },
  { value: "lanes", label: "Three lanes" },
  { value: "plain", label: "Plain ink" },
];
const MOTION: Option<MotionKey>[] = [
  { value: "system", label: "System setting" },
  { value: "reduce", label: "Reduced (emulate)" },
];

function Field<K extends keyof PreviewState>({
  name,
  label,
  options,
}: {
  name: K;
  label: string;
  options: Option<PreviewState[K] & string>[];
}) {
  const { state, set } = usePreview();
  const id = useId();
  return (
    <span className="panel-field">
      <label htmlFor={id}>{label}</label>
      <select id={id} value={state[name]} onChange={(e) => set(name, e.target.value as PreviewState[K])}>
        {options.map((o) => (
          <option key={o.value} value={o.value}>
            {o.label}
          </option>
        ))}
      </select>
    </span>
  );
}

export function ControlPanel() {
  const { bumpReplay, reduced } = usePreview();
  // On narrow screens the bar starts closed so it does not cover the page. On wide screens it is always open.
  const [open, setOpen] = useState(false);

  return (
    <aside className="panel" aria-label="Preview controls" data-open={open ? "true" : "false"}>
      <strong>Preview</strong>
      <button type="button" className="panel-toggle" aria-expanded={open} aria-controls="panel-fields" onClick={() => setOpen((o) => !o)}>
        {open ? "Hide controls" : "Show controls"}
      </button>
      <div id="panel-fields" className="panel-fields">
        <Field name="accent" label="Accent" options={ACCENT} />
        <Field name="grotesk" label="Headline and UI" options={GROTESK} />
        <Field name="mono" label="Mono" options={MONO} />
        <Field name="backdrop" label="Hero backdrop" options={BACKDROP} />
        <Field name="motion" label="Motion" options={MOTION} />
      </div>
      <button type="button" className="panel-btn" onClick={bumpReplay}>
        Replay reveals
      </button>
      <p className="panel-status" role="status">
        Motion: {reduced ? "reduced" : "full"}
      </p>
    </aside>
  );
}
