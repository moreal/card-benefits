# card-benefits — Typed Credit Card Benefit Analysis Engine

A production-minded proof of concept that converts credit-card benefit terms
into an executable, typed DSL; evaluates cards against real or hypothetical
spending; compares cards across ranges of spending; and recommends better
payment strategies **without inventing new consumption**.

The design is specified in [`ARCHITECTURE.md`](ARCHITECTURE.md). Read it first.

> The LLM proposes rules. The compiler and verifier decide whether the rules
> are representable. The deterministic engine decides the money.

## Layout

```text
engine/     Haskell: typed DSL, compiler, evaluator, optimizer, analysis (source of truth)
api/        Haskell: thin JSON boundary around the engine
web/        TypeScript + SolidJS 2: web application (a projection of the engine)
extractor/  snapshot tool + LLM-assisted source -> Surface DSL draft pipeline (Python)
fixtures/   source snapshots, card programs, ledgers, scenarios, golden traces
docs/       design decisions and experiment log
```

Dependency direction: `web → api → engine`; `extractor → Surface DSL schema → engine/compiler`.
`engine` never depends on the extractor, web code, or any LLM SDK.

## Development

Requirements: GHC 9.12, cabal 3.14, Node 22 with corepack (the web app pins
Yarn 4 via `packageManager`; run `corepack enable` once), Python 3.11+
(extractor, stdlib only).

```sh
make build         # cabal build all
make test          # engine + api + web + extractor tests
make lint          # -Werror build, formatting, tsc
make format        # fourmolu (if installed) + prettier
```

Individual pieces:

```sh
cabal test card-engine --test-show-details=direct
cabal run card-api                 # http://127.0.0.1:8080/version
cd web && yarn install && yarn dev   # Yarn 4, nodeLinker: pnpm
cd web && yarn lint && yarn test     # tsc + eslint (solid, import-sort) + prettier; vitest
```

