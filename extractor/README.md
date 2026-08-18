# extractor — LLM-assisted source → Surface DSL drafts

Phase 13 prototype (ARCHITECTURE.md §26–§27, §51). Python 3.11+, standard
library only; the official `anthropic` SDK is imported lazily and needed only
for live extraction.

```text
official page  --snapshot.py-->  fixtures/sources/<id>/{snapshot.html, metadata.json}
                 |
                 v  cardx.segment    (deterministic: numbered text segments)
                 v  cardx.model      (Claude via structured outputs, or a replay file)
                 v  cardx.draft      (deterministic mapping → Surface DSL; grounds every excerpt;
                 |                    unknown → `unresolved`; provenance always `unverified`)
                 v  cardx.compiler   (asks card-api /cards/compile; typed errors go back to the model
                 |                    for at most N structural repairs; unresolved values are not "errors")
                 v  fixtures/cards/drafts/<id>.draft.yaml
```

What the model may do: identify benefit sections, fees, rates, caps, counts,
tiers, exclusions, date bases, eligible merchants/channels; attach excerpts;
flag ambiguities. What it can never do here: calculate money, resolve an
ambiguity silently, mark anything verified, execute anything. Its output is a
fixed JSON record (`cardx/schema.py`, `additionalProperties: false`), and the
source text is presented as untrusted data.

## Usage

Snapshot a source (network I/O happens only here):

```sh
python3 extractor/snapshot.py shinhan-happy-page "https://www.shinhancard.com/pconts/html/card/apply/credit/1200235_2207.html"
```

Draft with a live model (needs `pip install anthropic` and credentials —
`ANTHROPIC_API_KEY` or `ant auth login`; default model `claude-opus-5`):

```sh
cabal run card-api &                     # for compile feedback (optional)
PYTHONPATH=extractor python3 -m cardx.cli extract \
  --source-dir fixtures/sources/shinhan-happy-page --card-id shinhan-happy-draft \
  --hint "신한카드 국민행복" --api http://127.0.0.1:8080 \
  --record extractor/fixtures/shinhan-happy.extraction.json \
  --out fixtures/cards/drafts/shinhan-happy.draft.yaml
```

Replay a recorded model output (offline, reproducible — this is what the tests
and the committed draft use):

```sh
PYTHONPATH=extractor python3 -m cardx.cli extract \
  --source-dir fixtures/sources/shinhan-happy-page --card-id shinhan-happy-draft \
  --replay extractor/fixtures/shinhan-happy.extraction.json \
  --out fixtures/cards/drafts/shinhan-happy.draft.yaml
```

Tests: `python3 -m unittest discover -s extractor/tests -t extractor`
(or `make test-extractor`).

## Status of the committed draft

`fixtures/cards/drafts/shinhan-happy.draft.yaml` was produced from
`extractor/fixtures/shinhan-happy.extraction.json`, a **hand-authored record in
the model's output schema** (no API credentials were available in the
authoring environment, so it is not a live model transcript). Every excerpt in
it is grounded in the snapshot; the draft compiles down to exactly one
unresolved value (the annual fee, which the static page does not contain) and
is exercised by the engine test `CardEngine.DraftSpec`: it needs an explicit
assumption to compile, is then `assumption_based`, is refused by verified
evaluation, and reproduces the hand-authored 국민행복 program on the G1 ledger.
