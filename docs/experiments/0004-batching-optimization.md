# 0004 — Batching optimization

- **Hypothesis**: for a "5% up to ₩5,000, first two per month" rule, the
  number of orders — not the amount — decides the reward, so batching an
  unchanged ₩120,000 monthly Coupang demand is worth money and needs no extra
  spend.
- **Scenario**: motivating fixture, 국민행복 owned; Coupang goods currently
  4 orders, allowed 1–2 (G9).
- **Engine version**: 0.1.0, core semantics 1.
- **Result**: 4 × ₩30,000 → ₩1,500 + ₩1,500 = ₩3,000; 2 × ₩60,000 →
  ₩3,000 + ₩3,000 = ₩6,000; 1 × ₩120,000 → ₩6,000 capped to ₩5,000. The
  optimizer chose two orders (+₩36,000/year), 18 plans evaluated, totals
  unchanged; date shifts within the window were financially equal and the
  complexity objective kept the plan at "no shift".
- **Surprise**: with both cards owned, moving Claude ($200 overseas) to Simple
  Plan is worth +₩5,400/month even though the foreign fees are identical on
  both cards; but moving ChatGPT (₩300,000 domestic) *away* from 국민행복
  would drop its previous-month spend below ₩600,000 and halve the shared
  pool — the optimizer only sees this because each card is evaluated on its
  own ledger. Per-card metrics are not a detail; a portfolio optimizer that
  pooled spend across cards would recommend a losing move.
- **Decision**: keep per-card ledgers and per-card metrics in the objective;
  record "moving spend changes the other card's tier" as a candidate
  explanation line for the UI (Phase 12).
