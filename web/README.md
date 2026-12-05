# Mooch web

The Mooch frontend. A static export, no server. Two routes:

- `/` the landing page: hero, Built on ticker, the short version (the manual way, and a process list that completes as you scroll), one recorded trade (pinned, scroll-driven), what it does not do, Enter, footer. The header never hides: a full pill at the top, a compact pill (logo and Open App) after about 80 px of scroll.
- `/app` the app (stages 1 to 3 of the app plan): Overview (`/app/`), Activity (`/app/feed/`), Positions (`/app/positions/`), Vault (`/app/vault/`), Watcher (`/app/watcher/`), Leader (`/app/leader/`), Setup (`/app/setup/`), Deployments (`/app/deployments/`) and the guide "Try it yourself" (`/app/start/`). Everything is read live from public RPCs; a browser wallet is optional and loaded on demand. `noindex`.
- `/preview/app-states` every state of the app's shared components, from made-up data (`noindex`).
- `/preview` the foundations preview, kept as a reference (palette, type, logo, motion, header, backdrops, state pills). It has its own layout, fonts, stylesheet and control panel, is `noindex` and is disallowed in `public/robots.txt`.

Testnet only. The contracts are not audited, they were reviewed internally.

## Run it

Node 22 (see `.nvmrc`). The dependencies are exact versions, pinned in `package.json` and `package-lock.json`.