The web app is a SolidJS 2 (release candidate) single-page app: `@solidjs/web`
renders it, `@solidjs/router` (hash history) routes it, `@solidjs/vite-plugin`
builds it, and components are tested with `@solidjs/testing-library` under
jsdom. Layout follows the conventions of
[developers.portone.io](https://github.com/portone-io/developers.portone.io):
`src/components`, `src/pages`, `src/state` (stores/contexts), `~/*` imports,
ESLint + Prettier as the style authority.

## Status

Phases 0–14 of ARCHITECTURE.md §42 are implemented (see the git log; each
phase — and each Phase 14 semantic extension — is one commit with passing
tests). Highlights:

- typed Surface/Core DSL, compiler with typed errors, unresolved values and
  path-addressed assumptions (docs/decisions/0001–0002)
- deterministic event/state evaluator with explanation traces (0003)
- verified seed cards 신한카드 국민행복 and Simple Plan with snapshot-hashed
  sources and excerpt-checked provenance (0005), golden scenarios G1–G12
- comparison, scenario DSL, finite optimizer that never invents spend (0006–0007),
  1D/2D break-even range analysis, web UI, and an LLM extractor prototype (0008)
- three structurally different Phase 14 cards (Mr.Life, Point Plan, Air One)
  that drove daily/tiered count limits, time-of-day and weekday predicates,
  points programmes with valuation, and amount-tiered rates (0009–0014)
- card version history (`/cards/:id/versions`) and SQLite run persistence
  (`CARD_DB_PATH`, `/runs`) — decision 0015
- a usage-pattern web page (default route `#/pattern`): adjust monthly
  amounts, purchase counts and behaviour (21시 이후, 주말, 자동납부, SOL페이,
  KB Pay, USD) per spend item and watch the cards re-rank live, with a
  per-item × card benefit matrix (engine trace projection), a one-dimensional
  sensitivity chart, and example patterns seeded from goldens G7/G10 —
  decision 0016, experiment 0011
- four cards across three issuers (신한카드 SOL트래블, 현대카드ZERO
  Edition3 할인형/포인트형, KB YOU Wish up) that drove benefit-level partial
  stacking (`exclusive_with`) and metric-gated fee waivers (`waived_when`),
  goldens G16–G19 — decisions 0018–0020
- month-end settlement (ranked `selection` policies and priority pools),
  honored daily reward-cap periods, and three more cards (처음, Z work
  Edition2, My WE:SH), goldens G20–G25 — decisions 0021–0022
- a two-card portfolio search (`POST /portfolio`) with per-(card, demand
  subset) 실적 ledgers — decision 0023
- metric-tiered reward rates (전월실적 구간별 적립률) and per-period
  transaction-amount caps with partial crossing fills — later generalised
  to daily+monthly cap lists with metric-tiered maxima — driven by 신한
  Hi-Point (발급 중단, still comparable) and KB 굿데이카드, plus 현대 Z
  family Edition2 and KB K-패스 (16 cards, goldens G26–G29) — decisions
  0024–0026
- shareable pattern links (`#/pattern?p=…` carries items, amounts and every
  assumption), a 주유 기준유가 setting feeding the fuel-rate assumptions,
  and 발급 중단 badges in the ranking
- experiment log in docs/experiments/

Run it: `cabal run card-api` (port 8080; set `CARD_DB_PATH=card-benefits.sqlite`
to keep runs across restarts) and `cd web && yarn dev` (port 5173), then open
http://localhost:5173/#/pattern.

## API

| Method | Path | Purpose |
| --- | --- | --- |
| GET | `/health`, `/version` | liveness, engine/DSL versions |
| GET | `/cards`, `/cards/:id` | catalog with verification + source status; card detail with unresolved paths |
| GET | `/cards/:id/versions`, `/cards/:id/versions/:hash` | version history (current + `fixtures/cards/archive`) |
| POST | `/cards/compile` | compile an inline Surface spec (typed errors) |
| GET | `/scenarios`, `/scenarios/:id` | scenario catalog |
| POST | `/evaluate` | one card × one ledger → evaluation with explanation trace |
| POST | `/compare` | several cards × a scenario or ledger |
| POST | `/optimize` | finite plan search over a scenario (never invents spend) |
| POST | `/analyze/range` | 1D/2D break-even analysis |

## Deployment

`web` is a static SPA (hash routing, no server-side rendering) and `api` is a
self-contained binary; they deploy and scale independently.

- **web** — `.github/workflows/deploy-web.yml` builds `web/` and publishes it
  to GitHub Pages on every push to `main`. Because Pages serves static files
  only, the build needs `card-api`'s public origin at build time: set it as
  the `VITE_API_BASE_URL` repository variable (Settings → Secrets and
  variables → Actions → Variables), no `/api` suffix — `card-api` mounts its
  routes at the root, and `web/src/api.ts` only rewrites `/api` locally where
  Vite's dev/preview proxy strips it (`vite.config.ts`). Until that variable
  is set, the deployed page falls back to `/api` on its own origin and every
  API call 404s.
- **api** — `Containerfile` builds `card-api` (GHC 9.12.2, matching
  `ci.yml`'s matrix) into a minimal Debian runtime image with the
  `fixtures/cards`/`fixtures/scenarios` catalog baked in.
  `.github/workflows/deploy-api.yml` builds it and pushes to
  `ghcr.io/moreal/card-benefits` on every push to `main` (tag `latest`) and
  on `v*` tags (semver tag); pull requests build but don't push. Run it with
  `docker run -p 8080:8080 ghcr.io/moreal/card-benefits:latest`; `CARD_DB_PATH`
  defaults to `:memory:` — mount a volume and set it to a file path to keep
  run history across restarts. `card-api` responds with permissive CORS
  headers (no cookie auth to protect) so the Pages-hosted `web` can call it
  cross-origin.
| GET | `/runs`, `/runs/:id` | persisted runs (when a store is configured) |
