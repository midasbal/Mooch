"use client";

import { fmtBlock } from "@/lib/app/format";
import { vars } from "@/lib/css";
import type { Outcome } from "@/lib/app/describe";
import styles from "./loop.module.css";

export interface LoopPoint {
  block?: number;
  /** a link target for the block, e.g. the transaction */
  label?: string;
}

/**
 * The loop of one trade (APP-plan 5.3): the leader swaps on Unichain, the watcher reacts on Lasna, the vault answers on Base.
 * Each marker is lit only when an event for it exists, and carries that event's real block number. It has three markers because only
 * three steps have events. `play` lights them one after the other over 2.4 s ("order, not timing"); otherwise the finished picture shows.
 * Only opacity and transform ever animate.
 */
export function LoopFigure({
  unichain,
  lasna,
  base,
  outcome,
  play = false,
  compact = false,
  caption,
}: {
  unichain?: LoopPoint;
  lasna?: LoopPoint;
  base?: LoopPoint;
  outcome: Outcome;
  play?: boolean;
  compact?: boolean;
  caption?: string;
}) {
  const shape = outcome === "bought" || outcome === "sold" ? "circle" : outcome === "skipped" || outcome === "watcher-skipped" ? "triangle" : outcome === "no-event" ? "square" : "ring";
  const lanes = [
    { name: "Unichain", step: "The leader swaps", p: unichain, x: 14, shape: "circle" as const },
    { name: "Lasna", step: "The watcher reacts", p: lasna, x: 50, shape: "circle" as const },
    { name: "Base", step: base ? "The vault answers" : "The vault has not answered", p: base, x: 86, shape },
  ];
  return (
    <figure className={`${styles.fig} ${compact ? styles.compact : ""}`} data-play={play ? "true" : "false"} aria-label={caption ?? "The three steps of this trade"}>
      <div className={styles.lanes}>
        {lanes.map((l, i) => {
          const lit = l.p?.block !== undefined;
          return (
            <div key={l.name} className={styles.lane} style={vars({ "--n": i })}>
              <span className={styles.name}>{l.name}</span>
              <span className={styles.track} aria-hidden />
              <span className={styles.mk} data-shape={lit ? l.shape : "ring"} data-lit={lit ? "true" : "false"} style={vars({ "--x": l.x / 100 })} aria-hidden />
              <span className={styles.blk} style={vars({ "--x": l.x / 100 })}>
                {lit ? <>block {fmtBlock(l.p!.block!)}</> : <span className={styles.none}>no event yet</span>}
              </span>
            </div>
          );
        })}
      </div>
      <figcaption className="sr">
        {lanes.map((l) => `${l.name}: ${l.p?.block !== undefined ? `block ${fmtBlock(l.p.block)}` : "no event"}. `).join("")}
      </figcaption>
    </figure>
  );
}
