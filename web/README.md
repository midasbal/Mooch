# Mooch web

The Mooch frontend. A static export, no server. Two routes:

- `/` the landing page: hero, Built on ticker, the short version (the manual way, and a process list that completes as you scroll), one recorded trade (pinned, scroll-driven), what it does not do, Enter, footer. The header never hides: a full pill at the top, a compact pill (logo and Open App) after about 80 px of scroll.
- `/app` a placeholder in the in-app page-header style. The app is not built yet; every Open App button points here.
- `/preview` the foundations preview, kept as a reference (palette, type, logo, motion, header, backdrops, state pills). It has its own layout, fonts, stylesheet and control panel, is `noindex` and is disallowed in `public/robots.txt`.

Testnet only. The contracts are not audited, they were reviewed internally.

## Run it

Node 22 (see `.nvmrc`). The dependencies are exact versions, pinned in `package.json` and `package-lock.json`.

```bash
npm ci
npm run dev      # development server
npm run build    # lint-copy, next build (static export to out/), lint-output, check-facts, measure-bundle
```

`out/` is the deployable site. Nothing in `web/` needs a key or an environment variable.

## Vercel

Root Directory: `web`. Framework preset: Next.js. Output is the static export, so no serverless functions are created.
Response headers are set in `vercel.json` (no CSP yet).

## Guards that run in the build

- `scripts/lint-copy.mjs` (before the build): no em dashes; no gradients in any form (functions, utilities, colour stops,
  `<linearGradient>` and `<radialGradient>` elements); no glow (box-shadow only with zero blur, no drop-shadow or
  text-shadow); no backdrop filters; `blur()` only in `styles/motion.css` and at most 8 px; banned words (audited unless
  "not audited", trustless, guaranteed, secure, instant, partner) and phrases ("same price as", "never miss",
  "set and forget", "fully automatic"); the accent highlight (`components/Highlight.tsx`) at most once per heading, only inside
  a heading, at most four words, and never in the hero (which keeps its underline).
- `scripts/lint-output.mjs` (after the build): the same visual rules on the generated CSS and HTML in `out/`.
- `scripts/check-facts.mjs` (after the build): every needle in `lib/facts.ts` and `lib/deployments.ts` must appear in the
  repository file it cites (`../README.md`, `../docs/evidence/...`; skipped with a warning if those files are not on
  disk), every README anchor used in a link must be a real heading, and every 0x address, hash, block number, decimal
  amount, "N of M" figure and "N second(s)" phrase in the built HTML must come from those two files.
- `scripts/check-links.mjs` (on demand, not in the build): requests every external link in `out/` and checks the landing's
  anchors. Run `node scripts/check-links.mjs --skip=github.com` while the repository is private, and without `--skip` once it
  is public. `--list` prints the links without requests.
- `scripts/measure-bundle.mjs` (after the build): first-load JavaScript per page, gzip, warns over 155 KB for `/` (see Bundle budget below). Scripts
  marked `noModule` (legacy browser polyfills) are not counted: a browser that supports modules never fetches them.

## The accent rule

Signal orange (`#FF6A2B`) appears only as: the primary action (Open App), the hero underline, one highlight per heading
(`components/Highlight.tsx`), the follower (the second o of the logo, and the follower rings in Enter), and the footer
block, the page's one large brand area. Nothing else. On the footer block there is no orange-on-orange: text and the
button are ink (button text bone), the focus ring is ink. Status colours are never the accent.

## Bundle budget

The landing's first-load JavaScript budget is 155 KB gzip (it was 150 KB). It was raised in December 2026 for the back-to-top button
and the hero reveal rework (back-to-top and hero loading, December 2026): the button is about 0.5 KB and the hero now carries a
blurred copy of each headline line so that its reveal can run on the compositor. Copy and features were not trimmed to stay under
150 KB. The reveal's measured effect is in the hero performance notes below.

## Hero reveal performance

