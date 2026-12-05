import { Section } from "@/components/preview/Section";
import { AMOUNTS, EXIT_AMOUNTS, padded18 } from "@/lib/facts";

type Kind = "ok" | "warn" | "bad" | "info";

// Four silhouettes, so state never depends on colour alone: circle, triangle, square, ring.
function Shape({ kind }: { kind: Kind }) {
  switch (kind) {
    case "ok":
      return (
        <svg viewBox="0 0 12 12" aria-hidden focusable="false">
          <circle cx="6" cy="6" r="5" fill="currentColor" />
        </svg>
      );
    case "warn":
      return (
        <svg viewBox="0 0 12 12" aria-hidden focusable="false">
          <path d="M6 0.8 L11.4 10.8 H0.6 Z" fill="currentColor" />
        </svg>
      );
    case "bad":
      return (
        <svg viewBox="0 0 12 12" aria-hidden focusable="false">
          <rect x="1" y="1" width="10" height="10" fill="currentColor" />
        </svg>
      );
    case "info":
      return (
        <svg viewBox="0 0 12 12" aria-hidden focusable="false">
          <circle cx="6" cy="6" r="4.2" fill="none" stroke="currentColor" strokeWidth="1.8" />
        </svg>
      );
  }
}

function Pill({ kind, children }: { kind: Kind; children: string }) {
  return (
    <span className={`pill pill-${kind}`}>
      <Shape kind={kind} />
      {children}
    </span>
  );
}

export function States() {
  return (
    <Section
      id="states"
      n="6"
      title="State pills"
      lede="Four states, each with a word and a shape. Buy and sell have their own colours and are never used for status."
    >
      <div className="pill-row" style={{ marginBottom: 40 }}>
        <Pill kind="ok">Enabled</Pill>
        <Pill kind="warn">Reserve low</Pill>
        <Pill kind="bad">Debt owed</Pill>
        <Pill kind="info">Exit-only</Pill>
      </div>

      <div className="feed" role="table" aria-label="Example feed rows">
        <div className="feed-row" role="row">
          <span className="side buy" role="cell">
            <span aria-hidden>+</span> Buy
          </span>
          <span role="cell" className="mono tnum">
            {padded18(AMOUNTS.vaultSpends)} {AMOUNTS.vaultSpendsToken} for {AMOUNTS.vaultReceives} {AMOUNTS.vaultReceivesToken}
          </span>
        </div>
        <div className="feed-row" role="row">
          <span className="side sell" role="cell">
            <span aria-hidden>-</span> Sell
          </span>
          <span role="cell" className="mono tnum">
            {EXIT_AMOUNTS.sells} {EXIT_AMOUNTS.sellsToken} for {EXIT_AMOUNTS.receives} {EXIT_AMOUNTS.receivesToken}
          </span>
        </div>
        <div className="feed-row" role="row">
          <span role="cell">
            <Pill kind="info">Skipped</Pill>
          </span>
          <span role="cell" className="mono tnum">
            Buy outside the price band. The leader's position is left unchanged.
          </span>
        </div>
      </div>
      <p className="small" style={{ marginTop: 12 }}>
        Amounts are from docs/evidence/full-loop.md. They are mock tokens on a test network.
      </p>
    </Section>
  );
}
