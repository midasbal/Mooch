# Mooch web

The Mooch frontend. A static export, no server. Today it holds one page: the foundations preview (palette, type, logo,
motion, header behaviour, network pill, backdrops, state pills, the Enter toy).

Testnet only. The contracts are not audited, they were reviewed internally.

## Run it

Node 22 (see `.nvmrc`). The dependencies are exact versions, pinned in `package.json` and `package-lock.json`.

```bash
npm ci
npm run dev      # development server
npm run build    # lint-copy, next build (static export to out/), lint-output
```

`out/` is the deployable site. Nothing in `web/` needs a key or an environment variable.

## Vercel

Root Directory: `web`. Framework preset: Next.js. Output is the static export, so no serverless functions are created.
Response headers are set in `vercel.json`.

## Guards that run in the build

- `scripts/lint-copy.mjs` (before the build): no em dashes; no gradients in any form; no glow (box-shadow only with zero
  blur, no drop-shadow or text-shadow); no backdrop filters; `blur()` only in `styles/motion.css` and at most 8 px;
  banned words (audited unless "not audited", trustless, guaranteed, secure, instant, partner).
- `scripts/lint-output.mjs` (after the build): the same visual rules, checked on the generated CSS and HTML in `out/`.

## Fonts

Self-hosted from `fonts/`, all SIL OFL 1.1. Licence texts and exact sources are in `public/fonts/`
(`SOURCES.txt`, `*-OFL.txt`).

## Folder names

The repository root `.gitignore` ignores `out/`, `cache/`, `broadcast/`, `keystore/` and `__pycache__/` at any depth, and
`.env.*`, `*.pem`, `*.key`, `*.p12`. Do not give a source folder one of those names.
