# 0001 — Unresolved values and path-addressed assumptions

Status: accepted (Phase 2–3)

## Context

Extraction from issuer terms cannot always determine a material value (which
order a monthly count is applied in, how a shared limit is allocated, the exact
date basis, ...). ARCHITECTURE.md §4.3 and §24 forbid silently defaulting such
values and require that unresolved semantics block "verified" status while still
allowing exploratory evaluation under explicit, traceable assumptions.

## Decision

- Any material semantic field in the Surface DSL is `Resolved a`: either the
  value, or `{ unresolved: { reason, candidates } }`.
- The compiler rejects every unresolved value with a typed
  `unresolved_source_value` error carrying the spec path (ids, not indices:
  `benefits.online-shopping.limits.eligible_transactions.selection`).
- An assumption is `{ path, value, note }`. It applies only if that exact path is
  unresolved; assumptions pointing at resolved paths or values that do not parse
  for the field are `assumption_does_not_apply` errors. Applied assumptions are
  stored in the Core Program (`assumptions`) and the program's verification
  status becomes `assumption_based`.
- `verified` additionally requires that every material element (merchant groups,
  spend metrics, pools, benefits, fees) has at least one provenance entry with
  `status: verified` pointing at a source that carries a `content_hash`
  (a real snapshot, not a bare URL). Otherwise the status is
  `unverified_provenance`.

## Consequences

- No large `Assumption` ADT is needed; the same mechanism covers every field.
- Placeholder seed fixtures compile as `unverified_provenance` until Phase 7
  snapshots the official pages; the verified evaluator entry point refuses them.
