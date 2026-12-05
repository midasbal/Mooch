#!/usr/bin/env node
// Fails the build when the built pages state something that lib/facts.ts and lib/deployments.ts do not.
//
// 1. Source check. Every needle in facts.ts, deployments.ts, registry.ts and appfacts.ts must appear in the repository file it cites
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
// The app's registry and facts, kept out of facts.ts and deployments.ts so the landing's bundle does not carry them.
const reg = await import(pathToFileURL(join(web, "lib", "registry.ts")).href);
const appfacts = await import(pathToFileURL(join(web, "lib", "appfacts.ts")).href);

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
add("DEPLOYER", reg.DEPLOYER.source);
for (const [k, c] of Object.entries(reg.INFRA)) add(`INFRA.${k}`, c.source);
for (const [k, c] of Object.entries(reg.TOKENS)) add(`TOKENS.${k}`, c.source);
for (const [k, c] of Object.entries(reg.POOLS)) add(`POOLS.${k}`, c.source);
add("RETIRED", reg.RETIRED.source);
for (const [k, c] of Object.entries(appfacts.CONTRACT_CONSTANTS)) add(`CONTRACT_CONSTANTS.${k}`, c.source);
add("DEPLOY_DEFAULTS", appfacts.DEPLOY_DEFAULTS.source);
add("CREATION_BYTES", appfacts.CREATION_BYTES.source);
for (const [i, s] of appfacts.START_COSTS.sources.entries()) add(`START_COSTS.${i}`, s);
add("START_FUNDING", appfacts.START_FUNDING.source);
add("REACTIVE_FAUCET", appfacts.REACTIVE_FAUCET.source);
add("BASE_FAUCETS", appfacts.BASE_FAUCETS.source);
add("OPEN_MINT", appfacts.OPEN_MINT.source);
add("TEST_WALLET", reg.TEST_WALLET.source);
for (const [i, s] of reg.TEST_PAIR.sources.entries()) add(`TEST_PAIR.${i}`, s);
for (const [k, c] of Object.entries(reg.FAUCETS)) add(`FAUCETS.${k}`, c.source);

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

// ---- the app's generated and copied data (APP-plan 8.1) ----

