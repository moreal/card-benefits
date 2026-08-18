# 0015 — Card program versions and run persistence

Status: accepted (ARCHITECTURE.md §25, §36, §49)

## Context

Every result already names the `card_program_version` (the Surface spec hash)
it was computed against, but older specs were not addressable and runs were
not kept anywhere. Reproducing "why did the comparison say X last week" needs
both.

## Decision

Versions

- `card.effective_from` / `card.effective_until` (dates, optional) describe the
  window in which a spec's terms apply; they are carried into
  `ProgramVersion` and are part of the spec hash.
- `fixtures/cards/*.yaml` are the current versions; `fixtures/cards/archive/*.yaml`
  are earlier versions of the same card ids (the first archived version is the
  2026-08-18 pre-verification 국민행복 spec, kept as-is with its
  `unverified` statuses). The catalog loads both.
- `GET /cards/:id/versions` lists every version (hash, current flag, effective
  window, verification status, snapshot ids, file); `GET /cards/:id/versions/:hash`
  returns that version's Surface spec and compiled program. Version identity is
  the hash, never a mutable "latest" pointer.

Persistence

- SQLite via `sqlite-simple`; path from `CARD_DB_PATH` (default `:memory:`, so
  the API needs no filesystem setup). Tables: `card_versions`,
  `source_snapshots`, `scenarios` (upserted at start-up from the catalog) and
  `runs` (one row per evaluation / comparison / optimisation / range analysis:
  engine version, the card program versions used, the request, a small
  summary and the full result JSON). Results returned by the API carry the
  `run_id`; `GET /runs` and `GET /runs/:id` read them back.
- The store is write-behind of the engine: nothing in it participates in a
  calculation, and the engine library does not depend on it.

## Consequences

Old results can be re-derived from a specific version + scenario; the current
catalog cannot silently rewrite history because archived versions are hashed
files under version control. Drafts (non-compiling specs) are addressable by
the hash of their Surface spec.
