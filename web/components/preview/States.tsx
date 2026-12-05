import { Section } from "@/components/preview/Section";
import { StatePill } from "@/components/ui/StatePill";
import { AMOUNTS, EXIT_AMOUNTS, padded18 } from "@/lib/facts";

export function States() {
  return (
    <Section
      id="states"
      n="6"
      title="State pills"
      lede="Four states, each with a word and a shape. Buy and sell have their own colours and are never used for status."
    >
      <div className="pill-row" style={{ marginBottom: 40 }}>
        <StatePill outlined kind="ok">Enabled</StatePill>
        <StatePill outlined kind="warn">Reserve low</StatePill>
        <StatePill outlined kind="bad">Debt owed</StatePill>
        <StatePill outlined kind="info">Exit-only</StatePill>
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
            <StatePill outlined kind="info">Skipped</StatePill>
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
