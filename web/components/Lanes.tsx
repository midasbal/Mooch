"use client";

import { useState } from "react";
import { CopyButton } from "@/components/CopyButton";
import { fmtInt, shortHash, vars } from "@/lib/css";
import { LANES, RECORDED_BUY } from "@/lib/recordedTrade";

// Where each step sits on its lane, and when the travelling pulse reaches it (7 s run, see styles/motion.css).
const MARKERS = [
  { n: 1, left: "12%", top: "16.667%", at: "0.1s" },
  { n: 2, left: "38%", top: "50%", at: "2.1s" },
  { n: 3, left: "52%", top: "50%", at: "3.5s" },
  { n: 4, left: "86%", top: "83.333%", at: "5.6s" },
];

export function Lanes() {
  const [run, setRun] = useState(0);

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

        <div key={run} className="lanes-body" aria-hidden>
          <div className="lanes-labels">
            {LANES.map((l) => (
              <div key={l.key} className="lane-label">
                {l.label}
              </div>
            ))}
          </div>
          <div className="lanes-tracks">
            <span className="lane-line l0" />
            <span className="lane-line l1" />
            <span className="lane-line l2" />
            {MARKERS.map((m) => (
              <span key={m.n} className="marker lit" style={{ ...vars({ "--at": m.at }), left: m.left, top: m.top }}>
                {m.n}
              </span>
            ))}
            <span className="pulse" />
          </div>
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
                  {s.what}
                </div>
                <div className="meta">
                  <span>{s.chain}</span>
                  <span className="tnum">block {fmtInt(s.block)}</span>
                  <a href={s.href} target="_blank" rel="noopener noreferrer" className="tnum" title={s.hash}>
                    {shortHash(s.hash)}
                  </a>
                  <CopyButton value={s.hash} />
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
