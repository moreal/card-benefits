# 0026 — Tiered spend caps, and KB국민 굿데이카드

- Status: accepted
- Date: 2026-08-21
- Extends: 0024 (spend caps), 0022/0025 (per-card methodology)

## Context

KB국민 굿데이카드 — the KB site's #1 인기 신용카드 (its own MCAA0004
popular-cards API) — is built entirely from one construct the DSL almost
had: "전월 결제회수실적 구간에 따른 **월 할인 제공 이용금액**". Every
service caps the eligible *transaction amount* per month, and the maximum
follows the metric's tiers (주유: 1구간 20만원 / 2·3구간 40만원). 주유
additionally has a **일 할인제공 이용금액 한도 10만원** — a monthly and a
daily spend cap on one rule.

## Decision: two small generalisations of 0024's spend caps

1. `limits.per_period_transaction_amount` accepts **one cap or a list**
   (calendar_month + calendar_day), like `eligible_transactions`. Duplicate
   periods are refused (`duplicate_spend_cap_period`). At evaluation the
   *binding* (smallest-remaining) cap clamps the eligible base; both
   accumulators deplete by the clamped amount (they already did — the
   monthly/daily base maps were introduced in 0024).
2. The cap's `max` is a fixed amount **or metric tiers** (`max.tiered:
   {metric, tiers}`), the same tier grammar and validation as pool
   capacity. Below the first tier the eligible amount is **zero** and the
   rule reports `spend_cap_exhausted` — which is exactly how 굿데이 behaves
   below 30만원 실적, so no separate gate is needed.

Single-cap fixed-max specs (Hi-Point) parse, evaluate and serialise
byte-identically; the canonical JSON keeps a single object when one cap is
declared. `highest_reward` stays refused with any spend cap. Breakpoints:
tiered maxima contribute metric-space bounds and each tier's amount as a
monthly eligible-amount threshold.

## KB국민 굿데이카드 (`kb-goodday`, assumption_based)

- **교통형 선택** (버스·지하철·택시); the 비교통형 (택시만) is an
  unmodeled clause, like My WE:SH's pack selection.
- Five services, all 10% except 주유: 주유 리터당 60원 (rate = 60 ÷
  기준유가 — UNRESOLVED, the page's own example fixes 1,700원 → 3.5%),
  통신 (전화·인터넷·케이블TV, 자동납부 불요) 월 3만원, 교통 월 5만원,
  음식/커피/편의점/약국 월 5만원, 학원/휘트니스 월 **30만원** — the
  largest single benefit and the reason the card wins family patterns.
- **결제회수실적** (collected billing) is never defined on the page → the
  metric's date basis is UNRESOLVED (candidate: usage-date spend, the
  closest observable). This is a stronger approximation than usual and the
  reason the card is assumption_based even beyond the fuel rate.
- 할인 한도 allocation is by 전표매입 순서 (stated, with an 이마트
  example) — chronological approximation documented, same as Z family.
- 연회비 플라스틱 국내외겸용 10,000원; the 2차년도 면제 (연간 100만원)
  needs annual windows — unmodeled. **No foreign fees are modeled**: the
  product page states no 해외 수수료율 (unlike the other KB pages).
- Golden **G29** pins: daily+monthly caps interacting on 주유 (crossing
  partial fills, tier-1 starvation), tier-2 relaxing the monthly cap,
  통신/학원 crossing partials, and the below-30만 zero.

## Web

굿데이 joins the catalog (rose, 구간별-이용금액 note). Its fuel-rate
assumption derives from the same 기준유가 setting as Hi-Point's
(percentage_off = 60/기준유가, 0.1% precision — 1,700원 → 3.5%, matching
the page example). Hints for 주유소·통신·교통·학원·헬스장 now cite it.
