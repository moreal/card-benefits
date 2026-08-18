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
web/        TypeScript: web application (a projection of the engine)
extractor/  snapshot tool + LLM-assisted source -> Surface DSL draft pipeline (Python)
fixtures/   source snapshots, card programs, ledgers, scenarios, golden traces
docs/       design decisions and experiment log
```

Dependency direction: `web → api → engine`; `extractor → Surface DSL schema → engine/compiler`.
`engine` never depends on the extractor, web code, or any LLM SDK.

## Development

Requirements: GHC 9.12, cabal 3.14, Node 22, Python 3.11+ (extractor, stdlib only).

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
cd web && npm install && npm run dev
```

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
- experiment log in docs/experiments/

Run it: `cabal run card-api` (port 8080) and `cd web && npm run dev` (port 5173).
