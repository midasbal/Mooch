"use client";

import type { Address } from "viem";
import { Panel } from "@/components/ui/Kit";
import { useVault } from "@/lib/app/hooks";
import { useFeed } from "@/lib/app/hooks-feed";
import { VAULT_SKIP_REASONS } from "@/lib/abi/skipReasons";
import type { ResolvedPair } from "@/lib/app/pairs";
import type { BasePosition } from "@/lib/app/positions";
import { utcTime } from "@/lib/app/format";
import { ResetPositionCard, WithdrawForm } from "./VaultForms";
import styles from "./vaultforms.module.css";

const CAPACITY = VAULT_SKIP_REASONS.indexOf("CapacityExceeded");

/** The notice that pairs the Positions page with the owner actions: what can be withdrawn, and which tracked positions can be reset. */
export function ActionNotice({ pair, bases, remotes }: { pair: ResolvedPair; bases: BasePosition[]; remotes: Address[] }) {
  const vaultQ = useVault(pair, remotes.map((remote) => ({ remote })));
  const { state } = useFeed(pair);
  const v = vaultQ.data;
  const owners = { owner: v?.owner, pending: v?.pendingOwner };
  const options: { id: string; token: Address | null; symbol: string; decimals: number; held: bigint }[] = [];
  if (v?.ethBalance !== undefined) options.push({ id: "eth", token: null, symbol: "ETH", decimals: 18, held: v.ethBalance });
  for (const b of bases) {
    if (b.local && b.held !== undefined) options.push({ id: b.local, token: b.local, symbol: b.symbol ?? "base", decimals: b.decimals ?? 18, held: b.held });
    for (const t of b.tokens) if (t.local && t.held !== undefined) options.push({ id: t.local, token: t.local, symbol: t.symbol ?? "token", decimals: t.decimals ?? 18, held: t.held });
  }
  const tokens = bases.flatMap((b) => b.tokens);
  const lastCapacity = (remote: Address) => {
    const hit = (state?.events ?? [])
      .filter((e) => e.side === "vault" && e.name === "Skipped" && Number(e.args.reason) === CAPACITY && [e.args.tokenSold, e.args.tokenBought].some((a) => String(a).toLowerCase() === remote.toLowerCase()))
      .sort((a, b) => (b.at ?? 0) - (a.at ?? 0) || b.block - a.block)[0];
    return hit ? `The vault reported CapacityExceeded for this token${hit.at ? ` at ${utcTime(hit.at)}` : ""}. The README says not to reset the tracked position while exits report it: withdraw instead.` : undefined;
  };
  return (
    <>
      <Panel title="Withdraw" note="Only the owner can, and only to the owner's own address">
        <div className={styles.stack}>
          <WithdrawForm pair={pair} options={options} owner={v?.owner} owners={owners} />
        </div>
      </Panel>
      {tokens.some((t) => t.local) && (
        <Panel title="The tracked leader position" note="The vault's count of what the leader holds of each token">
          <div className={styles.stack}>
            {tokens
              .filter((t) => t.local)
              .map((t) => (
                <ResetPositionCard key={t.remote} pair={pair} token={t.remote} sym={t.symbol ?? "token"} tracked={t.leaderPosition ?? 0n} decimals={t.decimals ?? 18} owners={owners} capacityHint={lastCapacity(t.remote)} />
              ))}
          </div>
        </Panel>
      )}
    </>
  );
}
