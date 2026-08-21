# 0023 — Two-card portfolio search with split-실적 honesty

- Status: accepted
- Date: 2026-08-21
- Extends: 0007 (optimizer semantics), 0006 (scenario DSL)

## Context

The usage-pattern page ranked single cards only; the long-standing gap list
called out a "2-card portfolio" recommendation. The honest difficulty is
that routing demands across two cards *changes each card's 전월 실적*: a
second card can push both below their metric tiers, and annual fees double.
A recommendation that ignored this would be silently wrong in exactly the
cases where it matters.

The exact optimizer (0007) already evaluates per-card ledgers via
`generateAssignedLedgers`, but its full cartesian enumeration is measured at
~80 ms per plan on a realistic basket — 2^n routings × pairs is minutes, not
an interactive answer.

## Decision: `CardEngine.Portfolio`, deterministic and explicitly bounded

`portfolio :: PortfolioEnvironment -> [CoreProgram] -> Scenario -> …` finds
the best *pair* of cards with a per-demand routing:

- **Per-subset evaluation.** A card's net on a routing is computed by
  generating a ledger from *its* routed demands only (warm-up months
  included) and evaluating the full program — so split spend genuinely
  loses tiers and gates. Every (card, subset) evaluation is memoised;
  an empty subset still charges the card's fees.
- **Bounded search, reported honestly.** Singles are ranked first; pairs
  come from the top `pfTopSingles` (default 5). Within a pair the routing
  is enumerated exhaustively up to `pfExhaustiveLimit` demands (default 6);
  beyond that a greedy sweep runs from a best-solo-card seed, and the two
  trivial routings (everything on one card) are always candidates too, so a
  pair can never do worse than "best single + the other card's fees". The
  result carries `exhaustive`, `pairs_evaluated` and `evaluations`; a
  greedy answer is labelled a local optimum in the UI.
- **Explicit refusals**: no demands, more than `pfMaxDemands` (16) demands,
  no cards, mixed billing currencies.
- Baseline plan only: batching, date shifts and payment alternatives stay
  at the user's current behaviour — the portfolio question is *which card*,
  the optimizer (0007) remains the tool for the other levers.

`POST /portfolio` mirrors `/optimize` (cards + inline scenario or
`scenario_id`, `mode`, `top_singles`, `exhaustive_limit`). The pattern page
gets a "카드를 2장으로 나누면 더 이득일까?" section: an explicit button
(measured 0.1–8 s across the shipped presets), a routing table per card,
and a stale marker when the pattern changes. A negative improvement is
shown as "1장이 낫습니다" — an honest and common answer.

## Measured behaviour (shipped presets, 12 cards)

ai-household +61,500/yr (Air One + 국민행복), weekend-family +135,000/yr
(Mr.Life + My WE:SH), traveler +2,280/yr; the rest ≤ 0 — for kbpay-life the
floor case (−15,000 = the second card's annual fee) is reached exactly.

## Alternatives considered

- *Reusing `optimize` per pair with card_assignment flexibility*: exact but
  measured at ~42 s for one pair on a 9-item basket. Rejected as the
  interactive path; still available via `/optimize`.
- *A leaner trace-free evaluator for search*: a second evaluator is a
  silent-divergence risk; rejected (§52).
