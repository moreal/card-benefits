# 0019 — Metric-gated fee waivers: `waived_when`

Status: accepted (needed by 신한카드 SOL트래블)

## Context

Fees were unconditional: rate-based foreign fees applied to every matching
transaction. SOL트래블's headline benefit is the opposite of a reward — a fee
that *disappears*: "국제브랜드 및 해외서비스 수수료 면제 서비스는 신한카드
SOL트래블의 전월(1일~말일) 국내 이용금액 40만원 이상인 경우 적용됩니다."
Nothing in the DSL could condition a fee on a spend metric.

## Decision

- A fee may declare `waived_when: {metric_at_least: {metric, amount}}`,
  reusing the benefit gate's shape (and its unresolved/assumption machinery
  for the amount). Only rate-based fee kinds accept it
  (`foreign_brand_fee`, `issuer_foreign_service_fee`); on `annual_fee` /
  `fixed_fee` the compiler rejects it (`fee_waiver_not_applicable`) — an
  annual-fee waiver would be year-scoped and the seed sources state none.
- At evaluation time the gate is tested against the *open period's* metric
  value (the same value benefit gates and tiered pools see). When met, the
  fee is not charged and a `transaction_fee_waived` trace event records the
  transaction, fee, waived amount, metric, its value and the threshold — the
  waiver is explainable, not silent.
- When the gate is not met (or the metric is absent) the fee is charged as
  before.

## Consequences

`net_card_value` now reflects 전월실적-conditional fee relief, which is the
whole value proposition of travel cards like SOL트래블 — a comparison that
ignored it would systematically undervalue them. Golden files may assert
`transaction_fee_waivers`. Existing programs are unaffected (`waived_when`
defaults to absent; compiled fees gain a `waived_when` field in JSON).
