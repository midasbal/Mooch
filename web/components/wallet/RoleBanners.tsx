"use client";

import { useRef, useState } from "react";
import { Banner } from "@/components/ui/Kit";
import { acceptOwnershipAction } from "@/lib/app/actions";
import type { ResolvedPair } from "@/lib/app/pairs";
import { roleOf, shortAddress, type Owners } from "@/lib/app/roles";
import { loadEngine, useWallet } from "@/lib/wallet/store";
import { ConfirmDialog } from "./ConfirmDialog";

function Nomination({ pair, contract }: { pair: ResolvedPair; contract: "vault" | "watcher" }) {
  const w = useWallet();
  const [open, setOpen] = useState(false);
  const last = useRef(w.address);
  if (w.address) last.current = w.address;
  const account = w.address ?? (open ? last.current : undefined);
  const action = acceptOwnershipAction(pair, contract);
  const right = w.chainId === (contract === "vault" ? 84532 : 5318007);
  const [switching, setSwitching] = useState(false);
  const chainName = contract === "vault" ? "Base Sepolia" : "Reactive Lasna";
  async function switchChain() {
    setSwitching(true);
    try {
      await (await loadEngine()).switchTo(contract === "vault" ? "base" : "lasna");
    } catch {
      /* refused: nothing changed */
    } finally {
      setSwitching(false);
    }
  }
  return (
    <>
      <Banner
        kind="info"
        title={`You have been nominated as owner of the ${contract}`}
        action={
          right ? (
            <button type="button" className="btn btn-accent" onClick={() => setOpen(true)}>
              Review and accept
            </button>
          ) : (
            <button type="button" className="btn btn-accent" onClick={() => void switchChain()} disabled={switching}>
              {switching ? "Waiting for your wallet…" : `Switch to ${chainName}`}
            </button>
          )
        }
      >
        The current owner offered you the {contract}. Nothing changes until you accept: then you own it, and the previous owner no longer does.{right ? "" : ` Accepting is a transaction on ${chainName}, so your wallet has to be on it first.${contract === "watcher" ? " If your wallet does not know Reactive Lasna, it is asked to add the network." : ""}`}
      </Banner>
      {account && <ConfirmDialog action={action} account={account} open={open} onClose={() => setOpen(false)} />}
    </>
  );
}

/**
 * What the connected wallet is to this pair (APP-plan 1.3): the owner of both, of one, or nominated as an owner. Shown only when a wallet is
 * connected. A wallet that is neither sees nothing here: every action card says who may send it.
 */
export function RoleBanners({ pair, vault, watcher }: { pair: ResolvedPair; vault: Owners; watcher: Owners }) {
  const w = useWallet();
  if (w.status !== "connected" || !w.address) return null;
  const rv = roleOf(w.address, vault.owner, vault.pending);
  const rw = roleOf(w.address, watcher.owner, watcher.pending);
  return (
    <>
      {rv === "pending" && <Nomination pair={pair} contract="vault" />}
      {rw === "pending" && <Nomination pair={pair} contract="watcher" />}
      {rv === "owner" && rw === "owner" && (
        <Banner kind="ok" title="You own both the vault and the watcher">
          Your wallet ({shortAddress(w.address)}) is the owner on Base Sepolia and on Reactive Lasna. Owner actions below are open to you.
        </Banner>
      )}
      {rv === "owner" && rw !== "owner" && (
        <Banner kind="warn" title="You own the vault but not the watcher">
          The watcher has its own owner{watcher.owner ? ` (${shortAddress(watcher.owner)})` : ""}. Keep them together: hold and transfer both, or neither.
        </Banner>
      )}
      {rw === "owner" && rv !== "owner" && (
        <Banner kind="warn" title="You own the watcher but not the vault">
          The vault has its own owner{vault.owner ? ` (${shortAddress(vault.owner)})` : ""}. Keep them together: hold and transfer both, or neither.
        </Banner>
      )}
    </>
  );
}
