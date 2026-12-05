// Builds lib/docs/generated.ts and public/docs/search-index.json from content/docs/*.md (APP docs plan: DOCS-plan.md).
// Front matter between two lines of three hyphens: title, summary, group (guide or dev), order, github (a repository path), related (slugs), mark (one word of the title to highlight).
// A page whose body holds the line <!-- generated:contract-reference --> gets the reference built from the ABI and the source, so it cannot drift.
import { existsSync, mkdirSync, readFileSync, readdirSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const web = join(fileURLToPath(new URL(".", import.meta.url)), "..");
const root = join(web, "..");
const dir = join(web, "content", "docs");
const { slugify } = await import(pathToFileURL(join(web, "lib", "docs", "slug.ts")).href);

function parse(file) {
  const raw = readFileSync(join(dir, file), "utf8");
  const m = raw.match(/^---\n([\s\S]*?)\n---\n([\s\S]*)$/);
  if (!m) throw new Error(`${file}: no front matter`);
  const meta = {};
  for (const line of m[1].split("\n")) {
    const i = line.indexOf(":");
    if (i > 0) meta[line.slice(0, i).trim()] = line.slice(i + 1).trim();
  }
  return { meta, body: m[2].replace(/^\n+/, "") };
}

async function contractReference() {
  const { vaultAbi } = await import(pathToFileURL(join(web, "lib", "abi", "vault.ts")).href);
  const { watcherAbi } = await import(pathToFileURL(join(web, "lib", "abi", "watcher.ts")).href);
  const t = (i) => (i.type === "tuple" ? `(${i.components.map(t).join(",")})` : i.type);
  const sig = (e) => `${e.name}(${e.inputs.map((i) => `${t(i)}${i.name ? " " + i.name : ""}`).join(", ")})`;
  const section = (title, abi, src) => {
    const fns = abi.filter((e) => e.type === "function");
    const reads = fns.filter((e) => e.stateMutability === "view" || e.stateMutability === "pure");
    const writes = fns.filter((e) => !(e.stateMutability === "view" || e.stateMutability === "pure"));
    const evs = abi.filter((e) => e.type === "event");
    const errs = abi.filter((e) => e.type === "error");
    let o = `## ${title}\n\nSource: [[${src}|${src}]]. Generated from the compiled ABI of the deployed build.\n\n`;
    o += `### ${title}: functions that change state\n\n| Function | Mutability | Returns |\n|---|---|---|\n`;
    for (const f of writes) o += `| \`${sig(f)}\` | ${f.stateMutability} | ${f.outputs.map(t).join(", ") || "nothing"} |\n`;
    o += `\n### ${title}: read functions\n\n| Function | Returns |\n|---|---|\n`;
    for (const f of reads) o += `| \`${sig(f)}\` | ${f.outputs.map((x) => t(x) + (x.name ? " " + x.name : "")).join(", ") || "nothing"} |\n`;
    o += `\n### ${title}: events\n\n| Event | Arguments |\n|---|---|\n`;
    for (const e of evs) o += `| \`${e.name}\` | ${e.inputs.map((i) => `${t(i)}${i.indexed ? " indexed" : ""} ${i.name}`).join(", ") || "none"} |\n`;
    o += `\n### ${title}: custom errors\n\n${errs.map((e) => `\`${sig(e)}\``).join(", ")}.\n\n`;
    return o;
  };
  let o = section("MoochVault", vaultAbi, "src/MoochVault.sol") + section("MoochWatcher", watcherAbi, "src/MoochWatcher.sol");
  // the skip reasons, from the vault source
  const src = readFileSync(join(root, "src", "MoochVault.sol"), "utf8");
  const m = src.match(/enum\s+SkipReason\s*\{([\s\S]*?)\}/);
  if (m) {
    const rows = m[1].split("\n").map((l) => l.match(/^\s*(\w+),?\s*(?:\/\/\s*(.*))?$/)).filter(Boolean).map((r) => ({ name: r[1], why: (r[2] || "").trim() }));
    o += `## Every skip reason\n\nThe vault ends every callback it processes in \`Mirrored\` or \`Skipped(reason)\`. The reasons, in the order of the enum in [[src/MoochVault.sol|src/MoochVault.sol]], with the comment the source gives each:\n\n| # | Reason | What the source says |\n|---|---|---|\n${rows.map((r, i) => `| ${i} | \`${r.name}\` | ${r.why.replace(/\|/g, "/")} |`).join("\n")}\n\n`;
  }
  return o;
}

const files = readdirSync(dir).filter((f) => f.endsWith(".md")).sort();
const pages = [];
const index = [];
for (const f of files) {
  const { meta, body: b0 } = parse(f);
  let body = b0;
  if (body.includes("<!-- generated:contract-reference -->")) body = body.replace("<!-- generated:contract-reference -->", await contractReference());
  const slug = f.replace(/^\d+-/, "").replace(/\.md$/, "");
  const headings = [];
  let inFence = false;
  let cur = { heading: meta.title, anchor: "", text: "" };
  const chunks = [];
  for (const line of body.split("\n")) {
    if (line.startsWith("```")) inFence = !inFence;
    const h = !inFence && line.match(/^(##|###)\s+(.*)$/);
    if (h) {
      chunks.push(cur);
      cur = { heading: h[2], anchor: slugify(h[2]), text: "" };
      headings.push({ level: h[1].length, text: h[2], id: slugify(h[2]) });
    } else if (!inFence) cur.text += " " + line.replace(/[`*#|>\[\]]/g, " ").replace(/\(\/?[^)]*\)/g, " ");
  }
  chunks.push(cur);
  const page = {
    slug,
    order: Number(meta.order),
    group: meta.group,
    title: meta.title,
    summary: meta.summary,
    mark: meta.mark || "",
    github: meta.github || "README.md",
    related: (meta.related || "").split(",").map((s) => s.trim()).filter(Boolean),
    headings,
    md: `# ${meta.title}\n\n${meta.summary}\n\n${body.trim()}\n`,
    body,
  };
  pages.push(page);
  for (const c of chunks) if (c.text.trim() || c.anchor === "") index.push({ s: slug, t: meta.title, h: c.heading, a: c.anchor, x: c.text.replace(/\s+/g, " ").trim().slice(0, 600) });
}
pages.sort((a, b) => a.order - b.order);
const out = `// Generated by scripts/gen-docs.mjs from content/docs/*.md. Do not edit.\nexport interface DocHeading { level: number; text: string; id: string }\nexport interface DocPage { slug: string; order: number; group: "guide" | "dev"; title: string; summary: string; mark: string; github: string; related: string[]; headings: DocHeading[]; md: string; body: string }\nexport const DOC_PAGES: DocPage[] = ${JSON.stringify(pages, null, 1)};\n`;
mkdirSync(join(web, "lib", "docs"), { recursive: true });
writeFileSync(join(web, "lib", "docs", "generated.ts"), out);
mkdirSync(join(web, "public", "docs"), { recursive: true });
writeFileSync(join(web, "public", "docs", "search-index.json"), JSON.stringify(index));
console.log(`gen-docs: ${pages.length} pages, ${index.length} search entries`);
