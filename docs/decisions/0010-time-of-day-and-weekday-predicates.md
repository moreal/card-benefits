# 0010 — Time-of-day and weekday predicates

Status: accepted (Phase 14, extension B — needed by 신한카드 Mr.Life and Point Plan)

## Context

Mr.Life's Night TIME 할인 applies "승인시간 기준 오후 9시부터 오전 9시까지"; its
주말 할인 and Point Plan's 주말 외식비 적립 apply on "토요일/일요일" regardless
of public holidays. Eligibility therefore depends on *when* a purchase was
approved, which the predicate language could not express.

## Decision

- Two new predicate leaves: `time_of_day: {from: "HH:MM", to: "HH:MM"}`
  (half-open `[from, to)`, wrapping past midnight when `from > to`;
  `from == to` means all day) and `day_of_week: [saturday, sunday]`.
- Both are evaluated on the **approval (occurred) instant projected into the
  issuer's time zone**, independent of the card's date basis for period
  bucketing — Mr.Life says the time window is by approval time while its
  discounts are applied in 매입 order. `evalPredicate` therefore takes a
  `PredicateEnv` (merchant groups + zone).
- Public holidays are deliberately not modelled: the seed sources define
  weekends as Saturday/Sunday only. A card whose terms depend on a holiday
  calendar would need external data and must be marked unresolved.

## Consequences

Predicates remain a closed language (no formulas); the JSON form stays
single-key. Existing programs are unaffected.
