"use client";

import Link from "next/link";
import { usePathname } from "next/navigation";
import { useRef } from "react";
import { Logo } from "@/components/Logo";
import { Popover } from "@/components/ui/Popover";
import { WalletButton } from "@/components/wallet/WalletButton";
import { appHref, useVaultParam } from "@/lib/app/hooks";
import { PAGES, pageFor } from "@/lib/app/nav";
import { useCompactPill } from "@/lib/useCompactPill";
import styles from "./shell.module.css";

export function AppHeader() {
  const ref = useRef<HTMLElement>(null);
  const compact = useCompactPill(ref);
  const pathname = usePathname();
  const vault = useVaultParam();
  const here = pageFor(pathname);

  return (
    <header ref={ref} className={styles.hdr} data-compact={compact ? "true" : "false"}>
      <Link href={appHref("/app/", vault)} className={styles.home} aria-label="Mooch app, overview">
        <Logo variant="c" size={24} animated />
      </Link>
      <nav className={styles.nav} aria-label="App pages">
        {PAGES.map((p) =>
          p.ready ? (
            <Link key={p.key} href={appHref(p.path, vault)} aria-current={p.key === here.key ? "page" : undefined}>
              {p.name}
            </Link>
          ) : (
            <span key={p.key} aria-disabled="true" title={`${p.name} is not built yet`}>
              {p.name}
            </span>
          ),
        )}
        <a href="/docs/">Docs</a>
      </nav>
      <span className={styles.here}>{here.name}</span>
      <span className={styles.wallet}>
        <WalletButton />
      </span>
      <Popover
        panelLabel="App pages"
        buttonLabel="Menu: app pages"
        buttonClassName={styles.menuBtn}
        sheet
        button={
          <svg viewBox="0 0 16 16" aria-hidden focusable="false">
            <path d="M2 4.5h12M2 8h12M2 11.5h12" stroke="currentColor" strokeWidth="1.6" strokeLinecap="round" fill="none" />
          </svg>
        }
      >
        <nav className={styles.sheet} aria-label="App pages">
          {PAGES.map((p) =>
            p.ready ? (
              <Link key={p.key} href={appHref(p.path, vault)} aria-current={p.key === here.key ? "page" : undefined}>
                {p.name}
              </Link>
            ) : (
              <span key={p.key} aria-disabled="true">
                {p.name}
                <small>not built yet</small>
              </span>
            ),
          )}
          <a href="/docs/">Docs</a>
        </nav>
      </Popover>
    </header>
  );
}
