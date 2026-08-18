# 0011 — Usage-pattern presets across the five seed cards

- **Hypothesis**: a household-level "usage pattern" (item × monthly amount ×
  count × behaviour toggles) projected onto the Scenario DSL is enough for
  the engine to separate the five seed cards, and the goldens' hand-verified
  numbers survive the projection unchanged.
- **Scenario**: the five example patterns of the web usage-pattern page
  (`web/src/pattern/catalog.ts`), 12 months from 2026-09, acquisition fee
  mode, quote 1,350; Point Plan with the chronological-selection assumption,
  Air One at ₩15 per mile. Time-of-day / weekday behaviour uses the new
  demand fields (decision 0016).
- **Engine version**: 0.1.0, core semantics 1 (`POST /compare`, exploratory).
- **Result** (net card value over 12 months; winner in bold):

  | pattern                            | Air One      | 국민행복 | Simple Plan | Point Plan | Mr.Life      |
  | ---------------------------------- | ------------ | -------- | ----------- | ---------- | ------------ |
  | AI 구독 가구 (G7 fixture)          | **₩141,908** | ₩99,768  | ₩83,544     | ₩74,536    | −₩32,232     |
  | … ChatGPT paid in USD              | **₩175,040** | ₩57,312  | ₩77,076     | −₩3,932    | −₩74,688     |
  | 1인 가구 · 야간형                  | ₩92,660      | ₩99,984  | ₩81,216     | ₩88,524    | **₩240,000** |
  | 주말 외식·장보기 가족              | ₩195,260     | ₩75,000  | ₩153,240    | ₩203,420   | **₩258,000** |
  | 해외 결제·여행 많음                | **₩462,032** | −₩35,556 | ₩222,336    | ₩144,936   | −₩113,556    |
  | 실적 경계선 ₩290,000 (G10 fixture) | ₩0           | ₩0       | **₩34,800** | ₩0         | ₩0           |
  | … living +₩10,000 (tier reached)   | ₩0           | ₩12,000  | **₩36,000** | ₩0         | ₩0           |

- **Check**: the AI-household preset reproduces G7 exactly (국민행복 ₩99,768,
  Simple Plan ₩83,544, advantage flips to Simple Plan over 국민행복 when
  ChatGPT is paid in USD) even though purchase days differ from the fixture —
  none of the rules involved are order-sensitive at that spend. The G10
  pattern shows every tiered card at zero (통합할인한도 / 일상 적립 한도 0,
  Air One's ₩500,000 gate) with the reasons visible per item
  (`실적 미달 (한도 0)`, `전월실적 미달`).
- **Surprise 1 — Mr.Life is either last or first.** It is negative on the
  AI household (no Night/주말/공과금 spend, fees still accrue) and wins the
  night-owl and weekend-family patterns by ₩80,000–140,000 a year: its
  Night 10% on online shopping and dining, 월납 10% and 주말 마트 10% all bind
  only when the _behaviour_ (21시 이후, 주말, 자동납부) is declared. Turning
  the night toggle off on online shopping alone drops it from ₩240,000 to
  ₩168,000 and it still leads.
- **Surprise 2 — counts matter as much as amounts.** 편의점 ₩60,000 in 12
  purchases earns Mr.Life ₩2,500/month (일 1회·월 5회 cap → 60 of 144
  purchases rewarded); Point Plan's per-transaction brackets give ₩400,000 of
  living spend 0.7% in ten purchases but 2% in one.
- **Surprise 3 — the item × card matrix disagrees with the ranking.** In the
  weekend-family pattern Point Plan is the best card for 외식 (주말 1천P) and
  통신요금 (자동납부), 국민행복 for OTT, Mr.Life for everything with a
  discount window; the ranking still says Mr.Life because pools and fees are
  card-level. The page keeps both views and labels the matrix a projection.
- **Decision**: ship the usage-pattern page as the default route with these
  presets; keep the engine's `/compare` as the only source of money figures
  (the UI values points only with the per-point values it sent as
  assumptions, cross-checked against the engine's gross), and record any
  future preset change here.
