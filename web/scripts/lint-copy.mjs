#!/usr/bin/env node
// Mechanical guards for the hard rules (design review section 5.6). Runs before every build and fails it on a violation.
//
//   no em dashes anywhere in copy or code
//   no gradients, in any form (functions, Tailwind utilities, color stops)
//   no glow: box-shadow only with a zero blur radius, no drop-shadow, no text-shadow
//   no glass: no backdrop filters
//   blur() only inside styles/motion.css, at most 8 px (the reveal)
//   banned words: audited (unless "not audited"), trustless, guaranteed, secure, instant, partner
//   banned phrases: "same price as", "never miss", "set and forget", "fully automatic"
//   no <linearGradient> or <radialGradient> elements in any SVG, inline or in a file
//   accent highlight: at most one <Highlight> per heading, only inside a heading, at most four words
//
// Scans app, components, lib, styles, content and public (except public/fonts). Scripts and config files are not copy.

import { readdirSync, readFileSync, statSync, existsSync } from "node:fs";
import { join, relative, sep } from "node:path";
import { fileURLToPath } from "node:url";
import { shadowHasBlur } from "./lint-shared.mjs";

const root = join(fileURLToPath(new URL(".", import.meta.url)), "..");
const SCAN_DIRS = ["app", "components", "lib", "styles", "content", "public"];
const SKIP_DIRS = new Set(["node_modules", ".next", "out", ".vercel"]);
const SKIP_PREFIXES = [join("public", "fonts")];
const TEXT_EXT = new Set([".ts", ".tsx", ".js", ".mjs", ".css", ".md", ".mdx", ".json", ".svg", ".html", ".txt"]);
const MOTION_FILE = join("styles", "motion.css");

// The one sentence that must name the word "partnered", because it denies a partnership.
const ALLOWED_SENTENCES = ["It is not affiliated with, endorsed by or partnered with any of them."];

const BANNED_PHRASES = [/same\s+price\s+as/i, /never\s+miss/i, /set\s+and\s+forget/i, /fully\s+automatic/i];

const EM_DASH = String.fromCharCode(0x2014);
const violations = [];

function walk(dir, out = []) {
  if (!existsSync(dir)) return out;
  for (const name of readdirSync(dir)) {
    if (SKIP_DIRS.has(name)) continue;
    const full = join(dir, name);
    const rel = relative(root, full);
    if (SKIP_PREFIXES.some((p) => rel === p || rel.startsWith(p + sep))) continue;
    const st = statSync(full);
    if (st.isDirectory()) walk(full, out);
    else if (TEXT_EXT.has(full.slice(full.lastIndexOf(".")))) out.push(full);
  }
  return out;
}

function report(rel, lineNo, rule, text) {
  violations.push(`${rel}:${lineNo}  ${rule}  ${text.trim().slice(0, 90)}`);
}

