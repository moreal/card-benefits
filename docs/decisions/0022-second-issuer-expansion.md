# 0022 — Issuer expansion II: 처음, Z work Edition2, My WE:SH — and daily reward caps

- Status: accepted
- Date: 2026-08-21
- Extends: 0014/0020 (card-fixture methodology), 0018 (exclusive_with),
  0021 (month-end settlement)

## Context

Three more cards, one per issuer, chosen to widen the semantic coverage of
the fixture set and the usage-pattern web tool: 신한카드 처음 (points,
recurring-payment services, a daily reward cap, an unresolved 월 1회
selection), 현대카드Z work Edition2 (a single 10% discount rule under a
metric-tiered pool, with a deliberately unresolved metric date basis), and
KB국민 My WE:SH (per-service caps and gates with *no* 중복 불가 clause —
the stacking counterpoint to YOU Wish up).

Sources are snapshotted like 0020 (신한 product page + product-information
JSON; Hyundai legacy-TLS product page + carDtl fragment; KB DVIEW
server-rendered page). Every material value carries a verbatim excerpt
verified against the snapshots.

## Engine extension: the period of a period cap is honored

처음's 오늘도 5% states "1회 이용금액 최대 1만원까지 서비스가 적용되며, 매일
최대 1천포인트까지만 적립됩니다" — a **daily reward cap**. The DSL could
already say `per_period_reward: {period: calendar_day, ...}` but the
evaluator bounded every period cap by the rule's *monthly* total, silently.
The evaluator now keeps a per-(rule, local day) granted total and bounds a
`calendar_day` cap by it (G23 pins the semantics: a truncated third grant,
an exhausted fourth, and a fresh budget the next day). Limitations, stated:

- clawback-mode reversals restore the monthly total only, not day totals;
  the three new cards all use removal-mode (or refuse reversals), so no
  fixture hits this. A card that needs both would make it a decision.

## Per-card interpretations

### 신한카드 처음 (`shinhan-cheoeum`, assumption_based)

- "1회 이용금액 최대 1만원/5만원까지 서비스가 적용" with a *linear* 5% rate
  is encoded as a per-transaction **reward** cap (500P / 2,500P): for a
  linear rate the two are exactly equivalent.
- 통신 적립 "월 1회" does not state which autopay charge is selected → the
  count-limit selection is `unresolved` with candidates `[chronological,
  highest_transaction_amount]` (evaluable either way since 0021; G23 pins
  the chronological reading, G23b the ranked one).
- 쿠팡 와우 멤버십 "'멤버십 20% 적립 서비스'만 적용" → `exclusive_with`
  between membership-20 (declared first, so it wins per 0018) and today-5.
  With the current merchant modeling (`coupang-wow` vs `coupang`) the pair
  never collides in practice; the exclusivity is kept because the source
  states it.
- 오프라인/공식몰/정기결제 conditions follow the established encodings:
  `channel: direct_card`, OTT = merchant group + `direct_card` +
  `attribute: recurring` (국민행복 precedent), telecom = `attribute:
  autopay`.
- 배달앱 제외 is encoded as `not: {merchant_group: delivery-apps}` with the
  repo's canonical delivery set (배민/요기요/땡겨요) — the source does not
  name the apps; the group's members are an interpretation.
- 즉시결제 0.3% is a transaction-level `attribute: immediate_paid` — the
  ledger states whether a purchase was immediately paid. 계획소비 적립 is a
  member-goal service and stays an unmodeled clause; the source's "계획소비,
  즉시결제 순서대로" would be a `by_rule_priority` pool (0021) if both
  consumers were modelled.
- New-member grace, 교통카드 전전월 반영, 임대매장/간편결제 가맹점명
  재분류, 국내전용 variant: unmodeled clauses.

### 현대카드Z work Edition2 (`hyundai-zwork-edition2`, assumption_based)

- One rule, one metric-tiered pool (50만/100만 → 6천/1만). Below 50만 the
  pool has zero capacity.
- The fragment states no metric date basis and no exclusion list → the
  metric's `date_basis` is `unresolved` (assumption: occurred_date), the
  exclusion list is empty, and the gap is documented here rather than
  guessed. `reversal_policy` is omitted → reversal ledgers are refused.
- 대중교통 = categories `public_transport` + `taxi`; the named merchants
  become groups. K-패스/기후동행카드/메탈 플레이트/플래티넘 서비스/3층
  구독은 unmodeled clauses. Amex brand fee unstated → Visa 1.1% modelled
  (ZERO precedent).

### KB국민 My WE:SH (`kb-my-wesh`, verified)

- **No 중복 불가 clause exists** on the page — unlike YOU Wish up, KB Pay
  10% stacks with the area discounts (G25 pins 10% + 10% on one restaurant
  bill). Encoded as `stackable` with no `exclusive_with`.
- 이동통신 and OTT share one 5,000원 월 할인한도 — the source table merges
  the two rows with a `rowspan`; encoded as a shared pool with
  `by_transaction_chronology` (the page states "이용 순서대로 월간 한도 내
  할인이 적용").
- The 40만원 requirement is encoded as tiered pool capacities starting at
  400,000 (zero below), the 0020 pattern.
- 더욱 진심 서비스 is 택1: the fixture encodes the **먹는데 진심** pack
  (배달앱/커피 5%); 노는데 진심 and 관리에 진심 (and the 영화 연 4회/연
  2만원 annual limit, which the DSL cannot express) are unmodeled clauses,
  as are Happy Birth Month, 전월실적 채워드림, 실적유예기간, the 모바일
  단독 연회비 and the AMEX variant.

## Fixture consequences

- Goldens G23/G23b (처음: daily cap, ranked vs chronological 월 1회),
  G24 (Z work: tiered pool truncation/starvation, zero tier), G25
  (My WE:SH: KB Pay stacking, shared 통신+OTT pool, below-40만).
- ProvenanceSpec: 12 cards; the two assumption_based newcomers list their
  assumptions there and in the goldens.