The headline's blur, fade and rise (1,200 ms a line, 160 ms between lines, `--reveal-scale`) runs on opacity and transform only.
In a Chromium trace of a cold load at 4x CPU, any animation that included `filter` or `stroke-dashoffset` stayed on the main
thread, which is busy hydrating the page for the first 1 to 1.5 s, and about 55 to 65 frames were dropped. Now each line is its own
element with a static, blurred, aria-hidden copy that cross-fades to the sharp text, and the underline is uncovered by a
transform, so the reveal keeps its frame rate while the page hydrates. Do not put `filter` or `stroke-dashoffset` back into a
hero animation. The font was checked and is not the cause: it is preloaded and ready before the first paint.

## Where things are

```
app/            routes: layout.tsx (decided fonts, tokens, metadata), page.tsx (landing), preview/ (its own layout)
components/     Logo, CopyButton, LanesFigure (shared); site/ (the landing); preview/ (the preview only)
lib/            facts.ts and deployments.ts (every figure, hash, block number, address, with its source), copy.ts,
                rings.ts (Enter geometry), anim.ts (small tween and spring helpers), preview/ (preview only)
styles/         tokens.css, base.css, motion.css (shared); preview.css (preview only, scoped under .preview-root)
scripts/        lint-copy, lint-output, check-facts, measure-bundle
```

Every figure on the landing comes from `lib/facts.ts`. To change one: edit it there, with its source and check date, then
build. The build fails if the page and the repository disagree.

## Motion

- Hero and page headers reveal over 1,200 ms a line, 160 ms between lines (`styles/motion.css`). Every duration and delay is
  multiplied by `--reveal-scale` (default 1, in `styles/tokens.css`). Set it to 1.5 to slow everything down by half.
- Beat 2 ("One recorded trade") is pinned only where the window is at least 900 x 700 px and motion is allowed
  (`Beat2Scroll.tsx`). Otherwise, with no script, or under reduced motion, it is an ordinary stacked section.
- The FAQ is native `<details name="faq">`: no script for opening and closing, one row open at a time, the first open. The
  height animates where the browser supports `::details-content` and `interpolate-size`. `FaqEnhance.tsx` adds deep links
  (`#faq-<slug>`) and the arrow, Home and End keys.
- The footer wordmark (logo c, ink, follower bone) settles as the footer scrolls in and reverses on the way back. Its motion is
  a separate chunk (`WordmarkMotion.tsx`), loaded near the viewport and never under reduced motion. To compare the ink-outline
  follower, add the `outline` class to the wordmark wrapper in `Footer.tsx`.
- The Enter rings are a separate chunk that loads when the section is within 800 px of the screen and never under reduced
  motion, where the server-rendered still frame stays.
- No animation library is loaded on the landing. `motion` is used by `/preview` only.
- The Built on ticker pauses on hover and on focus (its Pause button), and is one static wrapped row under reduced motion.
- Logo variant (c) rests in line at sizes under 64 px so it reads "Mooch"; the drop, the 120 ms lag and the tether show only in motion.

## Built on logos

`public/brands/` holds four unmodified official files (the brand's own white variant for dark backgrounds), with the exact
URL, size, hash and the rules read for each in `public/brands/SOURCES.txt`. They are shown by height only, never stretched or
recoloured, and never taken from third-party logo sites. None contains a gradient. `lint-copy` still rejects gradient
elements in SVGs everywhere, including this folder. Read each brand's guide before launch: the Uniswap and Base PDFs could not
be read when the files were added.

`components/NetworkPill.tsx` (Testnet active, Mainnet greyed with "Mainnet is planned") is kept for the app. It is not on the landing.

## Fonts

Self-hosted from `fonts/`, all SIL OFL 1.1. Licence texts and exact sources are in `public/fonts/`
(`SOURCES.txt`, `*-OFL.txt`). The landing loads Schibsted Grotesk, Geist Mono and Instrument Serif. The rest load only on
`/preview`.

## Folder names

The repository root `.gitignore` ignores `out/`, `cache/`, `broadcast/`, `keystore/` and `__pycache__/` at any depth, and
`.env.*`, `*.pem`, `*.key`, `*.p12`. Do not give a source folder one of those names.