let fileCount = 0;
for (const dir of SCAN_DIRS) {
  for (const file of walk(join(root, dir))) {
    fileCount++;
    const rel = relative(root, file);
    const isMotion = rel === MOTION_FILE;
    let text = readFileSync(file, "utf8");
    for (const s of ALLOWED_SENTENCES) text = text.split(s).join(" ".repeat(s.length));
    const lines = text.split("\n");

    // The accent highlight (components/Highlight.tsx): one per heading, inside a heading, a short phrase.
    if (file.endsWith(".tsx") && !rel.endsWith(join("components", "Highlight.tsx"))) {
      const lineOf = (index) => text.slice(0, index).split("\n").length;
      let inHeadings = 0;
      for (const h of text.matchAll(/<h[1-6]\b[\s\S]*?<\/h[1-6]>/g)) {
        const n = (h[0].match(/<Highlight\b/g) || []).length;
        inHeadings += n;
        if (n > 1) report(rel, lineOf(h.index), "highlight-more-than-one-per-heading", h[0].slice(0, 80).replace(/\s+/g, " "));
      }
      const total = (text.match(/<Highlight\b/g) || []).length;
      if (total > inHeadings) report(rel, lineOf(text.indexOf("<Highlight")), "highlight-outside-heading", "Highlight belongs inside a heading");
      for (const m of text.matchAll(/<Highlight\b[^>]*>([^<]*)<\/Highlight>/g)) {
        if (m[1].trim().split(/\s+/).length > 4) report(rel, lineOf(m.index), "highlight-too-long", m[1].trim());
      }
      if (/Hero\.tsx$/.test(rel) && total > 0) report(rel, 1, "highlight-in-hero", "the hero keeps its underline");
    }

    lines.forEach((line, i) => {
      const n = i + 1;
      if (line.includes(EM_DASH)) report(rel, n, "em-dash", line);

      if (/gradient\s*\(/i.test(line)) report(rel, n, "gradient-function", line);
      if (/(?<![\w-])bg-(?:gradient|linear|radial|conic)/.test(line)) report(rel, n, "gradient-utility", line);
      if (/(?<![\w-])(?:from|via|to)-(?:\d|\[|\(|[a-z]+-\d{2,3}\b)/.test(line)) report(rel, n, "gradient-color-stop", line);
      if (/--tw-gradient/.test(line)) report(rel, n, "gradient-variable", line);

      if (/(?<![\w-])shadow-(?!none\b)/.test(line)) report(rel, n, "shadow-utility", line);
      if (/drop-shadow|text-shadow|textShadow/.test(line)) report(rel, n, "glow-shadow", line);
      const decl = line.match(/box-shadow\s*:\s*([^;}]+)/i) || line.match(/boxShadow\s*:\s*["'`]([^"'`]+)["'`]/);
      if (decl && shadowHasBlur(decl[1])) report(rel, n, "shadow-with-blur", line);
      // multi-line box-shadow declarations: flag the continuation lines too
      if (/box-shadow\s*:\s*$/i.test(line)) report(rel, n, "box-shadow-multiline-unchecked", line);

      if (/backdrop-(?:filter|blur)|backdropFilter/.test(line)) report(rel, n, "backdrop-filter", line);

      for (const m of line.matchAll(/(?<![\w-])blur\(\s*([\d.]+)\s*(px|rem|em)?\s*\)/g)) {
        if (!isMotion) report(rel, n, "blur-outside-motion-css", line);
        else if (m[2] && m[2] !== "px") report(rel, n, "blur-not-px", line);
        else if (parseFloat(m[1]) > 8) report(rel, n, "blur-over-8px", line);
      }
      if (!isMotion && /(?<![\w-])blur-(?:\w+|\[)/.test(line)) report(rel, n, "blur-utility", line);

      if (/(?<!\bnot\s)\baudited\b/i.test(line)) report(rel, n, "banned-word:audited", line);
      if (/\btrustless\b/i.test(line)) report(rel, n, "banned-word:trustless", line);
      if (/\bguarantee[sd]?\b/i.test(line)) report(rel, n, "banned-word:guaranteed", line);
      if (/\bsecure(?:ly)?\b/i.test(line)) report(rel, n, "banned-word:secure", line);
      if (/\binstant(?:ly)?\b/i.test(line)) report(rel, n, "banned-word:instant", line);
      if (/\bpartner(?:s|ed|ship|ships)?\b/i.test(line)) report(rel, n, "banned-word:partner", line);

      for (const phrase of BANNED_PHRASES) {
        if (phrase.test(line)) report(rel, n, `banned-phrase:${phrase.source}`, line);
      }
      if (/<\s*(?:linear|radial)Gradient\b/i.test(line)) report(rel, n, "svg-gradient-element", line);
    });
  }
}

if (violations.length) {
  console.error(`lint-copy: ${violations.length} violation(s) in ${fileCount} files`);
  for (const v of violations) console.error("  " + v);
  process.exit(1);
}
console.log(`lint-copy: ok (${fileCount} files scanned)`);
