import type { Metadata } from "next";
import { AppProviders } from "@/components/app/AppProviders";
import { AppShell } from "@/components/app/AppShell";

// Everything under /app (and nothing else) gets the query client and the app shell. The landing's layout imports none of this,
// and scripts/guard-landing-deps.mjs checks the built landing for wallet and chain code.
export const metadata: Metadata = {
  title: { default: "Mooch app", template: "%s | Mooch app" },
  description: "Read the Mooch vault, its watcher and the leader it follows, live from public RPCs. Testnet only.",
  robots: { index: false, follow: false },
};

export default function AppLayout({ children }: { children: React.ReactNode }) {
  return (
    <AppProviders>
      <AppShell>{children}</AppShell>
    </AppProviders>
  );
}
