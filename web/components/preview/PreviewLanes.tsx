"use client";

import { useEffect, useRef, useState } from "react";
import { CopyButton } from "@/components/CopyButton";
import { LanesFigure } from "@/components/LanesFigure";
import { CHAINS, txUrl } from "@/lib/deployments";
import { AMOUNTS, RECORDED_BUY, receiptCommand } from "@/lib/facts";
import { fmtInt, shortHash } from "@/lib/css";
import { usePreview } from "@/lib/preview/preview";

const WHAT: Record<number, string> = {
  1: `Leader swaps ${AMOUNTS.leaderPays} ${AMOUNTS.leaderPaysToken} for ${AMOUNTS.leaderReceives} ${AMOUNTS.leaderReceivesToken}`,
  2: "Watcher is given the first transfer",
  3: "Watcher is given the second transfer, finds the pair, requests the callback",
  4: `Vault spends ${AMOUNTS.vaultSpends} ${AMOUNTS.vaultSpendsToken} and receives ${AMOUNTS.vaultReceives} ${AMOUNTS.vaultReceivesToken}`,
};

const RUN_SECONDS = 7;

// The timed wrapper for /preview: plays the trade once over seven seconds by driving --q and --qs of the shared figure.
export function PreviewLanes() {
  const { reduced } = usePreview();
  const [run, setRun] = useState(0);
  const box = useRef<HTMLDivElement>(null);

  useEffect(() => {
    const el = box.current;
    if (!el) return;
    const set = (q: number) => {
      el.style.setProperty("--q", q.toFixed(4));
      el.style.setProperty("--qs", q.toFixed(4));
    };
    if (reduced) {
      set(1);
      return;
    }
    let id = 0;
    const start = performance.now();
    const tick = (now: number) => {
      const q = Math.min(1, (now - start) / 1000 / RUN_SECONDS);
      set(q);
      if (q < 1) id = requestAnimationFrame(tick);
    };
    set(0);
    id = requestAnimationFrame(tick);
    return () => cancelAnimationFrame(id);
  }, [run, reduced]);

  return (
    <div className="lanes-wrap">
      <figure style={{ margin: 0 }} aria-labelledby="lanes-caption">
        <div className="lanes-head">
          <p id="lanes-caption" className="eyebrow">
            A recorded testnet trade
          </p>
          <button type="button" className="btn btn-ghost" onClick={() => setRun((n) => n + 1)}>
            Replay
          </button>
        </div>
        <div ref={box}>
          <LanesFigure live />
        </div>
        <ol className="steps">
          {RECORDED_BUY.map((s) => (
            <li key={s.n}>
              <span className="n" aria-hidden>
                {s.n}
              </span>
              <div>
                <div>
                  <span className="sr">Step {s.n}. </span>
                  {WHAT[s.n]}
                </div>
                <div className="meta">
                  <span>{CHAINS[s.chain].name}</span>
                  <span className="tnum">block {fmtInt(s.block)}</span>
                  <a href={txUrl(s.chain, s.hash)} target="_blank" rel="noopener noreferrer" className="tnum" title={s.hash}>
                    {shortHash(s.hash)}
                  </a>
                  <CopyButton value={receiptCommand(s)} label="Copy command" ariaLabel={`Copy the cast receipt command for step ${s.n}`} />
                </div>
              </div>
            </li>
          ))}
        </ol>
        <p className="small" style={{ marginTop: 18 }}>
          Source: docs/evidence/full-loop.md, example 1 (live proof 2, 2026-12-01). Steps are in order of cause. Block
          timestamps from three chains are not one clock, so no timings are shown.
        </p>
      </figure>
    </div>
  );
}
