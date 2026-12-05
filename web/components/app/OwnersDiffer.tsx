import { Banner } from "@/components/ui/Kit";
import { shortAddress } from "@/lib/app/roles";

/** The vault and the watcher have separate owners (APP-plan 1.2). Said in the README's words: hold and transfer both together. */
export function OwnersDiffer({ vault, watcher }: { vault?: string; watcher?: string }) {
  if (!vault || !watcher || vault.toLowerCase() === watcher.toLowerCase()) return null;
  return (
    <Banner kind="warn" title="The vault and the watcher have different owners">
      The vault's owner is {shortAddress(vault)} and the watcher's is {shortAddress(watcher)}. Each can be changed only by its own owner, so one cannot stop or rescue the other. Hold and transfer both together, or neither.
    </Banner>
  );
}
