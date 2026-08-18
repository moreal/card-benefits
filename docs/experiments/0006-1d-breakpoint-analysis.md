# 0006 — 1D breakpoint analysis

- **Hypothesis**: piecewise card rules make the net-value difference between
  two cards piecewise-linear in one spend parameter, so break-even points can
  be found by sampling breakpoint-bounded intervals and refining only where
  the winner changes.
- **Scenario**: motivating fixture; parameter = the "living" demand
  (₩0–₩400,000/month; total spend ₩744,890 + x). Resolution ₩1,000.
- **Engine version**: 0.1.0, core semantics 1.
- **Result**: 국민행복 wins up to x ≈ ₩285,200 (total ≈ ₩1,030,000), Simple
  Plan above; exactly one sub-resolution "winner changes inside" interval
  around the break-even; the tier breakpoint at x = ₩255,110 (metric reaches
  ₩1,000,000) is detected but changes no money because the modelled rewards
  already fit the ₩20,000 pool. Under 200 evaluations.
- **Surprise**: the first hand calculation of the break-even (₩135,200) was
  wrong because the baseline scenario already contained ₩150,000 of living
  spend; the analyser's `other_monthly_spend` field exists so that the UI can
  label x as *total* spend and this class of confusion is visible.
- **Decision**: candidate breakpoints stay generous (per-transaction cap
  points are added even for demands no rule matches); the cost is a few extra
  samples, the benefit is not missing a kink.
