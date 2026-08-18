# 0004 — Seed fixture provenance status before source snapshots

Status: superseded by 0005 (Phase 7 snapshotted the sources and verified the fixtures)

## Context

ARCHITECTURE.md §56 asks for the minimum subset of 국민행복 and Simple Plan to
be encoded early "with source provenance placeholders clearly marked unverified
until the official pages are snapshotted".

## Decision

- `fixtures/cards/shinhan-happy.yaml` and `fixtures/cards/shinhan-simple-plan.yaml`
  cite the exact sentence each rule was derived from (`locator`) but carry
  `status: unverified`, and their sources have no `content_hash`. They therefore
  compile as `unverified_provenance`, and every golden file asserts that status
  (`expected_program_status`) so that flipping to `verified` in Phase 7 is a
  deliberate, visible change.
- Values that could not be read from the page text (annual fees) were taken
  from the product-information JSON the page itself loads
  (`getCardProductsInformation?entryId=…`); that endpoint is listed as a
  separate source so it can be snapshotted too.
- Foreign fee rates for Simple Plan are marked `PLACEHOLDER` in their locators
  and must be replaced by the issuer's overseas-fee notice before verification.
- Interpretations recorded in the fixtures (to be reviewed in Phase 7):
  - "통합 월 2회" is a per-service-area (per-rule) monthly count;
  - "거래 순서대로" is chronological selection *and* chronological pool allocation;
  - the benefit date basis is the usage (occurred) date; the previous-month
    metric uses the posted (매입) date for overseas transactions;
  - later-month cancellations are unspecified for 국민행복 (refused), and are
    clawbacks for Simple Plan.

## Consequences

The verified evaluator entry point refuses both seed cards until Phase 7;
golden tests use the exploratory entry point on purpose.
