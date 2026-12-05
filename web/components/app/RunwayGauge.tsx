"use client";

import { Gauge } from "@/components/ui/Kit";
import { Live } from "@/components/ui/Live";
import { amount } from "@/lib/app/format";
import { runwaySwaps } from "@/lib/app/overview";
import { COST } from "@/lib/facts";
import styles from "./runway.module.css";

/**
 * The reserve bar with its low and critical marks, and the runway in leader swaps at the measured testnet cost (APP-plan 5.3). `preview`
 * is a balance the reserve would have after a withdrawal or a top-up that is being set up: it is shown beside the current one, never
 * instead of it, so the effect of an action is seen before it is signed.
 */
export function RunwayGauge({ balance, low, critical, preview }: { balance: bigint; low?: bigint; critical?: bigint; preview?: bigint | null }) {
  const now = runwaySwaps(balance);
  const after = preview !== undefined && preview !== null ? runwaySwaps(preview) : null;
  return (
    <div className={styles.wrap}>
      <Gauge value={preview ?? balance} low={low} critical={critical} label={preview ? "The reserve as it would be" : "The reserve against the low and critical marks"} />
      <p className={styles.line}>
        About <Live text={String(now)}>{now}</Live> more leader swaps at {COST.watcherLreactPerSwap} lREACT each, the testnet cost measured. Mainnet cost was not measured.
      </p>
      {after !== null && preview !== undefined && preview !== null && (
        <p className={styles.preview} role="status">
          After this: {amount(preview, 18, 6).short} lREACT, about {after} swaps{preview < balance ? " (less)" : preview > balance ? " (more)" : ""}.
        </p>
      )}
    </div>
  );
}
