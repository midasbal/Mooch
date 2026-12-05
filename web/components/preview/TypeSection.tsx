import { Section } from "@/components/preview/Section";
import { CopyButton } from "@/components/CopyButton";
import { CurrentFonts } from "@/components/preview/CurrentFonts";
import { FONT_FACTS } from "@/lib/preview/fontFacts";
import { CONTRACTS } from "@/lib/deployments";
import { AMOUNTS, RECORDED_BUY, SPECIMEN_COLUMN } from "@/lib/facts";
import { shortHash } from "@/lib/css";

const SIZES = [12, 14, 16];

const COLUMN = SPECIMEN_COLUMN;
const VAULT_ADDRESS = CONTRACTS.vault.address;
const SAMPLE_HASH = RECORDED_BUY[0].hash;
const SAMPLE_AMOUNT = AMOUNTS.vaultReceives;

export function TypeSection() {
  return (
    <Section
      id="type"
      n="2"
      title="Type"
      lede="Switch the headline and UI grotesk and the mono in the control panel. The hero above is the headline specimen: 120 px, tracking -0.04em, reference-style lines, with an underline that draws itself."
    >
      <p className="small" style={{ marginTop: -16, marginBottom: 32 }}>
        <CurrentFonts />
      </p>

      <h3 className="eyebrow">Statement, Instrument Serif</h3>
      <p className="serif-statement serif" style={{ marginBottom: 56 }}>
        A vault that follows <em>one</em> wallet.
      </p>

      <h3 className="eyebrow">Mono, with tabular figures</h3>
      <div className="card" style={{ marginBottom: 32 }}>
        {SIZES.map((s) => (
          <div key={s} className="monorow" style={{ fontSize: s }}>
            <span className="sz">{s} px</span>
            <div style={{ display: "grid", gap: 6 }}>
              <code className="tnum">{VAULT_ADDRESS}</code>
              <code className="tnum">{SAMPLE_HASH}</code>
              <code className="tnum">{SAMPLE_AMOUNT}</code>
            </div>
          </div>
        ))}
        <div className="monorow">
          <span className="sz">truncated</span>
          <div className="hash-row">
            <code className="tnum" title={SAMPLE_HASH}>
              {shortHash(SAMPLE_HASH)}
            </code>
            <CopyButton value={SAMPLE_HASH} />
            <span className="small">full hash in the title and in the copy button</span>
          </div>
        </div>
        <div className="monorow" style={{ borderBottom: 0 }}>
          <span className="sz">zeros</span>
          <code style={{ fontSize: 28 }} aria-label="zero, capital O, eight">
            0O8 0O8 0O8 0000 OOOO
          </code>
        </div>
      </div>

      <h3 className="eyebrow">Tabular figures in the headline and UI grotesk (right aligned)</h3>
      <div className="grid-2" style={{ marginBottom: 32 }}>
        <div className="card">
          <p className="small" style={{ marginTop: 0 }}>
            Default figures
          </p>
          <div className="numcol" style={{ gridTemplateColumns: "auto" }}>
            {COLUMN.map((c) => (
              <div key={c}>{c}</div>
            ))}
          </div>
        </div>
        <div className="card">
          <p className="small" style={{ marginTop: 0 }}>
            <code>font-variant-numeric: tabular-nums</code>
          </p>
          <div className="numcol tnum" style={{ gridTemplateColumns: "auto" }}>
            {COLUMN.map((c) => (
              <div key={c}>{c}</div>
            ))}
          </div>
        </div>
      </div>

      <h3 className="eyebrow">What the shipped files support</h3>
      <div className="table-wrap">
        <table className="table">
          <thead>
            <tr>
              <th>Font</th>
              <th>Tabular figures</th>
              <th>Zero</th>
              <th>Weights</th>
              <th>Source</th>
            </tr>
          </thead>
          <tbody>
            {FONT_FACTS.map((f) => (
              <tr key={f.family}>
                <td>{f.family}</td>
                <td>{f.tnum}</td>
                <td>{f.zero}</td>
                <td>{f.weights}</td>
                <td className="mono small">{f.source}</td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
      <p className="small" style={{ marginTop: 12 }}>
        Measured on the exact files in web/fonts: the GSUB feature list and digit advance widths read with fontkit, and the zero glyph looked at in a Chromium render.
      </p>
    </Section>
  );
}
