"""Pipeline: snapshot -> segments -> model -> draft -> compile feedback -> draft file.

Invariants:
- the model never sees anything but the source segments and typed errors;
- the draft carries `status: unverified` provenance and `unresolved` values;
- the pipeline never writes `status: verified` and never promotes a card.
"""
from __future__ import annotations

import json
import os
from dataclasses import dataclass, field
from typing import Any

from .compiler import Compiler, CompileOutcome, NullCompiler
from .draft import DraftReport, build_draft
from .model import Model
from .segment import render_segments, segment_text


@dataclass
class PipelineResult:
    draft: dict[str, Any]
    report: DraftReport
    compile_outcomes: list[CompileOutcome] = field(default_factory=list)
    model_outputs: list[dict[str, Any]] = field(default_factory=list)

    @property
    def final_compile(self) -> CompileOutcome | None:
        return self.compile_outcomes[-1] if self.compile_outcomes else None


def load_snapshot(source_dir: str) -> tuple[dict[str, Any], str]:
    with open(os.path.join(source_dir, "metadata.json"), encoding="utf-8") as f:
        meta = json.load(f)
    raw_path = os.path.join(source_dir, os.path.basename(meta["snapshot_path"]))
    with open(raw_path, "rb") as f:
        raw = f.read().decode("utf-8-sig", errors="replace")
    return meta, raw


def run_pipeline(
    *,
    meta: dict[str, Any],
    raw: str,
    card_id: str,
    card_hint: str,
    model: Model,
    compiler: Compiler | None = None,
    max_repairs: int = 2,
) -> PipelineResult:
    compiler = compiler or NullCompiler()
    is_html = "html" in (meta.get("content_type") or "") or meta.get("snapshot_path", "").endswith(".html")
    segments = segment_text(raw, is_html=is_html)
    document_text = "\n".join(s.text for s in segments) if is_html else raw
    record = model.extract(card_hint, render_segments(segments))
    outputs = [record]
    draft, report = build_draft(record, card_id=card_id, source=meta, document_text=document_text)
    outcomes = [compiler.compile(draft)]
    repairs = 0
    while outcomes[-1].structural_errors and repairs < max_repairs:
        repairs += 1
        record = model.repair(json.dumps(outcomes[-1].structural_errors, ensure_ascii=False, indent=1))
        outputs.append(record)
        draft, report = build_draft(record, card_id=card_id, source=meta, document_text=document_text)
        outcomes.append(compiler.compile(draft))
    assert_never_verified(draft)
    return PipelineResult(draft=draft, report=report, compile_outcomes=outcomes, model_outputs=outputs)


def assert_never_verified(draft: dict[str, Any]) -> None:
    """Defence in depth: a draft must not contain verified provenance."""

    def walk(node: Any) -> None:
        if isinstance(node, dict):
            if node.get("status") == "verified":
                raise AssertionError("extractor produced verified provenance")
            for v in node.values():
                walk(v)
        elif isinstance(node, list):
            for v in node:
                walk(v)

    walk(draft)


def to_yaml(doc: dict[str, Any]) -> str:
    """Minimal YAML emitter (stdlib only) for the draft: block style, quoted strings."""

    def q(s: str) -> str:
        return json.dumps(s, ensure_ascii=False)

    def emit(node: Any, indent: int) -> list[str]:
        pad = "  " * indent
        lines: list[str] = []
        if isinstance(node, dict):
            for k, v in node.items():
                if isinstance(v, (dict, list)) and v:
                    lines.append(f"{pad}{k}:")
                    lines.extend(emit(v, indent + 1))
                else:
                    lines.append(f"{pad}{k}: {scalar(v)}")
        elif isinstance(node, list):
            for item in node:
                if isinstance(item, (dict, list)) and item:
                    sub = emit(item, indent + 1)
                    first = sub[0].strip()
                    lines.append(f"{pad}- {first}")
                    lines.extend(sub[1:])
                else:
                    lines.append(f"{pad}- {scalar(item)}")
        return lines

    def scalar(v: Any) -> str:
        if v is None:
            return "null"
        if isinstance(v, bool):
            return "true" if v else "false"
        if isinstance(v, (int, float)):
            return repr(v)
        if isinstance(v, dict) and not v:
            return "{}"
        if isinstance(v, list) and not v:
            return "[]"
        return q(str(v))

    return "\n".join(emit(doc, 0)) + "\n"
