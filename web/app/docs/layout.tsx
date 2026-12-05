import type { Metadata } from "next";
import { Logo } from "@/components/Logo";
import { Nav } from "@/components/docs/DocsClient";
import { hrefOf } from "@/components/docs/DocView";
import { DOC_PAGES } from "@/lib/docs/generated";
import { REPO_URL } from "@/lib/deployments";
import styles from "@/components/docs/docs.module.css";

export const metadata: Metadata = {
  title: { default: "Docs", template: "%s | Mooch docs" },
  description: "How Mooch works, how to run it, and what it does not do. Testnet only. Not audited, reviewed internally.",
};

export default function DocsLayout({ children }: { children: React.ReactNode }) {
  const items = DOC_PAGES.map((p) => ({ slug: p.slug, title: p.title, href: hrefOf(p), group: p.group }));
  return (
    <div className={styles.shell}>
      <a href="#docs-main" className="skip">Skip to content</a>
      <aside className={styles.side}>
        <div className={styles.sideTop}>
          <a href="/" aria-label="Mooch, the landing page" className={styles.logo}>
            <Logo variant="c" size={24} animated />
          </a>
          <span className={styles.docsTag}>Docs</span>
        </div>
        <Nav items={items} />
        <a className={styles.gh} href={REPO_URL} target="_blank" rel="noopener noreferrer">
          GitHub<span className="sr"> (opens in a new tab)</span>
        </a>
      </aside>
      <main id="docs-main" className={styles.main}>
        {children}
        <footer className={styles.foot}>
          <p>Testnet only. Not audited, reviewed internally. These pages say what the repository's README and evidence say, no more.</p>
        </footer>
      </main>
    </div>
  );
}
