#!/usr/bin/env node
// Keeps wallet and chain code out of the landing (APP-plan 9.2). Run after the build.
//
// It lists every script the landing's HTML loads (src and preload), plus the inline ones, and fails if any contains a marker
// string of the wallet stack or of a viem client. The app's own page must contain the read client (that shows the markers are
// the right ones), and must NOT contain the wallet markers yet: the wallet stack is a lazy chunk, loaded on "Connect".
//
//   node scripts/guard-landing-deps.mjs

import { existsSync, readFileSync, readdirSync, statSync } from "node:fs";
import { join } from "node:path";
import { fileURLToPath } from "node:url";

const web = join(fileURLToPath(new URL(".", import.meta.url)), "..");
const out = join(web, "out");
if (!existsSync(out)) {
  console.error("guard-landing-deps: out/ not found. Run the build first.");
  process.exit(1);
}

// Strings that only exist when the wallet stack or a viem client is in the bundle.
const WALLET = ["wallet_switchEthereumChain", "wallet_addEthereumChain", "eip6963:announceProvider", "eip6963:requestProvider"];
// Names that survive minification because they are RPC method names or protocol strings.
const MARKERS = [...WALLET, "eth_getLogs", "eth_call", "eth_getBalance", "eth_blockNumber"];

function scriptsOf(route) {
  const file = join(out, route === "/" ? "" : route, "index.html");
  if (!existsSync(file)) return null;
  const html = readFileSync(file, "utf8");
  const srcs = new Set();
  for (const m of html.matchAll(/<script([^>]*)\ssrc="([^"]+)"([^>]*)>/g)) srcs.add(m[2]);
  for (const m of html.matchAll(/<link[^>]*rel="preload"[^>]*as="script"[^>]*href="([^"]+)"/g)) srcs.add(m[1]);
  for (const m of html.matchAll(/<link[^>]*href="([^"]+\.js)"[^>]*rel="preload"/g)) srcs.add(m[1]);
  const files = [...srcs].map((s) => [s.split("/").pop(), join(out, s.replace(/^\//, "").split("?")[0])]).filter(([, p]) => existsSync(p));
  const text = files.map(([, p]) => readFileSync(p, "utf8")).join("\n") + "\n" + [...html.matchAll(/<script(?![^>]*\ssrc=)[^>]*>([\s\S]*?)<\/script>/g)].map((m) => m[1]).join("\n");
  return { files: files.map(([n]) => n), text };
}

const problems = [];
const landing = scriptsOf("/");
if (!landing) problems.push("out/index.html not found");
else {
  for (const m of MARKERS) if (landing.text.includes(m)) problems.push(`the landing's scripts contain "${m}"`);
  // the packages by name, in case a bundle keeps module paths in comments or error text
  for (const m of ["@wagmi/core", "wagmi/connectors", "viem/chains"]) if (landing.text.includes(m)) problems.push(`the landing's scripts contain "${m}"`);
}

const app = scriptsOf("/app/");
if (!app) problems.push("out/app/index.html not found");
else {
  if (!app.text.includes("eth_call")) problems.push("the /app page does not contain the read client: the markers cannot be trusted (check them)");
  for (const m of WALLET) if (app.text.includes(m)) problems.push(`the /app first load contains the wallet marker "${m}": the wallet stack must be a lazy chunk`);
}

if (problems.length) {
  console.error(`guard-landing-deps: ${problems.length} problem(s)`);
  for (const p of problems) console.error("  " + p);
  process.exit(1);
}
console.log(`guard-landing-deps: ok (${landing.files.length} landing scripts checked against ${MARKERS.length} markers; the /app first load has the read client and no wallet code)`);
