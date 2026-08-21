# 0025 — Issuer expansion III: Hi-Point, Z family Edition2, K-패스

- Status: accepted
- Date: 2026-08-21
- Extends: 0022 (per-card methodology), 0024 (metric-tiered rates, spend
  caps — both exercised for the first time by a real card here)

## Context

Three more cards, one per issuer (15 total). Chosen deliberately:

- **신한카드 Hi-Point** exercises BOTH 0024 features on a real product
  (구간별 적립률 표, 통신 결제금액 한도, 주유 spend cap), plus a
  points-denominated integrated pool (월 5만P).
- **현대카드Z family Edition2** is the family-spend counterpart of Z work
  Edition2: five areas with *independent* tiered pools (vs Z work's single
  shared pool) and a daily once-per-day count per area.
- **KB국민 K-패스카드** is the transit card of the moment: fixed caps and a
  KB Pay 추가할인 that stacks on its own area — and a government rebate
  the model deliberately excludes.

Sources follow the issuer playbooks (0020/0022): Shinhan product page +
product-information JSON, Hyundai legacy-TLS carDtl fragment + product
page, KB server-rendered DVIEW page. Discovery notes: the Shinhan page
embeds its API entryId in the HTML (200803120001); Hyundai ZFE2 was found
by probing carDtl codes; KB cooperation codes came from the site's own
`/CRD/API/MCAA0004` popular-cards JSON (굿데이카드 09061, K-패스 09321 …).

The provenance verifier gained three HTML entities (`&middot;`, `&#40;`,
`&#41;`) — Hyundai writes 병원·약국 with `&middot;`, KB writes parens as
numeric entities.

## 신한카드 Hi-Point (`shinhan-hipoint`, assumption_based)

- **신규발급 중단**: the 카드 발급 유의사항 CMS block says issuance has
  stopped, while the product-information API still reports
  `applyEnableFlag=true`. The CMS text wins; the card stays in the set for
  existing holders and the web tool flags it (발급 중단 badge, excluded
  from "apply for this" framing).
- 적립률 표 → `points_rate_by_metric` on 잘 가는 곳 (1.0/2.0/3.5/5.0%)
  and 국내외가맹점 (0.2/0.8/1.5/2.0%), both starting at a 0원 tier.
- 중복 적립 불가 → `exclusive_first_rewarded`, special rules declared
  before the general rule; the 통신/주유 caps then fall through to the
  general rate exactly as the page's own example describes.
- 통신 자동이체 → 10만원/month `per_period_transaction_amount` (verified,
  including the crossing-transaction example). 주유 → 20만원/month spend
  cap + 월 2회 count per 정유사 (two rules, one per oil company).
- UNRESOLVED ×4: both 주유 rewards (적립P = 금액×60/기준유가; the 기준유가
  is a market price — goldens assume 1,700원/ℓ) and both 월 2회 selections
  (chronological assumed).
- 월 5만P 한도 → a points-capacity pool consumed by all six rules. The
  cap's true basis is the 청구월 (billing month); calendar-month bucketing
  is the documented approximation (unmodeled clause), as are the 교통
  전전월 실적 lag, CMA +0.2%, 포인트 가맹점 추가적립, and the new-member
  grace.
- 연회비: 해외겸용 기본 10,000원 (API afeInfoList; 국내전용 8,000 and
  플래티늄 15,000 exist but one issue type is modeled, the 0020 rule).

## 현대카드Z family Edition2 (`hyundai-zfamily-edition2`, assumption_based)

- Five 10% areas — 온라인 쇼핑몰(브랜드 7종), 병원·약국 업종, 학원 업종,
  주유(4사), 생활 요금 정기 결제(통신·아파트관리비·도시가스+autopay) —
  each with its OWN tiered pool (50만→6천, 100만→1만). 전월 50만 미만 →
  zero capacity (same shape as Z work).
- 1일 1회 (four areas; NOT 생활 요금): daily count limit. The source ties
  both the daily pick and pool order to 매출전표 접수 순서, which a ledger
  cannot observe → selection UNRESOLVED ×4, chronological assumed. Unlike
  Z work's, this metric's date basis is *stated* (최초 승인일 / 해외·사후
  승인은 매출일자) → domestic occurred, overseas settled, verified.
- 아파트관리비/도시가스 are discount targets while EXCLUDED from the 실적
  metric — worth noting because it is exactly the sort of trap the tool
  exists to catch.
- Unmodeled: 본인+가족 합산, 신규 발급 유예, 다음 달 15일 소급 재적용,
  쿠팡이츠/네이버 도메인/동물병원 등 sub-merchant distinctions, 알뜰폰
  제외.

## KB국민 K-패스카드 (`kb-kpass`, verified)

- 대중교통 10% (버스·지하철; 택시/시외/고속/공항버스 제외), 생활서비스 5%
  (통신 자동납부 건당 1만원 이상 — `amount_at_least`, 커피/약국/편의점/
  영화(CGV·롯데시네마)/패스트푸드), KB Pay 추가 5% on the same 생활서비스
  area — three single-tier pools (30만 gate → 5,000원), stackable, no 중복
  불가 clause. The KB Pay rule is additive BY DESIGN (추가할인), the same
  stacking family as My WE:SH.
- **K-패스 정부 환급 (20~53%) is not modeled**: it is a 국토교통부 program
  (월 15회 이상, separate 앱 가입) paid outside the card. The fixture
  records it as an unmodeled clause and the web tool discloses it — the
  tool intentionally *undervalues* this card for heavy transit users
  rather than guessing a rebate.
- 기본 포인트리 미적립 (stated) — the card's whole value is discounts.
- Metric: 승인 기준, 해외 매입 완료, 할인받은 이용건 전체 제외
  (`discount_service_applied`), 무승인전표 exclusion covers 대중교통 —
  transit spend does NOT build 실적, another classic trap.

## Golden coverage

- **G26** (Hi-Point): tier-1 vs tier-3 rates on one basket; the 통신 cap's
  partial crossing grant + fall-through; 주유 count/spend-cap interplay at
  the assumed 기준유가; the 5만P pool starving a 5% department-store month.
- **G27** (ZFE2): daily-once refusal, pool truncation and starvation;
  four areas rewarding independently; zero capacity below 50만.
- **G28** (K-패스): the KB Pay double-grant on one coffee; 건당 1만원
  near-miss; transit pool truncation; below-30만 zero.
