# 0006 — Spend Scenario DSL and baseline ledger generation

Status: accepted (Phase 9)

## Context

ARCHITECTURE.md §18–§19 require card terms and user behaviour to stay separate,
with demand semantics and declared flexibility modelled explicitly so the
optimizer can never invent consumption (§4.1).

## Decision

- A scenario lists demands (`fixed_demands`, `flexible_demands`) over a horizon
  (`start_month`, `months`). Both kinds share one internal type; a fixed demand
  simply has no batching flexibility.
- Demand amounts are `required_exact` (a bare `{KRW: n}`), `required_range`
  (baseline = lower bound), or `optional_up_to` (never spent by the engine or the
  optimizer). Payment alternatives are an explicit list; the baseline uses the
  one marked `default` (else the first).
- Flexibility is declared per demand: `batching {allowed, current_batches,
  min_batches, max_batches}`, `date_window {days}`, `card_assignment {allowed}`.
  Anything not declared is immutable. The current behaviour is always a legal
  plan; other batch counts are legal only inside [min, max] when allowed.
- A `Plan` fixes every choice (alternative, batch count, day shift, card).
  `generateLedger scenario plan` is pure and deterministic: purchases at 12:00
  KST on `day_of_month` (+ shift, clamped to the month), batches split the
  amount evenly (remainder on the first batches) and spread evenly across the
  window, posted dates lag by `posting_lag_days` (default 2), ids are
  `<demand>-<YYYY>-<MM>-<k>`. Demand is conserved by construction and checked
  by `demandTotals` in tests.
- `warmup_months` (default 1) generates the months before the horizon so that
  the first analysed month's previous-month metric comes from realistic
  spending rather than a hand-typed override; warm-up transactions are outside
  the analysis period (skipped for rewards, used for metrics).
- The scenario carries the evaluation environment (FX quotes, fee mode,
  anniversary, prior metric overrides). Comparison over a scenario is
  comparison over its baseline ledger; a demand's fixed `card` matters only to
  the optimizer.

## Consequences

- The motivating fixture (`fixtures/scenarios/motivating-ai-household.yaml`)
  reproduces the §45 use case; G7 records the hand-verified baseline
  (국민행복 ₩11,500/month vs Simple Plan ₩11,648/month; net ₩99,768 vs ₩83,544
  over 12 months in acquisition mode) and shows the winner flipping when ChatGPT
  is paid in USD (foreign fees double, Simple Plan's 2% wins).
- The API can compare cards on catalog scenarios with `plan_overrides`.
