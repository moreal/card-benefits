# 0020 — Issuer expansion: SOL트래블, ZERO Edition3 ×2, KB YOU Wish up

Status: accepted

## Context

The seed set held five Shinhan cards. To make the comparison tool useful
across issuers — and to force the semantics real cards actually need — four
cards were added on 2026-08-20, one per structural gap:

| Card | Source snapshot(s) | Structural novelty | Extension |
| --- | --- | --- | --- |
| 신한카드 SOL트래블 | shinhan-soltravel-page/-product-api | 전월 국내 40만+ 시 해외 수수료 면제; gated +1.5%; 국내/해외 각각 월 5만P 통합 한도 | fee `waived_when` (0019) |
| 현대카드ZERO Edition3(할인형) | hyundai-zeroe3-detail/-page, hyundai-overseas-guide | no 실적/한도/횟수 — flat 0.8% 청구할인; engine-default date basis | none |
| 현대카드ZERO Edition3(포인트형) | hyundai-mzeroe3-detail/-page, hyundai-overseas-guide | flat 1.2% M포인트, per-transaction round-half-up, unresolved point value | none |
| KB YOU Wish up 카드 | kb-youwishup-page | KB Pay 할인이 통신/구독과만 중복 불가; 2-구간 tiered 한도; 통신+OTT 통합 한도 | benefit `exclusive_with` (0018) |

Hyundai's site needs legacy TLS renegotiation (snapshot via
`OPENSSL_CONF` with `UnsafeLegacyRenegotiation`); its card-detail terms live
in server-rendered fragments under
`/docfiles/resources/pc/html/carDtl/<cardWcd>_PC.html`.

## Interpretations recorded (reviewable line by line in the fixtures)

- **KB YOU Wish up**: "통신/구독 할인은 중복 적용 불가" does not say which
  discount wins; the 통신/구독 rules are declared before `kb-pay` so the area
  discount wins (the customer-favorable reading — OTT 30% > KB Pay 10%, and
  the clause appears as a *restriction on the KB Pay* service). OTT discounts
  require 공식 홈페이지 정기결제 (간편결제 제외) → `channel: direct_card`.
  "할인 적용 받은 매출" excluded from 실적 → `attribute:
  discount_service_applied` on ledger data, as for 국민행복. 같은 달 취소는
  할인한도 복원 → `same_period: restore_original_period`; later months are
  unspecified and refused. The 실적유예기간 (50% caps for new cards), 연 600만
  쿠폰, Mastercard 티타늄, 모바일 단독 연회비(44,000) are unmodeled clauses.
- **SOL트래블**: the metric is *domestic-only* (전월 국내 이용금액) with
  occurred-date basis. 기본+추가 적립 stack (최대 2%) and share one 월 5만P
  pool; 해외 적립은 별도 5만P pool. 환율 100% 우대 (FX spread) is an
  unmodeled clause — FX is per-ledger quote data, not a card reward. 해외 ATM
  수수료 면제 (현금 인출) and THE LOUNGE 연 3회 are unmodeled. 교통카드 실적
  반영 시차(전전월) is unmodeled. Only the Mastercard 플래티늄 variant
  (연회비 30,000) is encoded; 국내전용(27,000) is an unmodeled clause.
- **ZERO Edition3(할인형)**: no ordering rule is stated and nothing on the
  card needs one → `date_basis` omitted (engine default, explicit in the
  fixture comment). Reversals unstated → policy omitted, such ledgers are
  refused. 고속도로 통행/고속버스 exclusions map to `highway_toll` /
  `public_transport`. 긴급할인(선지급), metal plate, brand platinum services,
  3층 시스템 are unmodeled. Only the Visa variant is encoded: the issuer-wide
  overseas guide states VISA 1.1% / MasterCard 1% but no Amex rate.
- **ZERO Edition3(포인트형)**: the issuer's own example fixes the rounding
  ("4,959 × 1.2% = 59.50의 소수점 이하 반올림" → 60) → `rounding:
  round_half_up`, per transaction. The value of an M포인트 is deliberately
  `unresolved` (상품 구매 시 50~100% 사용; 긴급적립 잔액 청구 시 1P=1원): the
  card compiles only with a caller assumption and is assumption-based.
  M포인트 60개월 소멸 is an unmodeled clause.
- Category vocabulary: KB "스포츠" and SOL트래블 "운동" both map to
  `sports_center` / `golf` so one ledger item exercises both cards.

## Consequences

Goldens G16–G19 pin the new semantics with hand-calculated numbers. The
provenance suite verifies every excerpt against the snapshots; ZERO
Edition3(포인트형) joins Air One and Point Plan as assumption-based cards.
