# 0009 — Required analyses on the motivating scenario (ARCHITECTURE.md §45)

Fixture: `fixtures/scenarios/motivating-ai-household.yaml` (12 months from
2025-03, quote 1,350 KRW/USD, acquisition fee mode). All numbers come from the
engine through `POST /compare` / `/optimize` / `/analyze/range` (engine 0.1.0,
core semantics 1); nothing here was computed by hand except where noted as a
check.

## Compare at 750k / 800k / 900k / 1m / 1.1m total monthly spend

The fixture's non-living demand is ₩744,890/month, so total spend = ₩744,890 +
living. Only the living demand varies (it earns no 국민행복 reward, 1% on
Simple Plan; it moves the 국민행복 tier only at ₩1,000,000).

| total monthly spend | living | 국민행복 net (12 mo) | Simple Plan net | winner | advantage |
|---|---|---|---|---|---|
| ₩750,000 | ₩5,110 | ₩99,768 | ₩66,156 | 국민행복 | ₩33,612 |
| ₩800,000 | ₩55,110 | ₩99,768 | ₩72,156 | 국민행복 | ₩27,612 |
| ₩900,000 | ₩155,110 | ₩99,768 | ₩84,156 | 국민행복 | ₩15,612 |
| ₩1,000,000 | ₩255,110 | ₩99,768 | ₩96,156 | 국민행복 | ₩3,612 |
| ₩1,100,000 | ₩355,110 | ₩99,768 | ₩108,156 | Simple Plan | ₩8,388 |

Check: Simple Plan gains 12 × floor(living / 100) — ₩6,000 per ₩50,000 of
living — consistent with the 1D analysis' break-even at living ≈ ₩285,200
(total ≈ ₩1,030,000). 국민행복 is flat because the ₩20,000 pool is never
binding for this basket and the ₩40,000 tier at ₩1,000,000 changes nothing.

## Vary online spend

`CardEngine.RangeSpec` (1D on `online-goods`, best/worst mode) and experiment
0008: with the current 4-order shape 국민행복's online reward is 2 × 5% of
(y/4) capped at ₩5,000 each; the winner does not change inside
₩0–₩300,000, only the margin, and the shape spread reaches ₩60,000/year.

## ChatGPT domestic vs overseas

G7 (`fixtures/golden/G7-mixed-ai-scenario.json`): paying ChatGPT in USD flips
the winner (Simple Plan +₩12,576/year at 1,350) because Simple Plan earns 2% on
the extra ₩270,000 of overseas spend while both cards pay the same 1.18% fees.

## Vary FX rate

Experiment 0005: with ChatGPT in KRW 국민행복 leads at every quote from 1,100
to 1,600 (lead shrinks ₩2,400 per +100 KRW/USD); with ChatGPT in USD the winner
flips between 1,200 and 1,300.

## Break-even regions

Experiments 0006 (1D) and 0007 (2D); the range explorer in the web UI renders
the same results.

## Best/worst cases when the online shape is not specified

Experiment 0008: `shape: best_worst` reports per-card min/max across the
allowed batch counts and declares a winner only when one card's worst case
beats the other's best case.

## The optimizer does not increase planned consumption

G9 (batching, +₩36,000/year with totals unchanged) and G10 (₩10,000 short of a
tier: zero improvement, totals unchanged, optional demand never spent);
`orDemandConserved` is checked on every result and a QuickCheck property runs
it over random variations of the fixture.

## Things that were technically correct but misleading (fixed in presentation)

- Twelve identical "pool used" lines per card in the explanation → summarised
  as one line when every month is identical.
- Adjacent 1D intervals with the same winner (split only by candidate
  breakpoints) → merged into regions; breakpoints are still listed.
- The first hand calculation of the break-even ignored the ₩150,000 of living
  spend already in the baseline → the analyser reports `other_monthly_spend`
  and the UI labels x as *total* spend.
- Gross rewards rise with USD spend while net barely moves → gross, fees and
  net are always separate columns; there is no single score.
