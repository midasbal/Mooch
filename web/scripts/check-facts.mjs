#!/usr/bin/env node
// Fails the build when the built pages state something that lib/facts.ts and lib/deployments.ts do not.
//
// 1. Source check. Every needle in facts.ts and deployments.ts must appear in the repository file it cites
//    (README.md, docs/evidence/...). Every README anchor used in a link must be a real heading. If the repository
//    files are not on disk (a build rooted at web/ with no access to ../), this part is skipped with a warning.
// 2. Page check. Every 0x address, transaction hash, block number, decimal amount, "N of M" figure and "N second(s)"
//    phrase in the built HTML in out/ must come from facts.ts or deployments.ts. Run after the build.

import { existsSync, readFileSync, readdirSync, statSync } from "node:fs";
import { join, relative } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const web = join(fileURLToPath(new URL(".", import.meta.url)), "..");
const repo = join(web, "..");
const out = join(web, "out");

const facts = await import(pathToFileURL(join(web, "lib", "facts.ts")).href);
const dep = await import(pathToFileURL(join(web, "lib", "deployments.ts")).href);

const problems = [];
const fail = (msg) => problems.push(msg);

// ---------------------------------------------------------------------------------------------------------------------
// 1. Source check

const norm = (s) =>
  s
    .replace(/\*\*/g, "")
    .replace(/`/g, "")
    .replace(/[‘’]/g, "'")
    .replace(/\s+/g, " ")
    .trim();

const sources = [];
const add = (label, source) => {
  if (source) sources.push([label, source]);
};
for (const [k, c] of Object.entries(dep.CONTRACTS)) add(`CONTRACTS.${k}`, c.source);
for (const [k, v] of Object.entries(dep.VERIFICATION)) add(`VERIFICATION.${k}`, v.source);
for (const s of facts.RECORDED_BUY) add(`RECORDED_BUY step ${s.n}`, s.source);
add("AMOUNTS", facts.AMOUNTS.source);
add("EXIT_AMOUNTS", facts.EXIT_AMOUNTS.source);
add("UNDELIVERED", facts.UNDELIVERED.source);
add("SAMPLE", facts.SAMPLE.source);
add("COST", facts.COST.source);
add("LATENCY", facts.LATENCY.source);
add("TRADE_GAP", facts.TRADE_GAP.source);
add("EQUAL_PRICE", facts.EQUAL_PRICE.source);
for (const [k, c] of Object.entries(facts.CLAIMS)) add(`CLAIMS.${k}`, c.source);

const cache = new Map();
const readSource = (file) => {
  if (!cache.has(file)) {
    const p = join(repo, file);
    cache.set(file, existsSync(p) ? norm(readFileSync(p, "utf8")) : null);
  }
  return cache.get(file);
};

let skipped = 0;
let checked = 0;
for (const [label, s] of sources) {
  const text = readSource(s.file);
  if (text === null) {
    skipped++;
    continue;
  }
  const needles = Array.isArray(s.needle) ? s.needle : [s.needle];
  for (const n of needles) {
    checked++;
    if (!text.includes(norm(n))) fail(`source: ${label}: "${n.slice(0, 70)}" not found in ${s.file}`);
  }
  if (!/^\d{4}-\d{2}-\d{2}$/.test(s.checkedOn)) fail(`source: ${label}: checkedOn is not a date`);
}
if (skipped) console.warn(`check-facts: ${skipped} source(s) skipped, the repository files are not on disk next to web/`);

// anchors used in README links must be real headings
const readme = readSource("README.md");
if (readme !== null) {
  const raw = readFileSync(join(repo, "README.md"), "utf8");
  const slug = (h) =>
    h
      .replace(/[`*_]/g, "")
      .trim()
      .toLowerCase()
      .replace(/[^\p{L}\p{N}\s-]/gu, "")
      .replace(/\s/g, "-");
  const slugs = new Set(raw.split("\n").filter((l) => /^#{1,6}\s/.test(l)).map((l) => slug(l.replace(/^#+\s*/, ""))));
  for (const [k, url] of Object.entries(facts.README_LINKS)) {
    const m = url.match(/\/README\.md#(.+)$/);
    if (m && !slugs.has(m[1])) fail(`anchor: README_LINKS.${k}: #${m[1]} is not a heading in README.md`);
  }
}

// internal consistency
for (const a of dep.ALL_ADDRESSES) if (!/^0x[0-9a-fA-F]{40}$/.test(a)) fail(`shape: address ${a}`);
for (const h of facts.ALLOWED_HASHES) if (!/^0x[0-9a-f]{64}$/.test(h)) fail(`shape: hash ${h}`);
if (facts.LATENCY.ratio !== `${facts.LATENCY.oneSecond} of ${facts.LATENCY.delivered}`) fail("LATENCY.ratio does not match its counts");
if (Number(facts.AMOUNTS.vaultReceives).toFixed(8) !== facts.AMOUNTS.vaultReceivesShort) fail("AMOUNTS.vaultReceivesShort is not the 8 decimal rounding");

// ---------------------------------------------------------------------------------------------------------------------
// 2. Page check

if (!existsSync(out)) {
  console.error("check-facts: out/ not found. Run the build first.");
  process.exit(1);
}

const htmlFiles = [];
(function walk(dir) {
  for (const n of readdirSync(dir)) {
    const f = join(dir, n);
    if (statSync(f).isDirectory()) walk(f);
    else if (n.endsWith(".html")) htmlFiles.push(f);
  }
})(out);

const allowedAddr = new Set(dep.ALL_ADDRESSES);
const allowedHash = new Set(facts.ALLOWED_HASHES);
const allowedFull = [...allowedAddr, ...allowedHash];
const allowedBlocks = new Set(facts.ALLOWED_BLOCKS);
const allowedAmounts = new Set(facts.ALLOWED_AMOUNTS);
const allowedPhrases = new Set(facts.ALLOWED_PHRASES);

for (const file of htmlFiles) {
  const rel = relative(web, file);
  const html = readFileSync(file, "utf8").replace(/<script[\s\S]*?<\/script>/g, " ").replace(/<style[\s\S]*?<\/style>/g, " ");
  const text = html
    .replace(/<[^>]+>/g, " ")
    .replace(/&amp;/g, "&")
    .replace(/&#x27;|&#39;/g, "'")
    .replace(/&nbsp;/g, " ")
    .replace(/\s+/g, " ");

  // hex: shortened forms first, then whole values
  let rest = html;
  for (const m of html.matchAll(/(0x[0-9a-fA-F]{4,})(?:…|\.{3})([0-9a-fA-F]{4,})/g)) {
    if (!allowedFull.some((v) => v.startsWith(m[1]) && v.toLowerCase().endsWith(m[2].toLowerCase()))) {
      fail(`page: ${rel}: shortened hex ${m[0]} matches no known address or hash`);
    }
    rest = rest.replace(m[0], " ");
  }
  for (const m of rest.matchAll(/0x[0-9a-fA-F]+/g)) {
    const v = m[0];
    if (v.length < 6) continue;
    if (v.length === 42) {
      if (!allowedAddr.has(v)) fail(`page: ${rel}: address ${v} is not in deployments.ts`);
    } else if (v.length === 66) {
      if (!allowedHash.has(v)) fail(`page: ${rel}: hash ${v} is not in facts.ts`);
    } else fail(`page: ${rel}: unknown hex value ${v}`);
  }

  // figures, in visible text only. Decimals first, then removed, so their digits are not read as block numbers.
  for (const m of text.matchAll(/\b\d+\.\d{3,}\b/g)) {
    if (!allowedAmounts.has(m[0])) fail(`page: ${rel}: amount ${m[0]} is not listed in facts.ts`);
  }
  const integers = text.replace(/\b\d+\.\d+\b/g, " ");
  for (const m of integers.matchAll(/\b\d{1,3}(?:,\d{3})+\b|\b\d{7,}\b/g)) {
    if (!allowedBlocks.has(m[0])) fail(`page: ${rel}: number ${m[0]} is not a listed block number`);
  }
  for (const m of text.matchAll(/\b\d+ of \d+\b/g)) {
    if (!allowedPhrases.has(m[0])) fail(`page: ${rel}: figure "${m[0]}" is not listed in facts.ts`);
  }
  for (const m of text.matchAll(/\b\d+ seconds?\b/g)) {
    if (!allowedPhrases.has(m[0])) fail(`page: ${rel}: figure "${m[0]}" is not listed in facts.ts`);
  }
}

// ---------------------------------------------------------------------------------------------------------------------
// 3. Links on the landing page (offline; scripts/check-links.mjs makes the network requests, on demand)

{
  const bases = [dep.REPO_URL, ...Object.values(dep.CHAINS).map((c) => c.explorer)];
  for (const col of dep.FOOTER_COLUMNS) {
    for (const l of col.links) {
      if (l.external) {
        if (!bases.some((b) => l.href.startsWith(b))) fail(`footer: "${l.label}" -> ${l.href} does not start with a known base`);
      } else if (!l.href.startsWith("/")) fail(`footer: "${l.label}" -> ${l.href} is neither external nor root-relative`);
    }
  }
  const indexFile = join(out, "index.html");
  if (existsSync(indexFile)) {
    const raw = readFileSync(indexFile, "utf8");
    const noScripts = raw.replace(/<script[\s\S]*?<\/script>/g, " ");
    const ids = new Set([...noScripts.matchAll(/\sid="([^"]+)"/g)].map((m) => m[1]));
    for (const m of noScripts.matchAll(/href="\/?#([^"]+)"/g)) {
      if (!ids.has(m[1])) fail(`anchor: the landing links to #${m[1]}, which is not an id on the page`);
    }
    const plain = noScripts.replace(/<[^>]+>/g, " ").replace(/&amp;/g, "&").replace(/\s+/g, " ");
    const bottom = "\u00A9 2026 Mooch \u00B7 Testnet prototype built for the Reactive Omni Buildathon \u00B7 MIT licensed \u00B7 Not financial advice";
    if (!plain.includes(bottom)) fail("footer: the bottom line is not exactly the agreed text");
  }
}

if (problems.length) {
  console.error(`check-facts: ${problems.length} problem(s)`);
  for (const p of problems) console.error("  " + p);
  process.exit(1);
}
console.log(`check-facts: ok (${checked} needles found in the repository files, ${htmlFiles.length} built pages compared)`);
