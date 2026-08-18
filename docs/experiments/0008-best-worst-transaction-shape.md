# 0008 — Best/worst case for unknown transaction shape

- **Hypothesis**: when only a category total is known, a rule with a
  per-transaction cap and a monthly count makes the reward a *range*, not a
  number; reporting best/worst across the allowed batch counts is more honest
  than a point estimate.
- **Scenario**: motivating fixture; parameter = Coupang goods total
  ₩0–₩300,000 with batching allowed 1–2 (current 4) → shapes {4, 1, 2}.
- **Engine version**: 0.1.0, core semantics 1.
- **Result**: at ₩300,000/month 국민행복's online reward is ₩7,500 (4 orders),
  ₩10,000 (2 orders), or ₩5,000 (1 order) per month — a ₩60,000/year spread
  reported as min/max per card. The winner is declared only when one card's
  worst case beats every other card's best case; otherwise the interval says
  "depends on shape".
- **Surprise**: one order can be *worse* than four small ones (₩5,000 vs
  ₩7,500) — batching is not monotone; a naive "batch everything" heuristic
  would lose money.
- **Decision**: keep `shape: best_worst` as an explicit option, defaulting to
  the current shape with a printed assumption; never average across shapes.