{
  const abiDir = join(web, "lib", "abi");
  const header = (await import(pathToFileURL(join(abiDir, "header.ts")).href)).ABI_HEADER;
  const reasons = await import(pathToFileURL(join(abiDir, "skipReasons.ts")).href);
  const vaultAbi = (await import(pathToFileURL(join(abiDir, "vault.ts")).href)).vaultAbi;
  const watcherAbi = (await import(pathToFileURL(join(abiDir, "watcher.ts")).href)).watcherAbi;
  const small = await import(pathToFileURL(join(abiDir, "small.ts")).href);
  const reasonMap = await import(pathToFileURL(join(web, "lib", "reasons.ts")).href);
  const { createHash } = await import("node:crypto");

  // the generated files describe the CURRENT src/: every source file's hash matches, so a changed contract fails until gen-abi runs again
  const srcDir = join(repo, "src");
  if (existsSync(srcDir)) {
    const files = [];
    (function walk(d, base) {
      for (const n of readdirSync(d).sort()) {
        const f = join(d, n);
        if (statSync(f).isDirectory()) walk(f, base);
        else if (n.endsWith(".sol")) files.push([relative(base, f).split("\\").join("/"), createHash("sha256").update(readFileSync(f)).digest("hex")]);
      }
    })(srcDir, srcDir);
    for (const [name, hash] of files) {
      if (header.sources[name] !== hash) fail(`abi: src/${name} changed since lib/abi was generated (run scripts/gen-abi.mjs from a clean scratch build)`);
    }
    for (const name of Object.keys(header.sources)) if (!files.some(([n]) => n === name)) fail(`abi: lib/abi header lists src/${name}, which no longer exists`);

    // SkipReason enums: the generated lists equal the enums in the source, and every member has a plain-language entry
    const enumOf = (file, name) => {
      const m = readFileSync(join(srcDir, file), "utf8").match(new RegExp(`enum\\s+${name}\\s*\\{([\\s\\S]*?)\\}`));
      return m[1].split("\n").map((l) => l.replace(/\/\/.*$/, "").trim()).join(" ").split(",").map((s) => s.trim()).filter(Boolean);
    };
    for (const [file, gen, map, label] of [
      ["MoochVault.sol", reasons.VAULT_SKIP_REASONS, reasonMap.VAULT_REASONS, "vault"],
      ["MoochWatcher.sol", reasons.WATCHER_SKIP_REASONS, reasonMap.WATCHER_REASONS, "watcher"],
    ]) {
      const fromSrc = enumOf(file, "SkipReason");
      if (JSON.stringify(fromSrc) !== JSON.stringify(gen)) fail(`abi: ${label} SkipReason in src/${file} differs from lib/abi/skipReasons.ts`);
      for (const r of fromSrc) if (!map[r] || !map[r].text || !map[r].label || !map[r].tone) fail(`reasons: ${label} reason ${r} has no plain-language entry in lib/reasons.ts`);
      for (const r of Object.keys(map)) if (!fromSrc.includes(r)) fail(`reasons: lib/reasons.ts has an entry for ${r}, which is not a ${label} SkipReason`);
    }
  }

  // creation sizes in the header equal the figures recorded in the repository (README / REPORT-scripts: 26,580 and 9,791 bytes)
  if (header.vault.creationBytes !== appfacts.CREATION_BYTES.vault) fail(`abi: vault creation is ${header.vault.creationBytes} bytes, facts say ${appfacts.CREATION_BYTES.vault}`);
  if (header.watcher.creationBytes !== appfacts.CREATION_BYTES.watcher) fail(`abi: watcher creation is ${header.watcher.creationBytes} bytes, facts say ${appfacts.CREATION_BYTES.watcher}`);
  for (const k of ["vault", "watcher"]) {
    for (const f of ["creationKeccak256", "runtimeKeccak256"]) if (!/^0x[0-9a-f]{64}$/.test(header[k][f])) fail(`abi: header.${k}.${f} is not a hash`);
  }

  // every function, event and error name the app code mentions exists in a generated ABI
  const known = (type) => new Set([...vaultAbi, ...watcherAbi, ...small.erc20Abi, ...small.payableAbi, ...small.extsloadAbi].filter((e) => e.type === type).map((e) => e.name));
  const fns = known("function");
  const evs = known("event");
  const appFiles = [];
  for (const d of ["lib/app", "components/app"]) {
    (function walk(dir) {
      for (const n of readdirSync(dir)) {
        const f = join(dir, n);
        if (statSync(f).isDirectory()) walk(f);
        else if (/\.(ts|tsx)$/.test(n)) appFiles.push(f);
      }
    })(join(web, d));
  }
  for (const f of appFiles) {
    const text = readFileSync(f, "utf8");
    const rel = relative(web, f);
    for (const m of text.matchAll(/functionName:\s*"(\w+)"/g)) if (!fns.has(m[1])) fail(`abi: ${rel} calls ${m[1]}(), which no ABI has`);
    for (const m of text.matchAll(/\b(?:d|ev)\.name === "(\w+)"/g)) if (!evs.has(m[1])) fail(`abi: ${rel} reads the event ${m[1]}, which no ABI has`);
    for (const m of text.matchAll(/\bfn: "(\w+)"/g)) if (m[1] && m[1] !== "constructor" && !fns.has(m[1])) fail(`abi: ${rel} calls ${m[1]}(), which no ABI has`);
    for (const m of text.matchAll(/, (?:V|W), "(\w+)"/g)) if (!fns.has(m[1])) fail(`abi: ${rel} reads ${m[1]}(), which no ABI has`);
    for (const m of text.matchAll(/const names = \[([^\]]+)\] as const/g)) {
      for (const n of m[1].match(/"(\w+)"/g) || []) if (!fns.has(n.slice(1, -1))) fail(`abi: ${rel} reads ${n.slice(1, -1)}(), which no ABI has`);
    }
  }

  // every custom error either contract can revert with has a plain sentence (an unknown one is shown raw, but these two must be covered)
  {
    const sentences = (await import(pathToFileURL(join(web, "lib", "app", "errors.ts")).href)).ERROR_SENTENCES;
    const names = new Set([...vaultAbi, ...watcherAbi].filter((e) => e.type === "error").map((e) => e.name));
    for (const n of names) if (!sentences[n]) fail(`errors: ${n} is a custom error in the ABI and has no sentence in lib/app/errors.ts`);
    for (const n of Object.keys(sentences)) if (!names.has(n)) fail(`errors: lib/app/errors.ts has a sentence for ${n}, which no ABI has`);
  }

  // the constants copied from the contracts: the needle (the source line) must carry the same number
  for (const [k, c] of Object.entries(appfacts.CONTRACT_CONSTANTS)) {
    const m = String(c.source.needle).match(/=\s*([\d_]+);/);
    if (!m || Number(m[1].replace(/_/g, "")) !== c.value) fail(`constants: ${k} is ${c.value} but its source line says ${m ? m[1] : "no number"}`);
  }

  // chains: viem's ids and the endpoints in lib/measured.ts agree with lib/deployments.ts
  const chains = await import(pathToFileURL(join(web, "lib", "app", "chains.ts")).href);
  const measured = await import(pathToFileURL(join(web, "lib", "measured.ts")).href);
  for (const k of Object.keys(dep.CHAINS)) {
    if (chains.VIEM_CHAIN[k].id !== dep.CHAINS[k].id) fail(`chains: ${k} has id ${chains.VIEM_CHAIN[k].id} in viem and ${dep.CHAINS[k].id} in deployments.ts`);
    if (measured.RPC[k][0].url !== dep.CHAINS[k].rpc) fail(`chains: the first measured RPC for ${k} is not the one in deployments.ts`);
  }
  for (const a of reg.REGISTRY_ADDRESSES) if (!/^0x[0-9a-fA-F]{40}$/.test(a)) fail(`shape: registry address ${a}`);
  if (reg.DEMO_PAIR.vault !== dep.CONTRACTS.vault.address) fail("registry: the demo pair's vault is not CONTRACTS.vault");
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

