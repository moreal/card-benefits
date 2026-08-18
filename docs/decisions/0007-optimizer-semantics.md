# 0007 — Finite optimizer semantics

Status: accepted (Phase 10)

## Context

ARCHITECTURE.md §30–§31: optimise a constrained scenario with a finite exact
search first; never create reward-seeking consumption (§4.1); make the
secondary objective explicit.

## Decision

- Decision variables are exactly the declared flexibilities: payment
  alternative (from the supplied list), batch count (current, or any count in
  [min, max] when allowed), purchase date (start / middle / end of the declared
  window), card (any owned card when `card_assignment.allowed`, else the fixed
  or primary card).
- Each candidate plan is generated into one ledger per owned card; every card
  is evaluated on its own ledger (so its previous-month metric counts only what
  it was charged) and charged its own ownership costs; the objective is the sum
  of net values across the portfolio.
- Primary objective: maximise total net value. Secondary: minimise the number
  of deviations from the baseline (card switches, batch changes, date shifts,
  alternative changes). Remaining ties break on the plan's canonical order.
- Demand conservation is re-checked on the generated ledgers, not assumed: a
  plan fulfils exactly the baseline demand items (same demands, same
  occurrences) and each demand's total equals the declared amount of the
  chosen alternative. `optional_up_to` demand is never spent.
- The search space is bounded (`max_plans`, default 5,000); exceeding it is
  an explicit `search_space_too_large` error rather than truncation. Pruning
  (Phase B) is future work.

## Consequences

- G9 (batching) and G10 (tier edge / optional demand) are golden files; a
  dominance property and a conservation property run over random variations
  of the motivating scenario.
- On the motivating fixture with 국민행복 alone the optimizer batches Coupang
  into two orders (+₩3,000/month, 18 plans); with both cards owned it also
  moves Claude to Simple Plan (+₩5,400/month) — the recommendation text is
  generated from plan diffs, not free text.
