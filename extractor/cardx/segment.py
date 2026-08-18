"""Deterministic segmentation of a snapshot into numbered text segments.

Segments give the model stable locators ("segment 42") and give the grounding
step a place to look for excerpts. HTML is reduced to text with the same
strip rules as `extractor/snapshot.py`.
"""
from __future__ import annotations

import html
import re
from dataclasses import dataclass


@dataclass(frozen=True)
class Segment:
    index: int
    text: str


_BLOCK_END = re.compile(r"</(p|li|div|tr|h\d|dt|dd|th|td|section|article)>", re.I)


def html_to_lines(raw: str) -> list[str]:
    s = re.sub(r"<script.*?</script>", "", raw, flags=re.S | re.I)
    s = re.sub(r"<style.*?</style>", "", s, flags=re.S | re.I)
    s = re.sub(r"<br\s*/?>", "\n", s, flags=re.I)
    s = _BLOCK_END.sub("\n", s)
    s = re.sub(r"<[^>]+>", "", s)
    s = html.unescape(s)
    s = s.replace(" ", " ")
    lines = [re.sub(r"[ \t\r]+", " ", line).strip() for line in s.split("\n")]
    return [line for line in lines if line]


def segment_text(raw: str, *, is_html: bool = True, min_chars: int = 2) -> list[Segment]:
    """Split a document into short, numbered segments (one per line/list item)."""
    lines = html_to_lines(raw) if is_html else [line.strip() for line in raw.splitlines() if line.strip()]
    segments: list[Segment] = []
    for line in lines:
        # drop template placeholders like {{=$data.x}} and pure navigation noise
        if line.startswith("{{=") or len(line) < min_chars:
            continue
        segments.append(Segment(len(segments) + 1, line))
    return segments


def normalize_for_match(s: str) -> str:
    """Whitespace-insensitive form, mirroring CardEngine.Provenance.Verify."""
    return re.sub(r"\s+", "", s.replace(" ", ""))


def excerpt_present(document_text: str, excerpt: str) -> bool:
    e = normalize_for_match(excerpt)
    return bool(e) and e in normalize_for_match(document_text)


def render_segments(segments: list[Segment]) -> str:
    return "\n".join(f"[{s.index}] {s.text}" for s in segments)
