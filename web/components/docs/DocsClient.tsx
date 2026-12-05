"use client";

import { usePathname } from "next/navigation";
import { useEffect, useMemo, useRef, useState } from "react";
import styles from "./docs.module.css";

interface Entry { s: string; t: string; h: string; a: string; x: string }
export interface NavItem { slug: string; title: string; href: string; group: "guide" | "dev" }

/** The sidebar's search: entirely in the browser, from /docs/search-index.json built at build time. Cmd+K or Ctrl+K focuses it. */
export function Search({ onNavigate }: { onNavigate?: () => void }) {
  const [q, setQ] = useState("");
  const [index, setIndex] = useState<Entry[] | null>(null);
  const [failed, setFailed] = useState(false);
  const input = useRef<HTMLInputElement>(null);
  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === "k") {
        e.preventDefault();
        input.current?.focus();
        input.current?.select();
      }
    };
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, []);
  const load = () => {
    if (index || failed) return;
    fetch("/docs/search-index.json")
      .then((r) => r.json())
      .then(setIndex)
      .catch(() => setFailed(true));
  };
  const results = useMemo(() => {
    const words = q.toLowerCase().split(/\s+/).filter(Boolean);
    if (!index || !words.length) return [];
    return index
      .map((e) => {
        const head = `${e.t} ${e.h}`.toLowerCase();
        const body = e.x.toLowerCase();
        let score = 0;
        for (const w of words) {
          if (head.includes(w)) score += 5;
          else if (body.includes(w)) score += 1;
          else return null;
        }
        return { e, score };
      })
      .filter((r): r is { e: Entry; score: number } => !!r)
      .sort((a, b) => b.score - a.score)
      .slice(0, 8);
  }, [q, index]);
  const snippet = (e: Entry) => {
    const w = q.toLowerCase().split(/\s+/).filter(Boolean)[0] ?? "";
    const at = e.x.toLowerCase().indexOf(w);
    if (at < 0) return e.x.slice(0, 90);
    return (at > 30 ? "…" : "") + e.x.slice(Math.max(0, at - 30), at + 70);
  };
  return (
    <div className={styles.search}>
      <label className="sr" htmlFor="docs-q">Search the docs</label>
      <div className={styles.searchBox}>
        <input id="docs-q" ref={input} type="search" placeholder="Search the docs" autoComplete="off" value={q} onChange={(e) => setQ(e.target.value)} onFocus={load} aria-controls="docs-results" />
        <kbd aria-hidden>⌘K</kbd>
      </div>
      <div id="docs-results" role="region" aria-live="polite" aria-label="Search results">
        {q.trim() && failed && <p className={styles.searchNote}>The search index could not be loaded.</p>}
        {q.trim() && index && !results.length && <p className={styles.searchNote}>Nothing found for "{q}".</p>}
        {results.length > 0 && (
          <ul className={styles.results}>
            {results.map(({ e }, i) => (
              <li key={i}>
                <a href={`/docs/${e.s === "introduction" ? "" : e.s + "/"}${e.a ? "#" + e.a : ""}`} onClick={() => { setQ(""); onNavigate?.(); }}>
                  <b>{e.h === e.t ? e.t : e.h}</b>
                  <small>{e.h === e.t ? "" : e.t + ": "}{snippet(e)}</small>
                </a>
              </li>
            ))}
          </ul>
        )}
      </div>
    </div>
  );
}

/** The left navigation. On phones it is a menu that opens from the top bar. */
export function Nav({ items }: { items: NavItem[] }) {
  const path = usePathname() ?? "/docs/";
  const [open, setOpen] = useState(false);
  useEffect(() => setOpen(false), [path]);
  const link = (it: NavItem) => (
    <li key={it.slug}>
      <a href={it.href} aria-current={path === it.href ? "page" : undefined}>{it.title}</a>
    </li>
  );
  return (
    <>
      <button type="button" className={styles.menuBtn} aria-expanded={open} aria-controls="docs-side" onClick={() => setOpen((o) => !o)}>
        {open ? "Close" : "Menu"}
      </button>
      <div id="docs-side" className={styles.sideInner} data-open={open ? "true" : "false"}>
        <Search onNavigate={() => setOpen(false)} />
        <a href="/app/" className="btn btn-accent" style={{ justifySelf: "start" }}>Open App</a>
        <nav aria-label="Docs">
          <p className={styles.group}>Guide</p>
          <ul>{items.filter((i) => i.group === "guide").map(link)}</ul>
          <p className={styles.group}>Developers</p>
          <ul>{items.filter((i) => i.group === "dev").map(link)}</ul>
        </nav>
      </div>
    </>
  );
}

/** "On this page": the section in view is marked as you scroll. */
export function Toc({ items, folded }: { items: { level: number; text: string; id: string }[]; folded?: boolean }) {
  const [active, setActive] = useState(items[0]?.id ?? "");
  useEffect(() => {
    if (folded) return;
    const els = items.map((i) => document.getElementById(i.id)).filter((e): e is HTMLElement => !!e);
    const onScroll = () => {
      let cur = els[0]?.id ?? "";
      for (const e of els) if (e.getBoundingClientRect().top < 140) cur = e.id;
      setActive(cur);
    };
    onScroll();
    window.addEventListener("scroll", onScroll, { passive: true });
    return () => window.removeEventListener("scroll", onScroll);
  }, [items, folded]);
  if (!items.length) return null;
  const list = (
    <ul>
      {items.map((i) => (
        <li key={i.id} data-level={i.level}>
          <a href={`#${i.id}`} aria-current={!folded && active === i.id ? "location" : undefined}>{i.text}</a>
        </li>
      ))}
    </ul>
  );
  return folded ? (
    <details className={styles.tocFold}>
      <summary>On this page</summary>
      {list}
    </details>
  ) : (
    <nav className={styles.toc} aria-label="On this page">
      <p className={styles.group}>On this page</p>
      {list}
    </nav>
  );
}
