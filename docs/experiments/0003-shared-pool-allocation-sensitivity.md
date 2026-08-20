# 0003 — Shared-pool allocation sensitivity

- **Hypothesis**: when several rules draw from one monthly pool, the
  allocation order changes *which* rule gets paid but, for a fixed basket,
  rarely the total — unless the rules have different per-transaction caps.
- **Scenario**: G4 (`fixtures/golden/G4-shared-pool.json`), pool ₩20,000,
  claims in date order: OTT 5,000 (03-01), hospital 5,000, online 5,000,
  education 5,000, meal delivery 5,000 (03-05), membership 3,000 (03-06).
- **Engine version**: 0.1.0, core semantics 1.
- **Result**: chronology grants the first four claims (₩20,000). If the
  membership purchase had been made on 03-01 instead of 03-06, the pool would
  have paid 3,000 + 5,000 + 5,000 + 5,000 = ₩18,000 and left ₩2,000 that no
  remaining claim can use in full — the total *does* change with order when
  claim sizes differ.
- **Surprise**: the source resolves the order for 국민행복 ("서비스 영역별
  ... 거래 순서대로"), so no assumption was needed; but a card whose terms are
  silent would need `allocation: {unresolved: ...}` and could not be verified.
  The compiler's `ambiguous_pool_allocation` error fires exactly when this
  matters (more than one consumer).
- **Decision**: keep allocation explicit and per-pool. `by_rule_priority`
  stays representable but unevaluated until a real card needs it (explicit
  `unsupported_allocation_policy` at evaluation time).
  *Update 2026-08-21: decision 0021 makes `by_rule_priority` evaluable via
  month-end settlement (G22 pins the semantics).*
