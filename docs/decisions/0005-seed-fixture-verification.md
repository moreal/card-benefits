# 0005 — Seed fixture verification against source snapshots

Status: accepted (Phase 7)

## Context

ARCHITECTURE.md §28 lists the steps before a seed fixture may be called
verified: fetch the official source, save the snapshot, encode provenance for
every material rule, compile without unresolved semantics, hand-calculate
golden scenarios, pass golden and property tests, inspect traces.

## Decision

- Sources are snapshotted by `extractor/snapshot.py` (stdlib only) into
  `fixtures/sources/<source-id>/` as raw bytes plus `metadata.json` (URL,
  UTC fetch time, `sha256:` content hash, content type, size). A derived
  `snapshot.txt` is kept for human review only. Five snapshots exist:
  both product pages, both product-information JSON responses (annual fees),
  and the issuer's overseas-fee guide.
- Every material provenance entry now carries a verbatim `excerpt`.
  `CardEngine.Provenance.Verify` checks (a) each source's snapshot hash, (b)
  that each `verified` entry's excerpt occurs in its snapshot (HTML stripped,
  whitespace-insensitive), and (c) any `excerpt_hash`. The engine test suite
  runs this for both seed cards, so a fixture cannot claim `verified` for text
  that is not in the snapshot; tampering with a snapshot fails the tests.
- Both seed programs compile as `verified`; golden files assert that status.
- Interpretations that go beyond the literal source (recorded so a reviewer
  can disagree with a specific line):
  - 국민행복 "통합 월 2회" is a per-service-area (per-rule) monthly count;
    "거래 순서대로" is chronological selection *and* chronological pool
    allocation; the benefit date basis is the usage (occurred) date; the
    previous-month metric uses the posted (매입) date for overseas usage;
    later-month cancellations are unspecified (refused); the card is encoded
    as the 해외겸용 VISA variant (annual fee 0 for both variants; brand code 2 =
    VISA per the site's own `card-default-2024.js`).
  - Simple Plan is encoded as the Mastercard variant (annual fee 18,000; the
    국내전용 variant, 15,000 and no overseas discount, is listed as an
    unmodeled clause); cancellations claw back in the reversal's month.
  - Overseas billing: the issuer's formula bills USD × (1 + brand fee) × rate
    plus 0.18% × USD × rate. This model keeps `billed_amount` as the pre-fee
    KRW amount and both fees as separate costs on that base; rewards use that
    base too. The only difference from the issuer's presentation is whether the
    1% brand fee is inside or outside "billed_amount" (documented as an
    unmodeled clause on both cards).
  - The overseas-fee source is the corporate-site guide page (the personal-site
    guide is JavaScript-rendered and not fetchable as static HTML); it states
    the issuer-wide formula.

## Consequences

`evaluateVerified` accepts both seed cards. If either official page changes,
re-running `extractor/snapshot.py` produces a new hash; the fixture then fails
`SnapshotHashMismatch` until it is re-reviewed — the "outdated source" state of
ARCHITECTURE.md §47 is thus detectable rather than silent.
