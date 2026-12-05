import { Highlight } from "@/components/Highlight";
import { renderBlocks } from "@/lib/docs/render";
import { DOC_PAGES, type DocPage } from "@/lib/docs/generated";
import { repoFile } from "@/lib/deployments";
import { vars } from "@/lib/css";
import { CopyMarkdown } from "./CopyMarkdown";
import { Toc } from "./DocsClient";
import styles from "./docs.module.css";

export const hrefOf = (p: { slug: string }) => (p.slug === "introduction" ? "/docs/" : `/docs/${p.slug}/`);

function Title({ page }: { page: DocPage }) {
  const parts = page.mark && page.title.includes(page.mark) ? page.title.split(page.mark) : null;
  return (
    <h1 className={`${styles.title} reveal`}>
      {parts ? (
        <>
          {parts[0]}
          <Highlight>{page.mark}</Highlight>
          {parts.slice(1).join(page.mark)}
        </>
      ) : (
        page.title
      )}
    </h1>
  );
}

export function DocView({ page }: { page: DocPage }) {
  const idx = DOC_PAGES.findIndex((p) => p.slug === page.slug);
  const prev = DOC_PAGES[idx - 1];
  const next = DOC_PAGES[idx + 1];
  const related = page.related.map((s) => DOC_PAGES.find((p) => p.slug === s)).filter((p): p is DocPage => !!p);
  const toc = page.headings.filter((h) => h.level === 2 || h.level === 3);
  return (
    <div className={styles.cols}>
      <article className={styles.article}>
        <p className={`${styles.crumb} reveal`} style={vars({ "--i": 0 })}>
          {page.group === "guide" ? "Guide" : "Developers"}
        </p>
        <Title page={page} />
        <p className={styles.summary}>{page.summary}</p>
        <div className={styles.actions}>
          <CopyMarkdown md={page.md} />
          <a className={styles.pill} href={repoFile(page.github)} target="_blank" rel="noopener noreferrer">
            View on GitHub<span className="sr"> (opens in a new tab)</span>
          </a>
        </div>
        <div className={styles.foldToc}>
          <Toc items={toc} folded />
        </div>
        <div className={styles.prose}>{renderBlocks(page.body)}</div>
        {related.length > 0 && (
          <section aria-labelledby="related-t" className={styles.related}>
            <h2 id="related-t" className={styles.relatedT}>Keep reading</h2>
            <ul className={styles.cards}>
              {related.map((r) => (
                <li key={r.slug}>
                  <a href={hrefOf(r)}>
                    <b>{r.title}</b>
                    <span>{r.summary}</span>
                  </a>
                </li>
              ))}
            </ul>
          </section>
        )}
        <nav className={styles.pn} aria-label="Previous and next page">
          {prev ? (
            <a href={hrefOf(prev)} rel="prev"><small>Previous</small><b>{prev.title}</b></a>
          ) : <span />}
          {next ? (
            <a href={hrefOf(next)} rel="next" data-next><small>Next</small><b>{next.title}</b></a>
          ) : <span />}
        </nav>
      </article>
      <aside className={styles.right}>
        <Toc items={toc} />
      </aside>
    </div>
  );
}
