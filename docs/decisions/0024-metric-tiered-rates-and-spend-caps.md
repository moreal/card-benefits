# 0024 — Metric-tiered reward rates and per-period spend caps

- Status: accepted
- Date: 2026-08-21
- Extends: 0012 (amount-tiered rates), 0013 (metric-tiered count limits),
  0021 (settlement-order soundness rules), 0022 (day-period state)

## Context

Two clause families kept appearing on real cards and were until now
documented gaps:

1. **전월실적 구간별 적립률** — the *rate* (not just a cap or a count)
   depends on the previous month's spend bracket. 신한카드 Hi-Point's
   적립률 표 is the canonical example: 잘 가는 곳 1.0/2.0/3.5/5.0% and
   국내외가맹점 0.2/0.8/1.5/2.0% by 직전월 일시불/할부 사용액.
2. **결제금액 기준 한도** — a benefit applies to at most N won of
   *transaction amount* per period, with the crossing transaction served
   partially: "이동통신 결제금액 기준 월 10만원 한도 … 예: 13만원 결제 시
   10만원에 대해 특별 적립률이 적용되며 나머지 3만원에 대해서는 서비스
   적용되지 않음. 이후 결제 건부터 일반적립률 적용" (Hi-Point), and
   "주유금액 20만원까지 적립" for the 리터당 주유 적립.

## Decision: two orthogonal DSL/engine extensions

### 1. `percentage_off_by_metric` / `points_rate_by_metric`

A reward whose rate is selected by a **spend metric's** current value
against ascending, contiguous, open-ended tiers (the same tier grammar and
validation as capacity tiers; bounds live in metric space):

```yaml
reward:
  points_rate_by_metric:
    points: mysh
    metric: prev-month-spend
    tiers:
      - { min_inclusive: {KRW: 0}, max_exclusive: {KRW: 500000}, rate: 0.01 }
      - { min_inclusive: {KRW: 500000}, rate: 0.02 }
```

- A metric value below the first tier earns **zero** (`raw_reward_zero` in
  the trace) — Hi-Point's table starts at 0원, so it encodes "50만원 미만
  1.0%" as an explicit first tier; a card whose table starts higher
  genuinely earns nothing below it.
- The metric is fixed once a period opens, so the rate is uniform within
  the month; `highest_reward` ranking stays exact and is *not* refused.
- The referenced metric must be declared (`unknown_spend_metric` otherwise).

### 2. `limits.per_period_transaction_amount`

```yaml
limits:
  per_period_transaction_amount: { period: calendar_month, max: {KRW: 100000} }
```

Caps the **eligible transaction amount** the rule rewards per period
(calendar_month or calendar_day, mirroring 0022's day-period state):

- The crossing transaction is rewarded on the *remaining* eligible amount
  (rate rewards and points-per-unit compute on the clamped base;
  amount-tiered rates still *select* their tier by the full billed
  amount). The trace documents the clamp with two new fields on the reward
  detail — `spend_cap_remaining_before` and `eligible_base` — emitted only
  when the rule has a cap, so pre-0024 traces are byte-identical.
- Once exhausted the rule reports `ZeroReward spend_cap_exhausted`, which
  under `exclusive_first_rewarded` falls through to later rules — exactly
  the Hi-Point wording (한도 소진 후 "이후 결제 건부터 일반적립률 적용").
  On the crossing transaction itself the partial grant *wins* the
  stacking, so the un-rewarded remainder gets nothing (also the wording).
- Only granted rewards consume eligible amount (consistent with pools and
  counts): a transaction the rule matched but did not reward — pool empty,
  count exhausted — leaves the cap untouched.
- The running base reuses the rule's eligible-base accumulator
  (`psRuleBase`), so `period_total` points-per-unit accrual and the spend
  cap agree on what has been rewarded; under a cap the accumulator grows
  by the clamped base.
- `highest_reward` selection **is refused** with a spend cap
  (`highest_reward_with_spend_cap`): the per-transaction reward would
  depend on the settlement order, same soundness rule as 0021's
  period-total refusal. `highest_transaction_amount` ranks by amount and
  stays exact.
- Fixed rewards (`fixed_discount`/`fixed_points`) under a partial fill
  still grant their full fixed value (they are per-transaction by nature);
  the cap still depletes. No real card mixes these today; revisit if one
  does.
- Clawback-mode reversals do **not** restore spend-cap state (the 0022
  limitation, same shape); removal-mode reversals recompute the month and
  are exact.

## Consequences

- Compile-time surface: two new reward kinds, one new limit key, two new
  error codes (`highest_reward_with_spend_cap`; reuse of
  `unknown_spend_metric` / `invalid_tiers` for the new sites).
- Trace shape: additive only, and only on rules that use a spend cap.
  Spec hashes of existing cards are unchanged (the new limit key is
  omitted when absent).
- Sensitivity analysis: by-metric tier bounds contribute metric-space
  breakpoints; a monthly spend cap is itself an eligible-amount
  breakpoint; per-transaction/period caps divided by each candidate tier
  rate contribute their usual spend-space points.
- Evaluator: per-(rule, day) eligible-base state joins the 0022 day maps.

Tested in `CardEngine.Eval.TieredRateSpec` (tier selection per month,
below-first-tier zero, partial fill + fall-through, points-per-unit clamp,
daily reset) and `CardEngine.CompileSpec` (both refusals, tier validation,
assumption on an unresolved cap max). Golden coverage arrives with the
신한카드 Hi-Point fixture (G26).
