# 0005 — FX sensitivity

- **Hypothesis**: the KRW/USD quote changes the verdict only through the
  USD-billed subscriptions; with more USD spend the winner can flip.
- **Scenario**: motivating fixture, quotes 1,100 … 1,600 KRW/USD; two
  variants — ChatGPT paid in KRW (default) and in USD (`chatgpt-usd`).
- **Engine version**: 0.1.0, core semantics 1 (`POST /compare` with
  `plan_overrides`, 12 months, acquisition fee mode).
- **Result** (net value 국민행복 / Simple Plan, per year):

  | quote | ChatGPT KRW | ChatGPT USD |
  | --- | --- | --- |
  | 1,100 | ₩106,848 / ₩78,624 (happy +28,224) | ₩75,696 / ₩64,272 (happy +11,424) |
  | 1,200 | ₩104,016 / ₩80,592 (+23,424) | ₩70,032 / ₩68,208 (happy +1,824) |
  | 1,300 | ₩101,184 / ₩82,560 (+18,624) | ₩64,368 / ₩72,144 (**Simple +7,776**) |
  | 1,350 | ₩99,768 / ₩83,544 (+16,224) | ₩61,536 / ₩74,112 (Simple +12,576) |
  | 1,600 | ₩92,688 / ₩88,464 (+4,224) | ₩47,376 / ₩83,952 (Simple +36,576) |

  With ChatGPT in KRW 국민행복 stays ahead across the range, but its lead
  shrinks ₩2,400 per +100 KRW/USD (foreign fees rise, rewards do not). With
  ChatGPT in USD the winner flips between 1,200 and 1,300.
- **Surprise**: Simple Plan's *gross* reward rises with the quote (2% of a
  larger KRW amount) while its *net* rises far more slowly, because 1.18% of
  fees ride on the same base — a gross-only comparison would overstate the
  benefit of paying in USD by roughly a factor of two. This is the §44
  "overseas reward looks attractive before foreign fees" trap, now measured.
- **Decision**: comparison output keeps gross, foreign fees, and net as
  separate columns (never a single score); the range explorer's
  `other_monthly_spend` uses the scenario's quote so that USD demand is
  visible in the "total spend" label.
