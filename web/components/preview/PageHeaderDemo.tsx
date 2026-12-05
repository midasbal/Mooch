import { Replayable, ReplayButton } from "@/components/preview/Replayable";
import { Section } from "@/components/preview/Section";
import { vars } from "@/lib/css";

export function PageHeaderDemo() {
  return (
    <Section
      id="pageheader"
      n="3"
      title="In-app page header"
      lede="A small Instrument Serif italic label with a drawn arrow, over a very large, tightly tracked two-line heading. Each line enters with a blur, fade and rise (CSS keyframes, staggered by line, blur up to 8 px). Data tables and feeds do not get this."
    >
      <div className="ph-wrap">
        <div className="bd bd-dots" aria-hidden />
        <Replayable>
          <div style={{ position: "relative" }}>
            <p className="ph-label reveal" style={vars({ "--i": 0 })}>
              owner console
              <svg className="ph-arrow" viewBox="0 0 46 28" aria-hidden focusable="false">
                <path className="draw" pathLength={1} d="M3 6 C 14 4, 28 8, 36 20 M36 20 L 29 18 M36 20 L 38 12" style={vars({ "--d": "500ms" })} />
              </svg>
            </p>
            <h2 className="ph">
              <span className="line reveal" style={vars({ "--i": 1 })}>
                Your vault,
              </span>
              <span className="line reveal" style={vars({ "--i": 2 })}>
                at a glance.
              </span>
            </h2>
          </div>
        </Replayable>
      </div>
      <div style={{ marginTop: 20 }}>
        <ReplayButton />
      </div>
    </Section>
  );
}
