# card-engine

Haskell engine: typed domain primitives, Surface DSL parser/validator, Core DSL
compiler, deterministic evaluator, comparison, optimizer, and range analysis.

Constraints (see `ARCHITECTURE.md` §4–§6):

- pure evaluation, no network / database / LLM access
- money never silently combines currencies
- unresolved semantics are representable and block "verified" status
- issuer-specific behaviour belongs in card programs, never in engine branches
