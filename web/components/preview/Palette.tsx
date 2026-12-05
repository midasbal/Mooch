import { ACCENTS, BASE_TOKENS, INK, STATE_TOKENS, SURFACE, TRADE_TOKENS, type Token } from "@/lib/preview/tokens";
import { contrast, fmt, hue } from "@/lib/preview/contrast";
import { Section } from "@/components/preview/Section";

function verdict(t: Token, onInk: number): { text: string; cls: string } {
  if (t.role === "surface") return { text: "surface", cls: "na" };
  if (t.role === "decoration") return { text: onInk >= 3 ? "3:1 ok" : "decoration only", cls: "warnc" };
  if (t.role === "control") return { text: onInk >= 3 ? "3:1 control ok" : "fails 3:1", cls: onInk >= 3 ? "pass" : "warnc" };
  return { text: onInk >= 4.5 ? "AA text ok" : "fails AA", cls: onInk >= 4.5 ? "pass" : "warnc" };
}

function Swatch({ t }: { t: Token }) {
  const onInk = contrast(t.hex, INK);
  const onSurface = contrast(t.hex, SURFACE);
  const v = verdict(t, onInk);
  return (
    <div className="swatch">
      <div className="chip" style={{ background: t.hex }} />
      <div className="body">
        <div className="nm">{t.name}</div>
        <div className="small">{t.note}</div>
        <dl>
          <dt>hex</dt>
          <dd>{t.hex.toUpperCase()}</dd>
          <dt>on ink</dt>
          <dd className="tnum">{fmt(onInk)}</dd>
          <dt>on surface</dt>
          <dd className="tnum">{fmt(onSurface)}</dd>
          <dt>verdict</dt>
          <dd className={v.cls}>{v.text}</dd>
        </dl>
      </div>
    </div>
  );
}

export function Palette() {
  return (
    <Section id="palette" n="1" title="Palette" lede="Tokens from the design review. Contrast is WCAG 2.x, computed from the hex values when the page is built. Use the accent switch in the control panel to see the whole page change.">
      <h3 className="eyebrow">Base</h3>
      <div className="swatches">
        {BASE_TOKENS.map((t) => (
          <Swatch key={t.name} t={t} />
        ))}
      </div>

      <h3 className="eyebrow" style={{ marginTop: 48 }}>
        Accent options. The live accent is the one chosen in the panel
      </h3>
      <div className="table-wrap">
        <table className="table" id="accent-table">
          <thead>
            <tr>
              <th>Option</th>
              <th>Hex</th>
              <th>Hue</th>
              <th>On ink</th>
              <th>Ink on accent</th>
              <th>For</th>
              <th>Against</th>
            </tr>
          </thead>
          <tbody>
            {ACCENTS.map((a) => (
              <tr key={a.key} data-accent-row={a.key}>
                <td>
                  <span style={{ display: "inline-flex", alignItems: "center", gap: 10 }}>
                    <span aria-hidden style={{ width: 16, height: 16, borderRadius: 4, background: a.hex, display: "inline-block" }} />
                    {a.letter} {a.name}
                  </span>
                </td>
                <td className="mono">{a.hex}</td>
                <td className="mono tnum">{hue(a.hex)}</td>
                <td className="mono tnum">{fmt(contrast(a.hex, INK))}</td>
                <td className="mono tnum">{fmt(contrast(INK, a.hex))}</td>
                <td>{a.for}</td>
                <td>{a.against}</td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
      <p className="small" style={{ marginTop: 12 }}>
        Bone text on the orange accent would be {fmt(contrast("#ECE9E2", "#FF6A2B"))}, which fails. Text on the accent is always ink.
      </p>
      <div className="btn-row" style={{ marginTop: 20 }}>
        <a href="#palette" className="btn btn-accent">
          Primary action
        </a>
        <a href="#palette" className="btn btn-ghost">
          Secondary
        </a>
        <a href="#palette" className="btn btn-ghost focus-demo">
          Focus ring (bone, 2 px)
        </a>
      </div>

      <h3 className="eyebrow" style={{ marginTop: 48 }}>
        State colours. Used only for state, always with a word and a shape
      </h3>
      <div className="swatches">
        {STATE_TOKENS.map((t) => (
          <Swatch key={t.name} t={t} />
        ))}
      </div>

      <h3 className="eyebrow" style={{ marginTop: 48 }}>
        Buy and sell. Never used for status
      </h3>
      <div className="swatches">
        {TRADE_TOKENS.map((t) => (
          <Swatch key={t.name} t={t} />
        ))}
      </div>
      <p className="small" style={{ marginTop: 12 }}>
        Hue distance from the orange accent (hue {hue("#FF6A2B")}): warn {hue("#D9C35B")}, bad {hue("#E5484D")}, info {hue("#7C8CA8")}. The review asked for state hues well clear of the accent.
      </p>
    </Section>
  );
}
