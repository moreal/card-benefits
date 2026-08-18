# 0007 — 2D range partitioning

- **Hypothesis**: total spend × online amount can be partitioned into cells
  with a stable winner using breakpoints on both axes and quad-splitting only
  the cells whose five sample points disagree.
- **Scenario**: motivating fixture; x = living ₩0–₩400,000, y = Coupang goods
  ₩0–₩200,000 (current shape: 4 orders); resolution ₩50,000; budget 3,000
  evaluations.
- **Engine version**: 0.1.0, core semantics 1.
- **Result**: cells tile the rectangle exactly (area check), each with five
  samples; 국민행복 wins at low living spend, Simple Plan at high; the online
  axis mostly changes the *margin* (5% capped vs 1%) rather than the winner
  inside the sampled range. Runs in well under a second.
- **Surprise**: with the current shape (4 orders of y/4), 국민행복's online
  reward saturates at y = ₩400,000 (2 × ₩100,000 orders at the cap), outside
  the analysed range; the interesting shape effects appear only in best/worst
  mode (experiment 0008).
- **Decision**: cells report min/max advantage from their samples and say so
  ("advantage range is over the sampled points"); no claim of exact extremes.
