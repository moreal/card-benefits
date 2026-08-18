# 0014 — Phase 14: three additional cards and their interpretations

Status: accepted (Phase 14)

## Context

ARCHITECTURE.md §42 Phase 14 asks for at least three more cards with
structurally different benefits, chosen to expose missing semantics, each
extension made in the smallest general way with a failing fixture first.

## Cards and the semantics they forced

| Card | Structural novelty | Extension (decision) |
| --- | --- | --- |
| 신한카드 Mr.Life | 일 1회 / 월 5회 counts; Night 21:00–09:00 by approval time; 토/일 weekend; three separately tiered pools; ordering by 전표 매입(posted) date | daily + multiple count limits (0009); time-of-day / weekday predicates (0010) |
| 신한카드 Point Plan | 마이신한포인트; 건당 결제금액별 0.5–3%; SOL페이 +0.1% stacking; 2만원당 1천P autopay with per-area cap; 월 2회/5회 by 전월실적; point-denominated monthly caps | points as currencies (0011); amount-tiered rates (0012); metric-tiered counts (0013) |
| 신한카드 Air One | 1천원당 1마일 on the *monthly total* with rounding; capped bonus miles; two point programmes on one card; mile value not stated | points programmes with period-total accrual and unresolved point value (0011) |

## Interpretations recorded (reviewable line by line in the fixtures)

- Mr.Life: benefit ordering and daily buckets follow the posted date; the
  Night window follows the approval time (both stated). "1회 승인금액 N원까지"
  is encoded as the equivalent per-transaction reward cap (10% of N). 주유
  리터당 60원 needs fuel quantity and is an explicit unmodeled clause. VISA
  variant (annual fee 18,000; S& 15,000 listed as unmodeled).
- Point Plan: the order in which "통합 일 1회 / 월 2회·5회" weekend dining points
  are applied is not stated → two `unresolved` selection policies; the card
  compiles only with assumptions and is therefore *assumption-based*, never
  verified. Overseas 1% and SOL페이 0.1% share the 일상 생활비 monthly cap (the
  cap table's column heading is "국내/외 모든 가맹점"). Utilities are excluded
  from 일상 생활비 by predicate, which realises "정기결제 자동납부 ... 중복으로
  제공되지 않습니다" without a stacking construct. 가족행사월 +1만 포인트 is an
  unmodeled clause. VISA variant (annual fee 23,000).
- Air One: `value_per_point` for 대한항공 마일리지 is unresolved (the issuer
  values nothing); every result shows the assumption. Miles accrue with
  `accrual: period_total, rounding: round_half_up` per rule (기본/추가적립1/
  추가적립2 "각각"). Public transport/taxi/rail and utilities are excluded from
  base miles per the source. S& variant (annual fee 49,000, brand fee 1.4%).
- The 마이신한포인트 value (1P = ₩1) and accrual rounding (절사) come from the
  issuer's 포인트 안내 page, snapshotted like every other source.

## Consequences

Every extension needed: a DSL construct, compiler validation, evaluator
semantics, tests, and no `if cardId == ...` anywhere. The five fixtures compile
from the same DSL; the API and UI show which cards need assumptions and list
their unresolved paths.
