# fixtures

```text
sources/    official source snapshots (HTML/PDF + metadata with content hashes)
cards/      hand-authored Surface DSL card programs (YAML)
ledgers/    synthetic transaction ledgers used by golden tests
scenarios/  spend scenarios (Scenario DSL)
golden/     expected evaluations / traces for golden scenarios
```

All ledgers are synthetic. Never commit real personal transaction data.
Generated source snapshots are kept separate from hand-authored DSL.
