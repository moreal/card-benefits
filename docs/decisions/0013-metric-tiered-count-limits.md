# 0013 — Count limits that depend on a spend metric

Status: accepted (Phase 14, extension E — needed by 신한카드 Point Plan)

## Context

Point Plan's 주말 외식비 적립 is limited to 2 transactions per month below
₩400,000 of previous-month spend and 5 above. Counts were fixed integers.

## Decision

`max_count` may be an integer or `{tiered: {metric, tiers: [{min_inclusive,
max_exclusive, count}]}}` with the same bracket rules as capacity tiers
(billing-currency bounds, contiguous, open-ended; below the first bracket:
0). The count is resolved when a period opens, from the same metric values
that size pools, and reported in the selection trace (`limit`).

## Consequences

Tier machinery is now shared by pool capacity, rates and counts; a fourth
tiered quantity would reuse the same validation.
