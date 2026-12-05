#!/usr/bin/env node
// Measures the JavaScript a first visit downloads for a page: every script the HTML loads (src and preload), gzipped,
// plus the inline scripts (Next's hydration data). Reports each route; a route over its budget fails the script.
//   node scripts/measure-bundle.mjs [route ...]     default: /, /preview/ and /app/
// A route over its budget fails the script (and so the build). Budgets are in BUDGETS_KB.

import { existsSync, readFileSync, readdirSync } from "node:fs";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { gzipSync, brotliCompressSync } from "node:zlib";

const web = join(fileURLToPath(new URL(".", import.meta.url)), "..");
const out = join(web, "out");
// Gzip first-load JavaScript, in KB, per route. Routes not listed here are reported without a budget.
//  /     Raised from 150 to 155 KB in December 2026 for the back-to-top button and the hero reveal rework (web/README.md, Bundle budget).
//  /app/ Set from the Stage 0 spike of 2026-12-05 (web/README.md, App budget): the framework alone measured 134.5 KB, a viem public
//        client with TanStack Query and the vault ABI 245.1 KB, and the Overview itself adds the shell and its panels. The wallet stack
//        (wagmi, the injected connector: +14.7 KB over the read client) and the setup wizard (the two creation bytecodes) are lazy
//        chunks loaded on demand, and are not part of this figure.
//  The other app pages are budgeted as what a visitor who lands on them directly downloads: the shell plus the page. The plan's rule is that a
//  page's own code stays under 40 KB gzip over the /app first load; the largest, the Watcher, adds about 30 KB (its forms and the write pipeline).
//  Lazy chunks (the wallet engine, the guide's add-network code) are reported after the routes, and the wallet engine has its own budget.
const BUDGETS_KB = { "/": 155, "/app/": 285, "/app/feed/": 290, "/app/positions/": 318, "/app/deployments/": 300, "/app/vault/": 318, "/app/watcher/": 322, "/app/leader/": 300, "/app/start/": 285, "/app/setup/": 305, "/docs/": 150 };
const LAZY_WALLET_BUDGET_KB = 90;

if (!existsSync(out)) {
  console.error("measure-bundle: out/ not found. Run the build first.");
  process.exit(1);
}

const routes = process.argv.slice(2).length ? process.argv.slice(2) : ["/", "/preview/", "/app/", "/app/feed/", "/app/positions/", "/app/deployments/", "/app/vault/", "/app/watcher/", "/app/leader/", "/app/start/", "/app/setup/", "/docs/"];
const kb = (n) => (n / 1024).toFixed(1);
let over = false;

for (const route of routes) {
  const file = join(out, route === "/" ? "" : route, "index.html");
  if (!existsSync(file)) {
    console.log(`measure-bundle: ${route}: no page`);
    continue;
  }
  const html = readFileSync(file, "utf8");
  const srcs = new Set();
  // Scripts marked noModule are the legacy-browser polyfills. A browser that supports modules never downloads them.
  const legacy = new Set();
  for (const m of html.matchAll(/<script([^>]*)\ssrc="([^"]+)"([^>]*)>/g)) {
    if (/noModule/i.test(m[1] + m[3])) legacy.add(m[2]);
    else srcs.add(m[2]);
  }
  for (const m of html.matchAll(/<link[^>]*rel="preload"[^>]*as="script"[^>]*href="([^"]+)"/g)) srcs.add(m[1]);
  for (const m of html.matchAll(/<link[^>]*href="([^"]+\.js)"[^>]*rel="preload"/g)) srcs.add(m[1]);

  const rows = [];
  for (const s of srcs) {
    const p = join(out, s.replace(/^\//, "").split("?")[0]);
    if (!existsSync(p)) continue;
    const buf = readFileSync(p);
    rows.push({ name: s.split("/").pop(), raw: buf.length, gz: gzipSync(buf, { level: 9 }).length, br: brotliCompressSync(buf).length });
  }
  const inline = [...html.matchAll(/<script(?![^>]*\ssrc=)[^>]*>([\s\S]*?)<\/script>/g)].map((m) => Buffer.from(m[1]));
  const inl = inline.reduce((a, b) => a + b.length, 0);
  const inlGz = inline.length ? gzipSync(Buffer.concat(inline), { level: 9 }).length : 0;

  rows.sort((a, b) => b.gz - a.gz);
  const gz = rows.reduce((a, r) => a + r.gz, 0);
  const raw = rows.reduce((a, r) => a + r.raw, 0);
  const br = rows.reduce((a, r) => a + r.br, 0);
  console.log(`\nmeasure-bundle: ${route}`);
  for (const r of rows.slice(0, 8)) console.log(`  ${r.name.padEnd(28)} ${kb(r.raw).padStart(8)} KB raw ${kb(r.gz).padStart(8)} KB gzip`);
  if (rows.length > 8) console.log(`  ... and ${rows.length - 8} more files`);
  console.log(`  ${rows.length} script files: ${kb(raw)} KB raw, ${kb(gz)} KB gzip (${kb(br)} KB brotli)`);
  for (const s of legacy) {
    const p = join(out, s.replace(/^\//, ""));
    if (existsSync(p)) console.log(`  not counted, noModule polyfills (old browsers only): ${s.split("/").pop()} ${kb(gzipSync(readFileSync(p), { level: 9 }).length)} KB gzip`);
  }
  console.log(`  inline scripts: ${kb(inl)} KB raw, ${kb(inlGz)} KB gzip`);
  console.log(`  first-load JavaScript, gzip: ${kb(gz + inlGz)} KB (files plus inline)`);
  const budget = BUDGETS_KB[route];
  if (budget) {
    const total = gz + inlGz;
    console.log(`  budget ${budget} KB: ${kb(budget * 1024 - total)} KB left`);
    if (total > budget * 1024) {
      over = true;
      console.error(`  OVER the ${budget} KB budget by ${kb(total - budget * 1024)} KB. Largest files above.`);
    }
  }
}
// lazy chunks: the wallet engine is the chunk that holds the wallet library; it is fetched on Connect, never on first load
{
  const dir = join(out, "_next", "static", "chunks");
  if (existsSync(dir)) {
    const markers = [["wallet engine (@wagmi/core, EIP-6963 discovery)", "multiInjectedProviderDiscovery", LAZY_WALLET_BUDGET_KB]];
    const files = readdirSync(dir).filter((f) => f.endsWith(".js"));
    for (const [label, marker, budget] of markers) {
      for (const f of files) {
        const buf = readFileSync(join(dir, f));
        if (!buf.includes(marker)) continue;
        const g = gzipSync(buf, { level: 9 }).length;
        console.log(`\nmeasure-bundle: lazy chunk, ${label}: ${f} ${kb(buf.length)} KB raw, ${kb(g)} KB gzip${budget ? ` (budget ${budget} KB)` : ""}`);
        if (budget && g > budget * 1024) {
          over = true;
          console.error(`  OVER the ${budget} KB budget by ${kb(g - budget * 1024)} KB.`);
        }
      }
    }
  }
}
if (over) process.exit(1);
console.log(`\nmeasure-bundle: every route with a budget is within it`);
