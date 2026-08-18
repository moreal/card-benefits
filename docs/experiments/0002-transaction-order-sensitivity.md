# 0002 — Transaction-order sensitivity

- **Hypothesis**: under a chronological count limit and a chronologically
  allocated pool, the *shape and order* of transactions changes the reward
  even when category totals are identical.
- **Scenario**: G1 vs G2 (`fixtures/golden`): three online purchases totalling
  ₩111,000 as 3,000 + 8,000 + 100,000 earn ₩550, while 100,000 + 200,000 +
  50,000 (₩350,000) earn ₩10,000 — and ₩120,000 as 60,000 + 60,000 (G8) earns
  ₩6,000 while 3,000 + 8,000 + 109,000 would earn ₩550.
- **Engine version**: 0.1.0, core semantics 1.
- **Result**: confirmed; the trace explains each denied transaction as
  `eligible_transaction_count_exhausted` with its position.
- **Surprise**: a property test ("input order of ledger events does not
  matter") initially *failed* — not because money changed, but because the
  scenario hash was computed over the raw ledger JSON and the
  `transaction_removed_by_reversal` trace followed reversal input order. Both
  now use the canonical ledger order (`canonicalLedger`). Lesson: "byte-for-
  byte deterministic" has to be defined over the *canonical* input, and every
  list in the output needs an explicit ordering key.
- **Decision**: range/break-even analysis (Phase 11) must carry a transaction
  shape assumption or produce best/worst intervals (ARCHITECTURE.md §33–34);
  category totals alone are not an input to the evaluator.
