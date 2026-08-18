# 0009 — Daily count limits and several count limits per rule

Status: accepted (Phase 14, extension A — needed by 신한카드 Mr.Life)

## Context

Mr.Life states "구분 영역별 각각 일 1회/월 5회 할인 적용" and "일 1회 할인 적용":
a rule is limited per calendar *day* as well as per month. The DSL had one
monthly count limit per rule.

## Decision

- `Period` gains `calendar_day` (pools stay monthly).
- `limits.eligible_transactions` accepts one object or a list; each entry has
  its own period, count and selection policy. A period may appear only once
  (`duplicate_count_limit_period`).
- Evaluation: a purchase must have room in *every* limit; the first exhausted
  limit (in declaration order) is reported as
  `eligible_transaction_count_exhausted` with its period, position and limit.
  Daily counts use the issuer's local day under the card's date basis. A slot
  is consumed in all limits only when a positive reward is granted (as
  before). Rewarded traces list every limit's position (`selections`); the
  documented `selection` field carries the monthly one.

## Consequences

Existing fixtures are unchanged (a single object still parses). Mr.Life-style
"일 1회/월 N회" rules are expressible without special cases.
