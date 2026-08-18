# 0016 — Demand time of day and weekday

Status: accepted (amends 0006)

## Context

Since 0010 the card DSL can key benefits on the approval time
(`time_of_day: {from: "21:00", to: "09:00"}`) and on the local weekday
(`day_of_week: [saturday, sunday]`), and three of the five seed cards use
them (Mr.Life Night/주말 discounts, Point Plan 주말 외식). The Scenario DSL,
however, stamped every generated purchase at 12:00 KST on `day_of_month`, so a
_scenario_ could never exercise those rules: a household that shops online at
night or eats out on weekends had no way of saying so, and the usage-pattern
web app needs exactly that.

## Decision

- A demand may declare `time_of_day: "HH:MM"` (local issuer time, KST; default
  `12:00`, must be before `24:00`) and `weekday: monday | … | sunday`
  (optional). Both are behaviour, not flexibility: the optimizer does not vary
  them.
- Generation stamps every purchase of the demand at `time_of_day` (posted
  dates keep the same time, `posting_lag_days` later). When `weekday` is set,
  each generated purchase (each batch) is moved to the nearest date with that
  weekday on or after its computed day; when that would leave the month, the
  nearest earlier one is used. Every month contains every weekday, so the
  fallback always resolves and demand conservation is unaffected (dates move,
  amounts do not).
- Batches spread across a `date_window` therefore land on distinct weekends
  when the window is wide enough (e.g. day 1, window 27, 4 batches → the four
  Saturdays of March 2025); a narrower spread may put two batches on the same
  weekday, which is realistic and lets daily count limits ("일 1회") bind.
- Unknown weekdays and malformed or out-of-range times are parse errors, like
  every other typo in the DSL.

## Consequences

- Existing scenarios and goldens are unchanged (defaults reproduce the old
  noon stamps exactly).
- The web usage-pattern editor can express 야간(21시 이후) and 주말 purchases,
  and the engine — not the UI — decides whether a card's Night/주말 rules
  apply.
- The optimizer still treats time and weekday as immutable demand; "shop
  after 21:00 to get the discount" would be a behaviour change the user must
  declare, never something the engine proposes.
