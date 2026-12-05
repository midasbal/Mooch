#!/usr/bin/env node
// Measures the JavaScript a first visit downloads for a page: every script the HTML loads (src and preload), gzipped,
// plus the inline scripts (Next's hydration data). Reports; warns over the budget; does not fail the build.
//   node scripts/measure-bundle.mjs [route ...]     default: / and /preview/

import { existsSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { gzipSync, brotliCompressSync } from "node:zlib";

const web = join(fileURLToPath(new URL(".", import.meta.url)), "..");
const out = join(web, "out");
// Raised from 150 to 155 KB in December 2026 for the back-to-top button and the hero reveal rework (web/README.md, Bundle budget).
const BUDGET_KB = 155;

if (!existsSync(out)) {
  console.error("measure-bundle: out/ not found. Run the build first.");
  process.exit(1);
}

const routes = process.argv.slice(2).length ? process.argv.slice(2) : ["/", "/preview/"];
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
  if (route === "/" && gz + inlGz > BUDGET_KB * 1024) {
    over = true;
    console.warn(`  WARNING: over the ${BUDGET_KB} KB budget by ${kb(gz + inlGz - BUDGET_KB * 1024)} KB. Largest files above.`);
  }
}
if (!over) console.log(`\nmeasure-bundle: the landing is within the ${BUDGET_KB} KB gzip budget`);
