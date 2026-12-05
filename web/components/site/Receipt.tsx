import { CopyButton } from "@/components/CopyButton";
import { fmtInt, shortHash } from "@/lib/css";
import { CHAINS, txUrl } from "@/lib/deployments";
import { receiptCommand, type TradeStep } from "@/lib/facts";
import styles from "./Receipt.module.css";

type Props =
  | { kind: "tx"; step: TradeStep }
  | { kind: "source"; label: string; href: string };

/**
 * A receipt for a figure or a hash. Two kinds:
 *  tx      the chain, the block, the transaction (a link to the explorer) and a button that copies the read-only
 *          `cast receipt` command from docs/evidence/full-loop.md
 *  source  where a figure comes from, as a link to the file in the repository
 */
export function Receipt(props: Props) {
  if (props.kind === "source") {
    return (
      <span className={styles.receipt}>
        <span className={styles.tag}>Source</span>
        <a className={styles.link} href={props.href} target="_blank" rel="noopener noreferrer">
          {props.label}
          <span className="sr"> (opens GitHub)</span>
        </a>
      </span>
    );
  }
  const { step } = props;
  const chain = CHAINS[step.chain];
  return (
    <span className={styles.receipt}>
      <span className={styles.chain}>{chain.name}</span>
      <span className="tnum">block {fmtInt(step.block)}</span>
      <a className={`${styles.link} tnum`} href={txUrl(step.chain, step.hash)} target="_blank" rel="noopener noreferrer" title={step.hash}>
        {shortHash(step.hash)}
        <span className="sr"> (opens {chain.explorerName})</span>
      </a>
      <CopyButton
        value={receiptCommand(step)}
        label="Copy command"
        ariaLabel={`Copy the cast receipt command for ${chain.name}, block ${fmtInt(step.block)}`}
      />
    </span>
  );
}
