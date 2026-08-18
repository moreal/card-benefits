# 0010 — Five-card comparison on the motivating scenario (Phase 14 dogfooding)

- **Hypothesis**: after adding three structurally different cards, the same
  scenario should compare all five without engine special-casing, and the
  presentation should make assumption-based results recognisable.
- **Scenario**: motivating fixture (12 months, quote 1,350, acquisition fee
  mode); Point Plan with the weekend-selection assumption (chronological); Air
  One with an assumed ₩15 per mile.
- **Engine version**: 0.1.0, core semantics 1 (`POST /compare`, exploratory mode).
- **Result** (net over 12 months, ChatGPT in KRW / in USD):

  | card | status | gross | card fees | foreign fees | net (KRW) | net (USD ChatGPT) |
  | --- | --- | --- | --- | --- | --- | --- |
  | Air One | assumption-based | ₩242,100 (13,980 miles + 32,400P) | ₩49,000 | ₩51,192 | **₩141,908** | **₩166,316** |
  | 국민행복 | verified | ₩138,000 | ₩0 | ₩38,232 | ₩99,768 | ₩61,536 |
  | Simple Plan | verified | ₩139,776 | ₩18,000 | ₩38,232 | ₩83,544 | ₩74,112 |
  | Point Plan | assumption-based | ₩135,768 (135,768P) | ₩23,000 | ₩38,232 | ₩74,536 | -₩3,296 |
  | Mr.Life | verified | ₩24,000 | ₩18,000 | ₩38,232 | -₩32,232 | -₩70,464 |

- **Surprise 1 — the winner is an assumption.** Air One leads by ₩42,140, but
  its lead is 13,980 miles × (₩15 − x): at ₩12 per mile it ties 국민행복, at
  ₩10 it falls behind. The engine cannot and must not decide this; the result
  reports the assumption, and the UI labels the card *Assumption-based*.
- **Surprise 2 — a card can be worse than no benefit.** Mr.Life is negative
  because none of its windows (bills, night, weekend, laundry) occur in this
  household's demand while its annual fee and foreign fees still accrue; the
  comparison says so instead of hiding it.
- **Surprise 3 — points caps did not bind here** (Point Plan's 30,000P cap vs
  ~11,300P/month), so the tiered-rate structure alone decided its value; a
  ₩300,000 ChatGPT purchase in KRW earns 2% but the same spend in USD only 1%.
- **Check**: Point Plan's monthly points were re-derived by hand
  (1,500 + 6,000 + 2×100 + 35 + 39 + 4×210 + 2,700 = 11,314P) and match.
- **Decision**: keep exploratory mode as the default for the UI so
  assumption-based cards can be analysed, but never let a result drop the
  status or the applied assumptions.
