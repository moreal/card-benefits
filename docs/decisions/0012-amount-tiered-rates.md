# 0012 — Rates that depend on the transaction amount

Status: accepted (Phase 14, extension D — needed by 신한카드 Point Plan)

## Context

Point Plan's 일상 생활비 적립 pays 0.5% below ₩30,000, 0.7% up to ₩100,000,
1.0% up to ₩300,000, 2.0% up to ₩1,000,000 and 3.0% above — the *whole*
amount earns the bracket's rate (건당 적립률). A flat rate cannot express this.

## Decision

- `percentage_off_by_amount` and `points_rate_by_amount {points, tiers}` take
  a list of `{min_inclusive, max_exclusive, rate}` brackets over the billed
  amount. Brackets are validated like capacity tiers (ascending, contiguous,
  open-ended); amounts below the first bracket earn nothing; each rate is in
  [0, 1].
- Evaluation applies the matching bracket's rate to the full billed amount
  with the rule's rounding, then the usual caps and pools.
- Bracket edges and cap-binding amounts per bracket are candidate breakpoints
  for range analysis (a bracket boundary is a genuine discontinuity: ₩29,999
  earns 149P, ₩30,000 earns 210P).

## Consequences

The Surface DSL now has one reward "family" per formula shape; the compiler
keeps them closed and validated, and no rule needs a runtime formula string.
