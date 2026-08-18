"""CLI: python3 -m cardx.cli extract --source-dir fixtures/sources/<id> --card-id <id> [--replay file.json] [--api http://127.0.0.1:8080] --out fixtures/cards/drafts/<id>.draft.yaml"""
from __future__ import annotations

import argparse
import json
import os
import sys

from .compiler import ApiCompiler, NullCompiler
from .model import AnthropicModel, ReplayModel
from .pipeline import load_snapshot, run_pipeline, to_yaml


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(prog="cardx")
    sub = ap.add_subparsers(dest="cmd", required=True)
    ex = sub.add_parser("extract", help="draft a Surface DSL card from a snapshotted source")
    ex.add_argument("--source-dir", required=True, help="fixtures/sources/<source-id> (must contain metadata.json)")
    ex.add_argument("--card-id", required=True)
    ex.add_argument("--hint", default="", help="short human hint, e.g. the card name")
    ex.add_argument("--replay", help="JSON file with recorded model output(s) instead of calling the API")
    ex.add_argument("--model", default="claude-opus-5")
    ex.add_argument("--effort", default="high")
    ex.add_argument("--api", default=None, help="card-api base URL for compile feedback (omit to skip)")
    ex.add_argument("--max-repairs", type=int, default=2)
    ex.add_argument("--out", required=True)
    ex.add_argument("--record", help="write the raw model outputs to this JSON file (for replay)")
    args = ap.parse_args(argv)

    meta, raw = load_snapshot(args.source_dir)
    model = ReplayModel.from_file(args.replay) if args.replay else AnthropicModel(model=args.model, effort=args.effort)
    compiler = ApiCompiler(args.api) if args.api else NullCompiler()
    result = run_pipeline(meta=meta, raw=raw, card_id=args.card_id, card_hint=args.hint or args.card_id, model=model, compiler=compiler, max_repairs=args.max_repairs)

    os.makedirs(os.path.dirname(os.path.abspath(args.out)), exist_ok=True)
    with open(args.out, "w", encoding="utf-8") as f:
        f.write("# DRAFT — produced by the LLM extractor; NOT reviewed, NOT verified.\n")
        f.write("# Unresolved values need assumptions or a reviewer; every provenance entry is unverified.\n")
        f.write(to_yaml(result.draft))
    if args.record:
        with open(args.record, "w", encoding="utf-8") as f:
            json.dump(result.model_outputs, f, ensure_ascii=False, indent=2)

    r = result.report
    print(f"draft written to {args.out}")
    print(f"grounded excerpts: {r.grounded_excerpts}; dropped (not in snapshot): {len(r.dropped_excerpts)}")
    print(f"unresolved paths: {len(r.unresolved_paths)}")
    for p in r.unresolved_paths:
        print(f"  - {p}")
    for a in r.ambiguities:
        print(f"  ambiguity: {a}")
    fc = result.final_compile
    if fc is not None and compiler.__class__.__name__ != "NullCompiler":
        print(f"compile: {'ok' if fc.ok else 'failed'} status={fc.verification_status} errors={len(fc.errors)}")
        for e in fc.errors:
            print(f"  - {e.get('code')} at {e.get('path')}: {e.get('message')}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
