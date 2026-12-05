import { Logo, type LogoVariant } from "@/components/Logo";
import { Section } from "@/components/preview/Section";

const SIZES = [16, 24, 48, 160];

const VARIANTS: { key: LogoVariant; label: string; note: string }[] = [
  { key: "a", label: "a", note: "Second o in the accent" },
  { key: "b", label: "b", note: "Second o as a hollow outline echo" },
  { key: "c", label: "c", note: "Second o offset, joined by a thin tether. Hover it: the second o lags the first by about 120 ms" },
];

export function LogoSection() {
  return (
    <Section
      id="logo"
      n="4"
      title="Logo"
      lede="The wordmark in the selected grotesk at heavy weight. The first o is the leader and the second o is the follower. Judge each variant at 16, 24, 48 and 160 px."
    >
      <div className="logo-scroll">
        <div className="logo-grid" role="presentation">
          <div className="hdrcell" />
          {SIZES.map((s) => (
            <div key={s} className="hdrcell">
              {s} px
            </div>
          ))}
          {VARIANTS.map((v) => (
            <Row key={v.key} v={v} />
          ))}
        </div>
      </div>
      <ul className="small" style={{ marginTop: 16, paddingLeft: 18 }}>
        {VARIANTS.map((v) => (
          <li key={v.key}>
            ({v.label}) {v.note}
          </li>
        ))}
      </ul>

      <h3 className="eyebrow" style={{ margin: "48px 0 16px" }}>
        Favicon, the oo pair, at tab sizes
      </h3>
      <div className="fav-row">
        <figure>
          <div className="tab-strip">
            {/* eslint-disable-next-line @next/next/no-img-element */}
            <img src="/icon.svg" width={16} height={16} alt="" />
            <span className="small">Mooch</span>
          </div>
          <figcaption>16 px in a tab</figcaption>
        </figure>
        {[32, 64, 128].map((s) => (
          <figure key={s}>
            {/* eslint-disable-next-line @next/next/no-img-element */}
            <img src="/icon.svg" width={s} height={s} alt={`Favicon at ${s} px`} />
            <figcaption>{s} px</figcaption>
          </figure>
        ))}
      </div>
    </Section>
  );
}

function Row({ v }: { v: { key: LogoVariant; label: string } }) {
  return (
    <>
      <div className="rowlabel">({v.label})</div>
      {SIZES.map((s) => (
        <div key={s}>
          <Logo variant={v.key} size={s} animated={v.key === "c"} />
        </div>
      ))}
    </>
  );
}
