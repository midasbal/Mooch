#!/usr/bin/env node
// On-demand link checker. NOT part of the build: it needs the network.
//   node scripts/check-links.mjs                   check every external link in out/ with a HEAD request (GET if HEAD is refused)
//   node scripts/check-links.mjs --list            only list the links, no requests
//   node scripts/check-links.mjs --skip=github.com skip hosts (comma separated). Use this while the repository is private.
//
// Also checks, offline, that every #anchor on the landing page is an id on the page. Exit code 1 if anything is broken.
// Sourcify lookup pages are single-page apps that answer 200 for any path, so a 200 there proves nothing: open them in a browser.

import { existsSync, readFileSync, readdirSync, statSync } from "node:fs";
import { join, relative } from "node:path";
import { fileURLToPath } from "node:url";

const web = join(fileURLToPath(new URL(".", import.meta.url)), "..");
const out = join(web, "out");
if (!existsSync(out)) {
  console.error("check-links: out/ not found. Run the build first.");
  process.exit(1);
}

const args = process.argv.slice(2);
const listOnly = args.includes("--list");
const skip = (args.find((a) => a.startsWith("--skip=")) || "").slice(7).split(",").filter(Boolean);

const pages = [];
(function walk(d) {
  for (const n of readdirSync(d)) {
    const f = join(d, n);
    if (statSync(f).isDirectory()) walk(f);
    else if (n.endsWith(".html")) pages.push(f);
  }
})(out);

const links = new Map(); // url -> pages
let broken = 0;
for (const page of pages) {
  const html = readFileSync(page, "utf8").replace(/<script[\s\S]*?<\/script>/g, " ");
  const rel = relative(out, page);
  for (const m of html.matchAll(/href="(https?:\/\/[^"#]+)(#[^"]*)?"/g)) {
    const url = m[1];
    if (!links.has(url)) links.set(url, new Set());
    links.get(url).add(rel);
  }
  if (rel === "index.html") {
    const ids = new Set([...html.matchAll(/\sid="([^"]+)"/g)].map((x) => x[1]));
    for (const m of html.matchAll(/href="\/?#([^"]+)"/g)) {
      if (!ids.has(m[1])) {
        console.error(`BROKEN anchor  #${m[1]} is not an id on the landing page`);
        broken++;
      }
    }
  }
}

const urls = [...links.keys()].sort();
console.log(`check-links: ${urls.length} external links in ${pages.length} pages${skip.length ? `, skipping ${skip.join(", ")}` : ""}`);
if (listOnly) {
  for (const u of urls) console.log("  " + u);
  process.exit(broken ? 1 : 0);
}

async function probe(url) {
  const opts = { redirect: "follow", signal: AbortSignal.timeout(15000), headers: { "user-agent": "mooch-link-check/1.0" } };
  try {
    let r = await fetch(url, { ...opts, method: "HEAD" });
    if (r.status === 405 || r.status === 403 || r.status === 501) r = await fetch(url, { ...opts, method: "GET" });
    return r.status;
  } catch (e) {
    return `error: ${e.cause?.code || e.name}`;
  }
}

for (const url of urls) {
  const host = new URL(url).hostname;
  if (skip.some((s) => host === s || host.endsWith("." + s))) {
    console.log(`  skipped  ${url}`);
    continue;
  }
  const status = await probe(url);
  const ok = typeof status === "number" && status >= 200 && status < 400;
  if (!ok) broken++;
  console.log(`  ${ok ? "ok     " : "BROKEN "} ${String(status).padEnd(10)} ${url}`);
}
if (broken) {
  console.error(`check-links: ${broken} broken`);
  process.exit(1);
}
console.log("check-links: all links answered");