const allowedAddr = new Set([...dep.ALL_ADDRESSES, ...reg.REGISTRY_ADDRESSES]);
const allowedHash = new Set([...facts.ALLOWED_HASHES, ...reg.REGISTRY_HASHES]);
const allowedFull = [...allowedAddr, ...allowedHash];
const allowedBlocks = new Set([...facts.ALLOWED_BLOCKS, ...Object.values(dep.CHAINS).map((c) => String(c.id))]); // a chain id is a figure the guide may print
const allowedAmounts = new Set([...facts.ALLOWED_AMOUNTS, ...appfacts.ALLOWED_APP_AMOUNTS]);
const allowedPhrases = new Set(facts.ALLOWED_PHRASES);

// The docs say nothing the repository does not: every address, hash and figure on a docs page must appear in the README, the evidence records
// or the web app's facts. (The docs pages carry many more figures than the facts lists hold, so they get this corpus check, not the one below.)
const corpus = (() => {
  const parts = [readFileSync(join(web, "..", "README.md"), "utf8")];
  const ev = join(web, "..", "docs", "evidence");
  for (const n of readdirSync(ev)) if (n.endsWith(".md")) parts.push(readFileSync(join(ev, n), "utf8"));
  (function walk(dir) {
    for (const n of readdirSync(dir)) {
      const f = join(dir, n);
      if (statSync(f).isDirectory()) walk(f);
      else if (/\.(ts|tsx)$/.test(n) && !f.includes(join("lib", "docs")) && !f.includes(join("lib", "abi"))) parts.push(readFileSync(f, "utf8"));
    }
  })(join(web, "lib"));
  return parts.join("\n").toLowerCase();
})();
let docsPages = 0;

for (const file of htmlFiles) {
  const rel = relative(web, file);
  if (rel.split("\\").join("/").startsWith("out/docs/")) {
    docsPages++;
    const dtext = readFileSync(file, "utf8")
      .replace(/<script[\s\S]*?<\/script>/g, " ")
      .replace(/<style[\s\S]*?<\/style>/g, " ")
      .replace(/<[^>]+>/g, " ")
      .replace(/&amp;/g, "&")
      .replace(/&#x27;|&#39;/g, "'")
      .replace(/\s+/g, " ");
    for (const m of dtext.matchAll(/0x[0-9a-fA-F]{6,}/g)) if (!corpus.includes(m[0].toLowerCase())) fail(`docs: ${rel}: ${m[0]} is in no README, evidence record or fact list`);
    const noHex = dtext.replace(/0x[0-9a-fA-F]+/g, " ");
    for (const m of noHex.matchAll(/(?<![\w.])\d[\d,]*(?:\.\d+)?(?![\w])/g)) {
      const tok = m[0].replace(/,$/, "");
      const digits = tok.replace(/[^0-9]/g, "");
      if (digits.length < 3 && !tok.includes(".")) continue;
      if (!corpus.includes(tok.toLowerCase())) fail(`docs: ${rel}: the figure ${tok} is in no README, evidence record or fact list`);
    }
    continue;
  }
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

  // The states gallery shows made-up amounts on purpose (it reads no chain): addresses and hashes are still checked above, figures are not.
  if (rel.split("\\").join("/").includes("preview/app-states/")) continue;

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
console.log(`check-facts: ok (${docsPages} docs pages against the README, the evidence and the facts, ${checked} needles found in the repository files, ${htmlFiles.length} built pages compared)`);
