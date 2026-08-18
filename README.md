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
extractor/  LLM-assisted source -> Surface DSL pipeline (Phase 13; not yet present)
fixtures/   source snapshots, card programs, ledgers, scenarios, golden traces
docs/       design decisions and experiment log
```

Dependency direction: `web → api → engine`; `extractor → Surface DSL schema → engine/compiler`.
`engine` never depends on the extractor, web code, or any LLM SDK.

## Development

Requirements: GHC 9.12, cabal 3.14, Node 22.

```sh
make build         # cabal build all
make test          # engine + api + web tests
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

Implementation follows the phases in ARCHITECTURE.md §42. See the git log for
the current phase; each phase ends with passing tests and a coherent commit.
