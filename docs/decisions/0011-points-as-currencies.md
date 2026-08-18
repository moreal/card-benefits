# 0011 — Points programmes as currencies; point rewards and accrual

Status: accepted (Phase 14, extension C — needed by 신한카드 Point Plan and Air One)

## Context

Point Plan earns 마이신한포인트 (0.5–3% by amount, 1천P fixed, 2만원당 1천P
with monthly point caps); Air One earns 대한항공 마일리지 at 1 mile per ₩1,000
computed on the *monthly* total with rounding, plus a separate 1% 마이신한포인트
on overseas spend. The engine only knew discounts and cashback in won.

## Decision

- A card declares its programmes under `card.points: [{id, display_name,
  value_per_point, provenance}]`. Each programme is a **currency**
  `POINTS:<id>` in the type system: point amounts are `Money` in that currency
  and never mix with won or with another programme without an explicit
  conversion. `value_per_point` (in the billing currency) is a card fact when
  the issuer states it (1 마이신한포인트 = ₩1) and `unresolved` otherwise (an
  airline mile's worth is the user's valuation, supplied as an assumption →
  `assumption_based`).
- Rewards: `points_rate {points, rate}`, `fixed_points {points, amount}`,
  `points_per_unit {points, unit, points_per_unit, accrual, rounding}` with
  `accrual: per_transaction` (2만원당 1천P, floor per purchase) or
  `period_total` (Air One: what the month's running eligible total earns now
  minus what it earned before the purchase, so month-end rounding is exact
  while traces stay per-transaction).
- Per-transaction caps, period caps and pools are denominated in the rule's
  pay currency; the compiler rejects mismatches (`currency_mismatch`,
  `pool_currency_mismatch`). Tier bounds stay in the billing currency (they
  measure spend); tier values may be points.
- Money rewards are still capped at the billed amount; points are not.
- Results carry `points_earned` per programme and `points_value`
  (points × declared value); `gross_rewards` and net value include the
  valued points, so comparisons stay a single figure while the breakdown is
  visible. Traces and clawbacks are in the reward's own currency; the
  trace-consistency check is per currency.

## Consequences

Points programmes need no evaluator branches: pools, caps, counts, stacking,
and clawbacks work unchanged because everything is `Money`. The value
assumption is visible in every result (§24), and the UI must show points as
points, not as won.
