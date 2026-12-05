// A small markdown renderer for the docs (no dependencies). Supported: ## and ### headings, paragraphs, bullet and numbered lists, tables,
// fenced code (with a copy button), > quotes, :::note and :::warning callouts, and inline `code`, **bold**, *italic*, [text](href) and
// [[label|repository path]], which renders as a Source chip. The input is our own content files, never visitor text.
import type { ReactNode } from "react";
import { Receipt } from "@/components/site/Receipt";
import { CodeBlock } from "@/components/docs/CodeBlock";
import { repoFile } from "@/lib/deployments";
import { slugify } from "./slug";
import styles from "@/components/docs/docs.module.css";

const isExternal = (h: string) => /^https?:\/\//.test(h);

export function inline(text: string, key = "i"): ReactNode[] {
  const out: ReactNode[] = [];
  const re = /(`[^`]+`)|(\[\[[^\]]+\]\])|(\[[^\]]+\]\([^)]+\))|(\*\*[^*]+\*\*)|(\*[^*\s][^*]*\*)/g;
  let last = 0;
  let n = 0;
  for (const m of text.matchAll(re)) {
    if (m.index! > last) out.push(text.slice(last, m.index));
    const tok = m[0];
    const k = `${key}-${n++}`;
    if (m[1]) out.push(<code key={k}>{tok.slice(1, -1)}</code>);
    else if (m[2]) {
      const [label, path] = tok.slice(2, -2).split("|");
      const [file, anchor] = (path ?? label).split("#");
      out.push(<Receipt key={k} kind="source" label={label.trim()} href={repoFile(file.trim(), anchor)} />);
    } else if (m[3]) {
      const mm = tok.match(/^\[([^\]]+)\]\(([^)]+)\)$/)!;
      const ext = isExternal(mm[2]);
      out.push(
        <a key={k} href={mm[2]} {...(ext ? { target: "_blank", rel: "noopener noreferrer" } : {})}>
          {mm[1]}
          {ext && <span className="sr"> (opens in a new tab)</span>}
        </a>,
      );
    } else if (m[4]) out.push(<strong key={k}>{inline(tok.slice(2, -2), k)}</strong>);
    else out.push(<em key={k}>{tok.slice(1, -1)}</em>);
    last = m.index! + tok.length;
  }
  if (last < text.length) out.push(text.slice(last));
  return out;
}

function cells(line: string): string[] {
  return line.trim().replace(/^\|/, "").replace(/\|$/, "").split(/(?<!\\)\|/).map((c) => c.trim().replace(/\\\|/g, "|"));
}

export function renderBlocks(md: string, key = "b"): ReactNode[] {
  const lines = md.split("\n");
  const out: ReactNode[] = [];
  let i = 0;
  let n = 0;
  const k = () => `${key}-${n++}`;
  while (i < lines.length) {
    const line = lines[i];
    if (!line.trim()) {
      i++;
      continue;
    }
    // fenced code
    const fence = line.match(/^```(\w*)/);
    if (fence) {
      const buf: string[] = [];
      i++;
      while (i < lines.length && !lines[i].startsWith("```")) buf.push(lines[i++]);
      i++;
      out.push(<CodeBlock key={k()} code={buf.join("\n")} lang={fence[1]} />);
      continue;
    }
    // callout
    const call = line.match(/^:::(note|warning)\s*$/);
    if (call) {
      const buf: string[] = [];
      i++;
      while (i < lines.length && lines[i].trim() !== ":::") buf.push(lines[i++]);
      i++;
      out.push(
        <aside key={k()} className={styles.callout} data-kind={call[1]} role="note" aria-label={call[1] === "warning" ? "Warning" : "Note"}>
          <p className={styles.calloutTag}>{call[1] === "warning" ? "Warning" : "Note"}</p>
          {renderBlocks(buf.join("\n"), k())}
        </aside>,
      );
      continue;
    }
    // heading
    const h = line.match(/^(##|###)\s+(.*)$/);
    if (h) {
      const id = slugify(h[2]);
      const H = h[1] === "##" ? "h2" : "h3";
      out.push(
        <H key={k()} id={id} className={styles.h}>
          <a href={`#${id}`} className={styles.anchor} aria-label={`Link to this section: ${h[2]}`}>
            {inline(h[2])}
          </a>
        </H>,
      );
      i++;
      continue;
    }
    // table
    if (line.trim().startsWith("|") && lines[i + 1]?.match(/^\s*\|[\s:|-]+\|\s*$/)) {
      const head = cells(line);
      i += 2;
      const rows: string[][] = [];
      while (i < lines.length && lines[i].trim().startsWith("|")) rows.push(cells(lines[i++]));
      out.push(
        <div key={k()} className={styles.tableWrap} tabIndex={0} role="region" aria-label="Table, scrolls sideways on narrow screens">
          <table className={styles.table}>
            <thead>
              <tr>
                {head.map((c, j) => (
                  <th key={j} scope="col">
                    {inline(c, `${j}`)}
                  </th>
                ))}
              </tr>
            </thead>
            <tbody>
              {rows.map((r, ri) => (
                <tr key={ri}>
                  {r.map((c, j) => (
                    <td key={j}>{inline(c, `${ri}-${j}`)}</td>
                  ))}
                </tr>
              ))}
            </tbody>
          </table>
        </div>,
      );
      continue;
    }
    // lists
    const ul = line.match(/^(\s*)[-*]\s+(.*)$/);
    const ol = line.match(/^(\s*)\d+\.\s+(.*)$/);
    if (ul || ol) {
      const ordered = !!ol;
      const items: string[] = [];
      while (i < lines.length) {
        const m = ordered ? lines[i].match(/^\s*\d+\.\s+(.*)$/) : lines[i].match(/^\s*[-*]\s+(.*)$/);
        if (m) {
          items.push(m[1]);
          i++;
        } else if (/^\s{2,}\S/.test(lines[i]) && items.length) {
          items[items.length - 1] += " " + lines[i].trim();
          i++;
        } else break;
      }
      const L = ordered ? "ol" : "ul";
      out.push(
        <L key={k()} className={ordered ? styles.steps : styles.list}>
          {items.map((t, j) => (
            <li key={j}>{inline(t, `${j}`)}</li>
          ))}
        </L>,
      );
      continue;
    }
    // quote
    if (line.startsWith(">")) {
      const buf: string[] = [];
      while (i < lines.length && lines[i].startsWith(">")) buf.push(lines[i++].replace(/^>\s?/, ""));
      out.push(<blockquote key={k()} className={styles.quote}>{inline(buf.join(" "))}</blockquote>);
      continue;
    }
    // paragraph
    const buf: string[] = [];
    while (i < lines.length && lines[i].trim() && !/^(```|:::|##|###|>|\s*[-*]\s|\s*\d+\.\s|\|)/.test(lines[i])) buf.push(lines[i++]);
    if (!buf.length) {
      buf.push(lines[i++]);
    }
    out.push(<p key={k()}>{inline(buf.join(" "))}</p>);
  }
  return out;
}
