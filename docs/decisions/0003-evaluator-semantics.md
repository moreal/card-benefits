# 0003 — Evaluator semantics (event/state model)

Status: accepted (Phase 4–5)

## Context

ARCHITECTURE.md §21 asks for a deterministic event/state transition system
rather than evaluating each rule independently and summing, because shared
pools, count limits, and stacking couple the rules.

## Decision

The normalised ledger is stepped in canonical order
`(card date-basis instant, transaction id)`; period state (metric values, pool
capacity/remaining, per-rule counts and totals) is opened per calendar month
in the issuer's time zone and closed when the next month begins. For each
purchase, rules are evaluated in declaration order:

1. predicate → `not_matched`
2. metric gate → `spend_requirement_not_met`
3. stacking (`exclusive_first_rewarded`) → `already_rewarded_by_other_rule`
4. count limit → `eligible_transaction_count_exhausted` (position, limit)
5. reward: `raw = min(formula(billed), billed)`; then per-transaction cap;
   then per-rule period cap remaining; then pool remaining. If the result is
   positive it is granted and state is updated; otherwise the trace says why
   (`raw_reward_zero`, `period_cap_exhausted`, `pool_exhausted`).

Conventions that could change money, all deliberate:

- **A reward never exceeds the billed amount** (a ₩3,000 fixed discount on a
  ₩1,000 purchase is ₩1,000).
- **A count slot is consumed only when a positive reward is granted.** A
  transaction denied by an exhausted pool does not use up "월 2회". Within one
  period pools and caps only decrease, so this coincides with pre-selecting the
  first N eligible transactions.
- **`restore_original_period` reversals are applied at normalisation:** the
  reversed purchase is removed before evaluation, as if it never happened.
  This matches statement-time (결제일) computation and the 국민행복 wording
  "횟수 및 한도가 복원". The alternative (stateful undo at the reversal instant,
  which would not re-reward transactions denied in between) is *not*
  implemented; see docs/experiments/0002 for the sensitivity note.
- **`clawback_in_reversal_period` reversals affect money only:** the original
  reward stands in its period; an equal negative amount is booked in the
  reversal's period per rule. Counts, caps and pools are not restored.
- **A reversal's period** is its `occurred_at` when the card's date basis is
  the occurred date, otherwise its `posted_at` if recorded (else `occurred_at`).
- **Spend metrics** treat a reversal inside the purchase's month as net zero
  regardless of policy; across months they require an explicit
  `refund_policy` and otherwise refuse the ledger. `subtract_in_refund_period`
  uses the reversal's `occurred_at` month.
- **Foreign fees** are `rate × billed amount` per matching transaction,
  rounded down; `billed_amount` in the ledger is the amount before such fees.
- **Annual fees**: acquisition mode charges once per started 12-month span of
  the analysis horizon; existing-portfolio mode charges only anniversaries
  that fall inside the horizon (none if no anniversary is supplied).
- ~~**Not evaluated in this engine version** (explicit `unsupported_*` errors,
  never silent): `highest_transaction_amount` / `highest_reward` selection and
  `by_rule_priority` pool allocation. They remain representable so cards can
  be encoded faithfully; adding them is a semantics extension with tests.~~
  *Superseded by decision 0021 (2026-08-21): both are now evaluated via
  month-end settlement; see 0021 for the interplay rules and the remaining
  explicit refusals.*

## Consequences

- Traces are complete: every (transaction, rule) pair in the analysis period
  has an entry, plus period open/close, reversal, clawback, fee, and
  assumption events. `sum(trace reward deltas) == gross rewards` is a tested
  invariant.
- The evaluator is a pure function of (environment, program, ledger); results
  are byte-identical across runs.

## Addendum (Phase 6) — FX and foreign currency

- A ledger transaction may carry only `original_amount` (merchant currency).
  If its currency differs from the card's billing currency, the evaluator
  requires **exactly one** FX quote for that pair in the environment
  (`base` = merchant currency, `quote` = billing currency); it never fetches
  rates, never inverts a quote, and never guesses (`missing_fx_quote`,
  `ambiguous_fx_quote`).
- Conversion: `billed = floor(original_major × rate × 10^minor_digits(billing))`
  (원 미만 절사). The conversion is traced (`fx_applied`) with the rate,
  source, and FX snapshot id; snapshot ids also appear in `meta.fx_snapshot_ids`.
- Rewards, foreign fees, and spend metrics all use the *converted* billed
  amount. Foreign fees remain `rate × billed`, rounded down.
