#!/usr/bin/env node
// Post-build check of what actually ships in out/ (design review section 5.6, "no gradients, no glow").
// lint-copy.mjs checks the source. This checks the generated CSS, HTML and JavaScript.

import { readdirSync, readFileSync, statSync, existsSync } from "node:fs";
import { join, relative } from "node:path";
import { fileURLToPath } from "node:url";
import { shadowHasBlur } from "./lint-shared.mjs";

const root = join(fileURLToPath(new URL(".", import.meta.url)), "..");
const out = join(root, "out");
if (!existsSync(out)) {
  console.error("lint-output: out/ not found. Run the build first.");
  process.exit(1);
}

const EM_DASH = String.fromCharCode(0x2014);
const violations = [];
let files = 0;

function walk(dir, acc = []) {
  for (const n of readdirSync(dir)) {
    const f = join(dir, n);
    if (statSync(f).isDirectory()) {
      if (relative(out, f) === "fonts") continue; // licence texts are not copy
      walk(f, acc);
    } else if (/\.(css|html|js|txt|svg)$/.test(n)) acc.push(f);
  }
  return acc;
}

for (const f of walk(out)) {
  files++;
  const rel = relative(root, f);
  const text = readFileSync(f, "utf8");
  const bad = (rule) => violations.push(`${rel}  ${rule}`);
  if (text.includes(EM_DASH)) bad("em-dash");
  // JavaScript chunks are mostly library code (motion carries the names of every CSS function it can animate),
  // so only the markup and styles we author are checked for visual rules.
  if (f.endsWith(".js")) continue;
  if (/gradient\s*\(/i.test(text)) bad("gradient-function");
  if (/<\s*(?:linear|radial)Gradient\b/i.test(text)) bad("svg-gradient-element");
  if (/--tw-gradient/.test(text)) bad("gradient-variable");
  if (/drop-shadow|text-shadow/.test(text)) bad("glow-shadow");
  if (/backdrop-filter|backdrop-blur/.test(text)) bad("backdrop-filter");
  for (const m of text.matchAll(/box-shadow\s*:\s*([^;}]+)/gi)) {
    if (/var\(--tw-/.test(m[1])) bad("tailwind-shadow-utility");
    else if (shadowHasBlur(m[1])) bad("shadow-with-blur");
  }
  if (f.endsWith(".css")) {
    for (const m of text.matchAll(/blur\(\s*([\d.]+)\s*(px)?\s*\)/g)) {
      if (parseFloat(m[1]) > 8) bad("blur-over-8px");
    }
  }
}

if (violations.length) {
  console.error(`lint-output: ${violations.length} violation(s) in ${files} files`);
  for (const v of violations) console.error("  " + v);
  process.exit(1);
}
console.log(`lint-output: ok (${files} built files scanned)`);
