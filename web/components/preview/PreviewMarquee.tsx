"use client";

import { useState } from "react";
import { Section } from "@/components/preview/Section";

const NAMES = ["Reactive Network", "Uniswap v4", "Unichain", "Base", "Foundry"];

export function BuiltOn() {
  const [paused, setPaused] = useState(false);

  return (
    <Section id="built-on" n="5" title="Built on" lede="An endless row of names set in text. It pauses on hover and on keyboard focus, and the pause button stops it for good. The second row is hidden from screen readers.">
      <div className="marquee-block" data-paused={paused ? "true" : "false"}>
      <div className="marquee" role="group" aria-label="Technologies Mooch is built on">
        <div className="marquee-inner">
          <ul>
            {NAMES.map((n) => (
              <li key={n}>{n}</li>
            ))}
          </ul>
          <ul aria-hidden="true">
            {NAMES.map((n) => (
              <li key={n}>{n}</li>
            ))}
          </ul>
        </div>
      </div>
      <div className="marquee-ctl">
        <button type="button" className="btn btn-ghost" aria-pressed={paused} onClick={() => setPaused((p) => !p)}>
          {paused ? "Play" : "Pause"} marquee
        </button>
      </div>
      </div>
      <p style={{ marginTop: 24, maxWidth: "60ch" }} className="muted">
        Mooch is built on these. It is not affiliated with, endorsed by or partnered with any of them.
      </p>
    </Section>
  );
}
