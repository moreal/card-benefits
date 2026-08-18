# 0008 — Extractor boundary

Status: accepted (Phase 13)

## Context

ARCHITECTURE.md §26–§27 and §51: an LLM may help translate terms into the
Surface DSL but must never be part of the money path, must not resolve
ambiguity silently, must not mark its own output verified, and must treat
issuer pages as untrusted input.

## Decision

- The model fills a **fixed extraction record** (JSON schema with
  `additionalProperties: false`, enforced by the API's structured outputs),
  not the Surface DSL itself. Every material value has an `unknown`/null
  escape hatch; deterministic code (`cardx/draft.py`) maps the record to the
  Surface DSL and turns unknowns into `unresolved` markers.
- **Grounding**: every excerpt the model returns is checked against the
  snapshot text (same whitespace-insensitive rule as
  `CardEngine.Provenance.Verify`); excerpts that are not found are dropped and
  the provenance entry says so. Provenance is always `unverified`; the pipeline
  asserts that no `verified` status can appear in a draft.
- **Compiler feedback loop**: the draft is sent to `POST /cards/compile`;
  typed errors other than `unresolved_source_value` are returned to the model
  for at most two repair rounds. Unresolved values are the *expected* outcome
  for unstated semantics and are not repaired.
- The compiler no longer cascades a `missing_date_basis_for_chronological_rule`
  error when the card's date basis is present but unresolved — one cause, one
  error — which keeps drafts' error lists actionable.
- Live extraction uses the official Anthropic SDK (`claude-opus-5`, adaptive
  thinking, effort `high`, structured outputs); a replay backend feeds recorded
  outputs through the identical pipeline for tests and reproducibility.
- Drafts live in `fixtures/cards/drafts/` (not loaded by the API catalog) and
  move to `fixtures/cards/` only after a human review adds verified excerpts —
  the same review the seed cards went through (decision 0005).

## Consequences

- The committed draft is reproducible offline and is checked by the engine
  test suite; a real model run needs credentials and is a one-command change.
- The extractor cannot promote a card: verification stays a review step backed
  by snapshot hashes and excerpt checks.
