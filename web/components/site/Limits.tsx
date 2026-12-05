import { Highlight } from "@/components/Highlight";
import { README_LINKS } from "@/lib/facts";
import styles from "./Limits.module.css";

// Plan 2.5. Each item restates a sentence from the README (facts.ts CLAIMS holds the matching sentence and check-facts
// verifies it), and links to the section it comes from.
const ITEMS = [
  {
    title: "An exit can fail.",
    text: "An exit can fill in part, or not at all, and unlike a buy it is not protected against a sandwich.",
    label: "README, Exits",
    href: README_LINKS.exits,
  },
  {
    title: "Some swaps are not seen.",
    text: "Native ETH, a router in front of the PoolManager, and Uniswap v2 and v3 are skipped without an event.",
    label: "README, Native ETH",
    href: README_LINKS.native,
  },
  {
    title: "A reorg is an open risk.",
    text: "If a leader swap is reorganized away after your vault mirrored it, the vault keeps a trade that never happened on the leader’s side.",
    label: "README, Finality and reorgs",
    href: README_LINKS.reorgs,
  },
  {
    title: "Ordinary pools are refused.",
    text: "Version 1 trades only pools that meet its containment rules. The standard tiers (tick spacing 1, 10, 60 or 200) cannot be used.",
    label: "README, Ordinary pools",
    href: README_LINKS.ordinaryPools,
  },
];

export function Limits() {
  return (
    <section id="limits" className={styles.section} aria-labelledby="limits-title">
      <div className="wrap">
        <h2 id="limits-title" className={styles.title} data-reveal="blur">
          What it does <Highlight>not</Highlight> do.
        </h2>
        <p className={styles.lede} data-reveal>
          Mooch is a testnet demo. These are the limits you should know before anything else.
        </p>
        <ul className={styles.grid} data-reveal>
          {ITEMS.map((i) => (
            <li key={i.title} className={styles.item}>
              <h3>{i.title}</h3>
              <p>{i.text}</p>
              <a href={i.href} target="_blank" rel="noopener noreferrer">
                {i.label}
                <span className="sr"> (opens GitHub)</span>
              </a>
            </li>
          ))}
        </ul>
        <p className={styles.all}>
          <a href={README_LINKS.caveats} target="_blank" rel="noopener noreferrer">
            All the limits
            <span className="sr"> (opens GitHub)</span>
          </a>
        </p>
      </div>
    </section>
  );
}
