import { PreviewLanes } from "@/components/preview/PreviewLanes";
import { Replayable } from "@/components/preview/Replayable";
import { vars } from "@/lib/css";

// 370 x 10 viewBox, scaled uniformly by aspect-ratio 37:1 in CSS, so the stroke keeps its proportions at any text size.
const UNDERLINE = "M2 6.6 C 38 3.2, 72 8.4, 112 5.2 S 182 2.6, 224 6 S 300 8.1, 368 3.4";

export function Hero() {
  return (
    <section id="top" className="hero" aria-labelledby="hero-title">
      <div className="wrap">
        <div className="hero-grid">
          <div className="bd bd-dots" aria-hidden />
          <Replayable>
            <h1 id="hero-title" className="hl">
              <span className="line reveal" style={vars({ "--i": 0 })}>
                A wallet you follow swaps on Unichain.
              </span>
              <span className="line grey reveal" style={vars({ "--i": 1 })}>
                Your vault follows on Base.
              </span>
              <span className="line reveal" style={vars({ "--i": 2 })}>
                <span className="phrase">
                  in about a second
                  <svg className="underline" viewBox="0 0 370 10" preserveAspectRatio="none" aria-hidden focusable="false">
                    <path className="draw" pathLength={1} d={UNDERLINE} style={vars({ "--d": "1300ms" })} />
                  </svg>
                </span>
                .
              </span>
            </h1>
          </Replayable>

          <p className="hero-note small">
            Specimen copy, for type and layout only. Shown at 120 px with -0.04em tracking when the window is 1333 px wide
            or more, and scaled down below that. The final wording follows section 2 of the design review.
          </p>
          <div className="hero-actions">
            <a href="#enter" className="btn btn-accent btn-lg">
              Open App
            </a>
            <a href="#type" className="btn btn-ghost btn-lg">
              Docs
            </a>
          </div>

          <PreviewLanes />
        </div>
      </div>
    </section>
  );
}
