"use client";

import { useId, type ReactNode } from "react";
import { Shape } from "@/components/ui/StatePill";
import styles from "./fields.module.css";

/** A labelled input with its unit, the contract's bound beside it, and an error in the contract's words (a square marks it: never colour alone). */
export function TextField({
  label,
  value,
  onChange,
  unit,
  hint,
  error,
  placeholder,
  inputMode = "text",
  mono = true,
  maxLength,
  readOnly,
  action,
}: {
  label: string;
  value: string;
  onChange: (v: string) => void;
  unit?: string;
  hint?: ReactNode;
  error?: string;
  placeholder?: string;
  inputMode?: "text" | "decimal" | "numeric";
  mono?: boolean;
  maxLength?: number;
  readOnly?: boolean;
  /** a small button beside the field, such as "Use the maximum" */
  action?: ReactNode;
}) {
  const id = useId();
  const d = [hint ? `${id}-h` : "", error ? `${id}-e` : ""].filter(Boolean).join(" ") || undefined;
  return (
    <div className={styles.field} data-invalid={error ? "true" : undefined}>
      <label htmlFor={id}>{label}</label>
      <div className={styles.row}>
        <div className={styles.box}>
          <input id={id} type="text" inputMode={inputMode} value={value} onChange={(e) => onChange(e.target.value)} placeholder={placeholder} autoComplete="off" spellCheck={false} autoCapitalize="off" aria-invalid={error ? true : undefined} aria-describedby={d} maxLength={maxLength} readOnly={readOnly} className={mono ? styles.mono : undefined} />
          {unit && <span className={styles.unit}>{unit}</span>}
        </div>
        {action}
      </div>
      {hint && (
        <p id={`${id}-h`} className={styles.hint}>
          {hint}
        </p>
      )}
      {error && (
        <p id={`${id}-e`} className={styles.err} role="alert">
          <Shape kind="bad" />
          <span>{error}</span>
        </p>
      )}
    </div>
  );
}

export function SelectField({ label, value, onChange, options, hint }: { label: string; value: string; onChange: (v: string) => void; options: { value: string; label: string }[]; hint?: ReactNode }) {
  const id = useId();
  return (
    <div className={styles.field}>
      <label htmlFor={id}>{label}</label>
      <div className={styles.box}>
        <select id={id} value={value} onChange={(e) => onChange(e.target.value)} aria-describedby={hint ? `${id}-h` : undefined}>
          {options.map((o) => (
            <option key={o.value} value={o.value}>
              {o.label}
            </option>
          ))}
        </select>
      </div>
      {hint && (
        <p id={`${id}-h`} className={styles.hint}>
          {hint}
        </p>
      )}
    </div>
  );
}

export function FormGrid({ children, cols = 2 }: { children: ReactNode; cols?: 1 | 2 | 3 }) {
  return (
    <div className={styles.grid} data-cols={cols}>
      {children}
    </div>
  );
}
