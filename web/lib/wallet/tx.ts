"use client";
// The transactions this visit has started and how far each has got: the source of the stage toast (APP-plan 5.4). A stage lights when
// the real event happens. A small external store, in the first load; nothing here knows about wallets or chains beyond names.
import { useSyncExternalStore } from "react";

export const STAGES = ["signed", "submitted", "included", "readback", "confirmed"] as const;
export type Stage = (typeof STAGES)[number];

export interface StageState {
  state: "waiting" | "pending" | "done" | "failed";
  /** ms since the transaction started, when it happened */
  at?: number;
  detail?: string;
}

export interface TxRecord {
  id: string;
  title: string;
  chainName: string;
  startedAt: number;
  stages: Record<Stage, StageState>;
  hash?: string;
  explorerUrl?: string;
  block?: number;
  /** what was read back, in words ("Mirroring is now off, read at block 67,790,001") */
  readBack?: string;
  /** the fee, from the sender's balance change, in words */
  fee?: string;
  /** set when the transaction did not work: the stage it stopped at, and why */
  failure?: { stage: Stage; reason: string };
  closed: boolean;
}

let records: TxRecord[] = [];
const listeners = new Set<() => void>();
const emit = () => listeners.forEach((l) => l());

export function startTx(id: string, title: string, chainName: string): TxRecord {
  const rec: TxRecord = {
    id,
    title,
    chainName,
    startedAt: Date.now(),
    stages: { signed: { state: "pending" }, submitted: { state: "waiting" }, included: { state: "waiting" }, readback: { state: "waiting" }, confirmed: { state: "waiting" } },
    closed: false,
  };
  records = [rec, ...records].slice(0, 5);
  emit();
  return rec;
}

export function updateTx(id: string, patch: (r: TxRecord) => void) {
  records = records.map((r) => {
    if (r.id !== id) return r;
    const next = { ...r, stages: { ...r.stages } };
    patch(next);
    return next;
  });
  emit();
}

export const stageDone = (r: TxRecord, s: Stage, detail?: string) => {
  r.stages[s] = { state: "done", at: Date.now() - r.startedAt, detail };
  const i = STAGES.indexOf(s);
  if (STAGES[i + 1] && r.stages[STAGES[i + 1]].state === "waiting") r.stages[STAGES[i + 1]] = { state: "pending" };
};
export const stageFail = (r: TxRecord, s: Stage, reason: string) => {
  r.stages[s] = { state: "failed", at: Date.now() - r.startedAt, detail: reason };
  r.failure = { stage: s, reason };
};
export const closeTx = (id: string) => updateTx(id, (r) => void (r.closed = true));

export function useTxs(): TxRecord[] {
  return useSyncExternalStore(
    (cb) => {
      listeners.add(cb);
      return () => listeners.delete(cb);
    },
    () => records,
    () => records,
  );
}
