// Offline link check for the built site: every internal link on the docs pages, the landing and the app pages must point at a page that exists
// in out/, and every #anchor must be an id on that page. External links are not requested here (scripts/check-links.mjs does that, on demand).
import { existsSync, readFileSync, readdirSync, statSync } from "node:fs";
import { join, relative } from "node:path";
import { fileURLToPath } from "node:url";

const web = join(fileURLToPath(new URL(".", import.meta.url)), "..");
const out = join(web, "out");
if (!existsSync(out)) { console.error("check-docs-links: out/ not found. Run the build first."); process.exit(1); }
const pages = [];
(function walk(d) {
  for (const n of readdirSync(d)) {
    const f = join(d, n);
    if (statSync(f).isDirectory()) walk(f);
    else if (n.endsWith(".html") && !n.startsWith("404") && !n.startsWith("_not-found")) pages.push(f);
  }
})(out);
const html = new Map();
const read = (f) => (html.has(f) ? html.get(f) : (html.set(f, readFileSync(f, "utf8")), html.get(f)));
const problems = [];
let checked = 0;
for (const file of pages) {
  const rel = relative(out, file);
  const h = read(file);
  for (const m of h.matchAll(/<a\b[^>]*?\shref="([^"]+)"/g)) {
    const href = m[1].replace(/&amp;/g, "&");
    if (!href.startsWith("/") || href.startsWith("//")) continue;
    const [pathAndQuery, hash] = href.split("#");
    const path = pathAndQuery.split("?")[0];
    if (/^\/(_next|docs\/search-index)/.test(path)) continue;
    checked++;
    const target = path === "/" ? join(out, "index.html") : join(out, path.replace(/^\//, ""), path.endsWith("/") ? "index.html" : "");
    const tfile = existsSync(target) && statSync(target).isFile() ? target : existsSync(target + ".html") ? target + ".html" : existsSync(join(out, path.replace(/^\//, ""))) && statSync(join(out, path.replace(/^\//, ""))).isFile() ? join(out, path.replace(/^\//, "")) : null;
    if (!tfile) { problems.push(`${rel}: ${href} points at no page`); continue; }
    if (hash && tfile.endsWith(".html")) {
      const t = read(tfile);
      if (!new RegExp(`\\sid="${hash.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")}"`).test(t)) problems.push(`${rel}: ${href} has no #${hash} on the target`);
    }
  }
}
if (problems.length) { console.error(`check-docs-links: ${problems.length} problem(s)\n  ` + [...new Set(problems)].join("\n  ")); process.exit(1); }
console.log(`check-docs-links: ok (${checked} internal links on ${pages.length} pages)`);
