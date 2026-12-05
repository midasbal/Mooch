"use client";

import { CopyButton } from "@/components/CopyButton";
import { CHAINS, addressUrl, txUrl, type ChainKey } from "@/lib/deployments";
import { shortAddr, shortHash } from "@/lib/css";
import styles from "./ui.module.css";

/** An address: the short form, the full form on hover and focus, a link to the explorer, and a copy button. */
export function AddressChip({ address, chain, label }: { address: string; chain: ChainKey; label?: string }) {
  const c = CHAINS[chain];
  return (
    <span className={styles.chip}>
      {label && <span className={styles.chipChain}>{label}</span>}
      <a href={addressUrl(chain, address)} target="_blank" rel="noopener noreferrer">
        <span className={styles.short}>{shortAddr(address)}</span>
        <span className={styles.full}>{address}</span>
        <span className="sr"> on {c.name}, opens {c.explorerName}</span>
      </a>
      <CopyButton value={address} label="Copy" ariaLabel={`Copy address ${address}`} className={styles.chipCopy} />
    </span>
  );
}

/** A transaction hash, with the explorer link. The `cast receipt` command is on the larger Receipt component. */
export function HashChip({ hash, chain, label }: { hash: string; chain: ChainKey; label?: string }) {
  const c = CHAINS[chain];
  return (
    <span className={styles.chip}>
      {label && <span className={styles.chipChain}>{label}</span>}
      <a href={txUrl(chain, hash)} target="_blank" rel="noopener noreferrer">
        <span className={styles.short}>{shortHash(hash, 6, 4)}</span>
        <span className={styles.full}>{hash}</span>
        <span className="sr"> on {c.name}, opens {c.explorerName}</span>
      </a>
      <CopyButton value={hash} label="Copy" ariaLabel={`Copy transaction hash ${hash}`} className={styles.chipCopy} />
    </span>
  );
}
