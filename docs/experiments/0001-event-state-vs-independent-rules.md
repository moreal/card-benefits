# 0001 — Event/state evaluation vs independent-rule evaluation

- **Hypothesis**: evaluating each benefit rule independently and summing is
  simpler but cannot express shared pools, exclusive stacking, or
  "slot consumed only when something is granted"; an event/state stepper is
  clearer once more than one rule can touch the same money.
- **Scenario**: G4 (`fixtures/golden/G4-shared-pool.json`) — six 국민행복 rules
  compete for one ₩20,000 monthly pool; and G3 — the same March basket under six
  previous-month spend levels.
- **Engine version**: 0.1.0, core semantics 1.
- **Result**: with independent evaluation the March basket in G4 would be
  worth 5,000 × 5 + 3,000 = ₩28,000; the stepper grants ₩20,000 and the trace
  shows *which* claims lost (`meal-delivery`, `online-membership`, both
  `pool_exhausted`) and the pool remaining before each grant
  (20,000 → 15,000 → 10,000 → 5,000 → 0). Independent evaluation has no way to
  say this.
- **Surprise**: almost none of the complexity is in the money arithmetic; it is
  in *ordering* (which claim is served first) and *what counts as consumed*.
  Both had to be pinned down as explicit conventions (docs/decisions/0003)
  before the golden numbers could be hand-calculated at all.
- **Decision**: keep the event/state design. Independent per-rule evaluation is
  used only as a *reference* implementation for the trivial subset in the
  differential test (`CardEngine.Eval.PropertiesSpec`).