```bash
npm ci
npm run dev      # development server
npm run build    # lint-copy, next build (static export to out/), lint-output, check-facts, guard-landing-deps, measure-bundle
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
- `scripts/check-facts.mjs` (after the build): every needle in `lib/facts.ts`, `lib/deployments.ts`, `lib/registry.ts` and
  `lib/appfacts.ts` must appear in the repository file it cites (`../README.md`, `../docs/evidence/...`; skipped with a warning if those files are not on
  disk), every README anchor used in a link must be a real heading, and every 0x address, hash, block number, decimal
  amount, "N of M" figure and "N second(s)" phrase in the built HTML must come from those files (the states gallery, which shows
  made-up amounts on purpose, is exempt from the figure checks only). For the app it also checks: every file in `../src` has the
  hash recorded in `lib/abi/header.ts` (a changed contract fails the build until `gen-abi` is run again); the generated
  `SkipReason` lists equal the enums in `../src`; every reason has a plain-language entry in `lib/reasons.ts` and none is extra; the
  creation sizes in the header equal the recorded ones (26,580 and 9,791 bytes); every function and event name the app code mentions
  exists in a generated ABI; each constant copied from the contracts (`lib/appfacts.ts`) matches the number on its source line; viem's
  chain ids and the first RPC of each chain agree with `lib/deployments.ts`; every custom error in either ABI has a plain sentence in
  `lib/app/errors.ts` and none is extra; the guide's figures, the faucet addresses and the test pair's addresses and hashes are found in
  `docs/evidence/` (`START-guide-sources.md`, `TEST-PAIR-record.md`, `DEPLOY-record.md`).
- `scripts/check-links.mjs` (on demand, not in the build): requests every external link in `out/` and checks the landing's
  anchors. Run `node scripts/check-links.mjs --skip=github.com` while the repository is private, and without `--skip` once it
  is public. `--list` prints the links without requests.
- `scripts/guard-landing-deps.mjs` (after the build): the landing's scripts must contain none of the markers of the wallet stack or of
  a chain client (`wallet_switchEthereumChain`, `wallet_addEthereumChain`, `eip6963:announceProvider`, `eth_call`, `eth_getLogs`, ...), and the
  `/app` first load must contain the read client (so the markers are known to work) and no wallet marker (the wallet stack is a lazy chunk).
- `scripts/measure-bundle.mjs` (last): first-load JavaScript per page, gzip, with a budget per route: 155 KB for `/`, 285 KB for `/app/` and
  290 to 300 KB for the other app pages (see Bundle budget below). It also reports the lazy wallet chunk against its own 90 KB budget. A route over its budget fails the build. Scripts marked `noModule` (legacy browser polyfills) are not
  counted: a browser that supports modules never fetches them.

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

## App budget

`/app/` first-load JavaScript is budgeted at 285 KB gzip (measured 281.8 KB). It was set from the Stage 0 spike of 2026-12-05, built with
the pinned packages: the framework alone 134.5 KB; plus a viem public client, TanStack Query and the vault and watcher ABIs 245.1 KB. The
shell and the Overview add the rest. The other app pages are budgeted as what a visitor who lands on them directly downloads (the shell plus
the page): Activity 280.1 KB (budget 290), Positions 284.8 (295), Deployments 290.3 and Vault 289.8 and Watcher 289.9 (300 each), the guide
272.2 (285). **Lazy chunks, not in those figures:** the wallet engine (`@wagmi/core` with EIP-6963 discovery) is 11.2 KB gzip, fetched when
someone presses Connect or, after the page is idle, when a wallet was connected before (budget 90 KB); the connect dialog, the account
menu, the confirm dialog, the toast and the nomination banners are their own chunks too. The Stage 0 spike measured the whole `wagmi` stack at
+14.7 KB; the app uses `@wagmi/core` alone, so `wagmi` and `@wagmi/connectors` were removed from `package.json`.
The landing is unchanged: its code and shared modules were not touched (`components/site/Header.tsx` keeps its own copy of the
compact-pill rule, and the app's registry and facts are in `lib/registry.ts` and `lib/appfacts.ts`, not in the files the landing imports). It
measures 151.2 KB, against 150.6 KB for the same sources built before the app existed; the 0.6 KB is the bundler splitting the modules the
landing and the app share (Logo, Highlight, CopyButton) into their own chunks. The only landing change since is one link chip in the FAQ.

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
components/     Logo, CopyButton, LanesFigure (shared); site/ (the landing); preview/ (the preview only);
                ui/ (the app's shared pieces: state pill, kit, chips, live numbers, popover); app/ (the shell, Overview, gallery)
lib/            facts.ts and deployments.ts (every figure, hash, block number, address, with its source), copy.ts,
                rings.ts (Enter geometry), anim.ts (small tween and spring helpers), preview/ (preview only);
                the app's: registry.ts and appfacts.ts (kept out of facts.ts and deployments.ts so the landing's bundle does not
                carry them), measured.ts (what the public endpoints were measured to do), reasons.ts (plain wording for every
                SkipReason), abi/ (generated), app/ (clients, reads, history, hooks; the only code that imports viem or TanStack)
styles/         tokens.css, base.css, motion.css (shared); preview.css (preview only, scoped under .preview-root)
scripts/        lint-copy, lint-output, check-facts, guard-landing-deps, measure-bundle, gen-abi, check-links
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

## The app

Static export, no server, no wallet yet. State is in the query string (`?vault=0x...`), because a static export cannot render unknown paths.

- **Reads** go straight from the browser to public RPCs (`lib/measured.ts` lists them, with the limits measured on 2026-12-05): Base Sepolia
  and Unichain Sepolia have a second public endpoint as a fallback; Lasna has one. Base and Unichain reads batch into Multicall3, Lasna reads go
  out as one batched JSON-RPC request (it has no Multicall3). History (the last trade, and the bases of a vault that is not the demo) comes from
  Blockscout, never polled, with a budget of 10 requests per page view and a rate-limit path that reads `x-ratelimit-reset`.
- **Polling** (`lib/app/poll.ts`): Base every 4 s, Lasna every 6 s, Unichain every 8 s, only while the tab is visible, at once when it becomes
  visible again, doubling after a failure (4, 8, 16, capped at 30 s).
- **Pairs** (`lib/app/pairs.ts`): the demo pair by default. `?vault=0x...` opens another vault, but only after the vault and the watcher it
  names are read and each points at the other; otherwise the page says which check failed. Opened vaults are remembered in `localStorage`
  (`mooch.pairs.v1`, addresses only).
- **Every state is designed**, and the gallery at `/preview/app-states` shows them from the same components and the same attention function the
  Overview uses: loading, one chain failing, one endpoint failing with the fallback answering, every RPC down, a failed explorer, a rate-limited
  explorer, a changed number, stale reads, the vault frozen or exit-only, owners that differ, debts, a paused, retired or mis-bound watcher, a reserve
  below the low or critical mark, ETH below the warning, an address that is not a vault, a vault whose watcher does not point back, an empty
  vault, and a vault whose configuration cannot be read.
- **Activity** (`lib/app/events.ts`): the vault's events from Blockscout history (never polled, a budget of 10 requests a visit) and a live tail of
  `eth_getLogs` in slices the endpoints accept (Base 150 blocks every 3 s, Lasna 25,000 every 5 s, only while visible); the watcher's events read
  back to its creation block in windows; the leader's own transaction on Unichain for its block time. Events are joined by the leader's transaction
  hash into one row per trade. Tabs: Trades, Warnings and health, Changes by the owner. A trade that arrives while the tab is visible plays the loop
  figure over 2.4 s (order, not timing); more than three at once are counted ("4 trades arrived"). A swap with no vault event after 60 s says so.
- **Positions**: the vault's own accounting against its real balances and the leader's, and each pool's price from the PoolManager's storage.
- **Deployments**: every address and creation transaction, the code proof (the deployed code with its immutables zeroed, hashed and compared with
  `lib/abi/header.ts`), the README's bytecode commands, and a read-only port of the parts of `check()` a browser can read.
- **Wallet and the first writes**: `lib/wallet/store.ts` (in the first load, knows nothing of wallets), `lib/wallet/engine.ts` (lazy). Injected wallets
  only, found by EIP-6963; reconnect without a prompt; switching chains asks the wallet to add Lasna if it does not know it. Roles: owner, nominated
  owner, anyone. Each owner action is data (`lib/app/actions.ts`) and goes through one pipeline (`lib/app/write.ts`): gate (connected, right chain, right
  role), simulate with `eth_call`, show the decoded outcome, confirm in a native dialog (a checkbox or a typed word for the dangerous ones), sign, five
  stages in a toast (signed, sent, included, read back, confirmed), then the value read back at the receipt's block (the wallet's provider first, then the
  app's RPC, retrying up to 10 s) and the fee from the sender's balance change. A mined revert is replayed at the block before to decode it. Actions
  in this release: freeze or resume, exit-only, cover a debt (either contract), accept ownership (either contract). **A dry run needs no wallet**: it is an
  `eth_call` as the account that would be allowed, labelled "Simulated as the owner (0x...). Nothing sent."
- **Owner actions, complete (Stage 4)**, each one data in `lib/app/actions.ts` and `lib/app/actions-owner.ts`, each through the same pipeline, each with a dry run
  that needs no wallet. Vault: freeze or resume, exit-only, limits (all twelve fields, every bound of `_setLimits` checked in the form in the contract's words,
  `lib/app/validate.ts`), the two bands, resume buys, the ETH warning, add or remove a base, follow or stop following a token (the pool is read first, and a pool
  that does not exist is caught before anything is signed), withdraw, reset the tracked leader position, fund by a plain ETH or token transfer to the fixed address,
  offer, cancel and accept ownership. Watcher: pause, unpause, retire (permanent), the reserve marks, withdraw or top up the reserve (with a runway preview
  beside the gauge), add or remove a watched token, bind to a vault (shown only on a watcher that has none), cover a debt, ownership. **The danger ranking:** plain
  for the bands, marks, resuming buys, unpausing, a debt, cancelling an offer; a checkbox for the limits, exit-only, withdrawing, funding, adding a base, a token or a pool,
  accepting ownership; a typed word for freezing, pausing, retiring, withdrawing the reserve, offering ownership, resetting the leader position, removing a base or a
  token, and binding the watcher. A form refuses a bad value where it is typed; the simulation is still the last word, and a revert is decoded in the confirmation.
- **Leader (Stage 5)**: the leader's own ERC-20 transfers of the followed tokens on Unichain (explorer history, plus a live tail of `eth_getLogs` in 900-block slices),
  grouped by transaction and classified from the transfers themselves (one token out and a different one in, both against the PoolManager, is a swap the watcher
  follows; anything else is shown as not followable, with the reason). Each swap is joined by hash to the watcher's and the vault's events and sits on a timeline: a
  dashed ring while waiting for Reactive, "Reached Reactive", then a filled circle (followed) or a triangle (skipped, with the reason), or after 60 seconds a square, "No
  vault event", with the reasons the README gives and the ones that apply to this pair right now (a pause, a debt on either side, a reserve under its critical mark). A swap
  made before the pair existed says so instead of looking missed. The app never says "missed": a missed delivery and a swap that was never eligible look the same.

### Generating the ABIs

`lib/abi/*` is generated and committed. Build the contracts in a clean scratch copy (`foundry.toml`, `src/` and `lib/` only, **no `.env`**, and
no `git` on the path if the environment forbids it), then:

```bash
ABI_SRC=/path/to/scratch/out node scripts/gen-abi.mjs
```

It writes `vault.ts`, `watcher.ts`, `skipReasons.ts` (parsed from the Solidity enums, which an ABI only has as `uint8`), `small.ts` (ERC-20,
`debt(address)`, `extsload`) and `header.ts` (solc version, sha256 of every file in `src/`, creation and runtime keccak256 and sizes).
On 2026-12-05 the creation bytecode of this build was compared with the input of the two deployment transactions: each begins with it,
byte for byte (26,580 + 640 and 9,791 + 320 bytes).

### Packages the app added (exact versions, all MIT)

`viem` 2.58.8, `wagmi` 3.7.11, `@wagmi/core` 3.6.9, `@tanstack/react-query` 5.108.4, each at least a week old. (`wagmi` 3.7.11 and `@wagmi/connectors` 8.2.4 were pinned for the Stage 0 spike and removed: only `@wagmi/core` is used.) Their
dependencies, from the lockfile: `ox` 0.14.67, `abitype` 1.2.3, `@noble/curves` 1.9.1, `@noble/hashes` 1.8.0, `@scure/bip32` 1.7.0,
`@scure/bip39` 1.6.0, `isows` 1.0.7, `ws` 8.21.0, `mipd` 0.0.7, `zustand` 5.0.0, `eventemitter3` 5.0.1, `use-sync-external-store` 1.4.0,
`@tanstack/query-core` 5.108.4, all MIT. No wallet SDK is installed: wallets come from the browser (EIP-6963). The whole
tree is 82 packages: 63 MIT, 7 Apache-2.0, 3 MPL-2.0 (lightningcss, a build tool), 2 ISC, 2 LGPL-3.0-or-later (sharp's prebuilt libvips,
an image tool that Next ships and this site does not use for images), 1 Apache-2.0 AND LGPL-3.0-or-later AND MIT (sharp's wasm build),
1 each of BSD-3-Clause, 0BSD, CC-BY-4.0 (caniuse-lite, data) and BlueOak-1.0.0 (graceful-fs). Every package the app added, and every dependency of those, is MIT.

### How the app was tested without touching a real chain

Browser tests (headless Chromium, in the notes under `script/app-tests/`) run against the real public RPCs, read-only, with route mocks for failures.
The write pipeline is tested against **local anvil forks** of Base Sepolia and Reactive Lasna with a mock EIP-6963 wallet whose transactions an impersonated
account signs, so no real chain and no key is involved. A Lasna fork needs one `anvil_mine 1` before it answers calls (the chain's blocks lack a field anvil
wants). The live arrival of a trade is tested by editing the tail's `eth_getLogs` answers to carry made-up events, because the demo leader trades only when its
script is run.

### Corrections after the first live tests (2026-12-05)

- **Error 4100.** When a wallet answers "The requested method and/or account has not been authorized by the user", the confirm dialog says the wallet has not authorized
  this account for this site, sends nothing, and offers **Reconnect your wallet**, which disconnects and asks for the accounts again (`eth_requestAccounts`).
- **Fee paid.** On Base Sepolia the fee was shown as 0 ETH on every action: the sender's balance read at the receipt's block and at the block before it came back equal,
  a stale or not-yet-sealed read of a chain whose blocks are 0.2 s apart. The fee now comes from the receipt (`gasUsed x effectiveGasPrice + l1Fee`), which cannot go
  stale; on two real Base Sepolia transactions it equals the sender's balance change to the wei. A balance change larger than that is preferred (it would hold a fee the
  receipt does not list), a change of 0 beside a priced receipt is ignored, and on Lasna, whose receipts report a gas price of 0, the balance change is still the source.
- **Highlight.** The accent highlight's ink copy was a second text node, hidden with `aria-hidden`, which still copied twice. It is now a CSS pseudo-element drawn from
  `data-t`: not text, so it is never read, selected, copied, or found. The rendered pixels are byte-identical (checked on every highlight of the landing and the app).

### The setup wizard (Stage 6) and hardening (Stage 7), 2026-12-05

- **`/app/setup/`** deploys a watcher on Reactive Lasna and a vault on Base Sepolia from the browser, in seven steps: the market (leader is a plain account, four tokens read,
  decimals match, the pool is initialized), the watcher, the vault, the token, the permanent bind (typed), warnings and funding, then switching mirroring on. Each step
  goes through the same pipeline as the owner actions (simulate, decoded result, confirmation, sign, five-stage toast, read-back). A contract creation is an `ActionDef`
  of kind `create`; the new address comes from the receipt. Nothing is "done" because a note says so: every step is read from the two contracts (`lib/app/setup.ts`
  `readStatus`), so a refresh resumes where the chain says you are, and "Resume by address" takes a watcher and a vault. The only thing kept in the browser is a
  `localStorage` note of the addresses chosen (`mooch-setup-v1`).
- **The code proof.** The creation bytecode of both contracts is generated by `scripts/gen-abi.mjs` into `lib/creation/` and loaded only by this page (not part of any other
  first load). Before a deploy button turns on, the browser reads the demo vault's and watcher's deployment transactions and checks that each input starts with the shipped
  bytecode. The page prints the keccak256 of each and the commands that reproduce them. It is not an audit and says so.
- **Not in this version:** creating or seeding a pool, leader coverage (it needs about 1,800 log queries; run `tools/leader_coverage.py`), minting tokens, mainnet, the price
  bands (editable on the Vault page after deployment), editing the limits in the wizard (the README defaults are used and are editable on the Vault page).
- **Relayed transactions.** A smart-account wallet (EIP-7702) has its call carried by a relayer, so the transaction on chain is from another address to the wallet's
  delegation contract, and the wallet's own balance does not move. The toast's hash is right (it is the transaction that carried the call: the test vault's
  `ExitOnlyChanged` events are in exactly those two transactions); the fee line now says it was not taken from the wallet's balance.
- **Content-Security-Policy for `/app`** (`vercel.json`): scripts and styles from the site and inline (Next's inline scripts need it), connections only to the three RPCs and
  the two Blockscout hosts, no frames, no objects. Checked in a browser on seven app pages with real data: no violations. A wallet extension is not affected (it is not a page request).
- **Not done in Stage 7** (out of time): the 4x CPU trace of every page, an app open-graph image, a separate docs page. The app's pages and the guide stand in for it.

### The docs (`/docs/`), 2026-12-05

- Fifteen pages in two groups (Guide, Developers), one route each, in the same static export. The sources are `content/docs/*.md`, drawn from the repository README and `docs/evidence/`;
  `scripts/gen-docs.mjs` (run first by the build) turns them into `lib/docs/generated.ts` and the static search index `public/docs/search-index.json`. "Copy Markdown" copies the page's own source.
  The contract reference is generated from the compiled ABI and the `SkipReason` enum in `src/MoochVault.sol`.
- The guards: `lint-copy` scans `content/` too; `check-facts` has a docs mode (every address, hash and figure on a docs page must appear in the README, the evidence records or the
  web facts); `check-docs-links` checks every internal link and anchor on the built site. The docs pages' first load is 142.6 KB gzip (budget 150).
- The plan is `/root/mooch-notes/DOCS-plan.md`. A Docs link is in the landing header and footer and in the app's navigation and footer.
