# 0021 — Month-end settlement: ranked selection and priority pool allocation

- Status: accepted
- Date: 2026-08-21
- Extends: 0002 (compiler defaults), 0003 (evaluator semantics), 0009 (count
  limits), 0018 (exclusive_with)
- Supersedes: the "representable but unsupported" carve-out for
  `highest_transaction_amount` / `highest_reward` selection and
  `by_rule_priority` allocation in 0003 and experiment 0003.

## Context

Korean issuers describe two clause families the chronological evaluator could
not honestly evaluate:

- **Ranked selection** — "월 N회 적립/할인" where the issuer settles at month
  end and picks the *best* eligible transactions (largest amount, or largest
  computed benefit), not the first N. Point Plan's 주말 외식비 clause states
  월 2회/5회 but not which transactions are selected; until now the fixture's
  `unresolved` selection could only offer `chronological` as a candidate.
- **Priority pool allocation** — a shared 통합할인한도 consumed not in
  transaction order but by service priority at settlement.

Both were representable in the surface DSL and refused at evaluation time
(`unsupported_selection_policy`, `unsupported_allocation_policy`). This
decision makes them evaluable with explicit, documented semantics.

## Decision: two settlement moments

A benefit rule is **settled at close** ("deferred") iff

- any of its count limits has `selection: highest_transaction_amount` or
  `selection: highest_reward`, **or**
- the pool it consumes has `allocation: {by_rule_priority: [...]}`.

Every other rule is **real-time** and behaves exactly as before (0003, 0009).

### Transaction time (deferred rules)

Predicate and gate are decided per transaction as usual and traced
(`not_matched`, `spend_requirement_not_met`). A transaction that passes both
becomes a *candidate* of the rule for its period. Nothing else happens in
real time: no counts, no pool consumption, no participation in stacking.

### Close time (per period, before `period_closed`)

Deferred rules settle in **settlement order**: declaration order, except that
the consumers of a `by_rule_priority` pool settle as one block in the pool's
priority order, positioned at the block's earliest-declared consumer.

Within a rule, candidates are walked in **ranked order**:

- ranking policy = the rule's unique non-chronological selection policy
  (the compiler rejects two different ones on one rule); if all limits are
  chronological (a rule deferred only via its pool), ranked order is
  chronological order;
- `highest_transaction_amount`: billed amount descending, ties chronological;
- `highest_reward`: reward after the per-transaction cap descending, ties
  chronological (period caps and pools do not affect the ranking — the issuer
  picks the best transactions, then applies caps in that order).

Each candidate, in ranked order, is then evaluated exactly like a real-time
transaction: stacking check, then every count-limit bucket (daily buckets
included) must have room, then the reward pipeline (per-transaction cap →
period cap → pool truncation against the pool's *close-time* remaining
capacity). Grants and non-grants are traced as `rule_evaluated` events in
walk order, before the `period_closed` event; selection positions count in
walk order.

### Interplay rules (the consequences, stated plainly)

1. **Real-time grants win stacking conflicts.** A deferred rule never blocks
   any rule during the month. At close, a candidate is checked against *all*
   grants its transaction received — real-time grants (whatever their
   declaration position) and grants settled earlier in this close. Under
   `exclusive_first_rewarded` this can flip the winner versus pure
   declaration order: an instant discount granted in real time cannot be
   clawed back by a month-end settlement, so the deferred rule records
   `already_rewarded_by_other_rule`. This is deliberate and mirrors issuer
   practice.
2. **Real-time rules have first claim on shared pools.** A
   `by_transaction_chronology` pool shared between real-time and deferred
   consumers is drawn by the real-time consumers during the month; deferred
   consumers get whatever remains at close.
3. **Deferred vs deferred**: settlement order decides both stacking and pool
   consumption. For a `by_rule_priority` pool this is exactly the declared
   priority; the priority list must cover every consumer (0002 unchanged).
4. **Daily limits under ranked selection** are enforced during the ranked
   walk: the issuer picks the best transactions subject to every frequency
   cap. A lower-ranked same-day candidate is `eligible_transaction_count_exhausted`.
5. **`points_per_unit` with `accrual: period_total`** accrues in walk order
   for a deferred rule (the running base is order-dependent, and walk order
   is the documented order).

### Explicit refusals (never silent)

- Compile: `conflicting_selection_policies` — one rule's count limits name
  two *different* non-chronological policies (no defined joint ranking).
- Compile: `highest_reward_with_period_total_accrual` — under
  `accrual: period_total` a transaction's own reward depends on the
  settlement order, so the ranking would be circular.
- Compile: every selection policy (not only `chronological`, as before) now
  requires the card's `date_basis` to be known
  (`missing_date_basis_for_chronological_rule`, message generalised): daily
  buckets and tie-breaks are date-based.
- Evaluate: `unsupported_reversal_with_deferred_settlement` — a ledger whose
  normalisation produces clawback events cannot be evaluated against a
  program with deferred rules (a month-end grant has no defined clawback
  moment). Reversals fully handled by removal
  (`restore_original_period`) remain fine. The refusal is program-level:
  any clawback event + any deferred rule refuses, even if the reversed
  transaction only touched real-time rules.

`unsupported_selection_policy` and `unsupported_allocation_policy` are
retired along with `checkSupported`; the policies are now evaluated.

## Fixture consequences

- Point Plan's 주말 외식비 monthly selection `unresolved.candidates` gains
  `highest_transaction_amount` — both readings are plausible from the
  source; G14 keeps the chronological assumption, G20 evaluates the
  ranked reading (the totals agree for a fixed-point reward; the *selected
  transactions* differ, which G20 pins).
- G21 (synthetic card `cards/examples/monthend-select.yaml`) pins
  `highest_reward` where it disagrees with `highest_transaction_amount`
  (a descending tiered rate makes the smaller transaction the better one).
- G22 (synthetic card `cards/examples/priority-pool.yaml`) pins
  `by_rule_priority` allocation beating declaration and chronology, and the
  real-time-first rule for mixed pools.

## Alternatives considered

- *Evaluating ranked selection chronologically with a warning* — silent
  wrongness, rejected (§52).
- *Letting deferred rules block real-time rules provisionally* — requires
  predicting month-end outcomes mid-month; creates retroactive un-grants the
  trace model cannot express. Rejected.
- *Clawback support for deferred grants* — needs a defined issuer moment for
  reversing a settlement grant; no source states one. Explicit refusal
  instead.
