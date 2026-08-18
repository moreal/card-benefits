"""Compiler feedback: ask the engine (via card-api) whether the draft compiles.

The extractor never compiles or evaluates anything itself; it only relays the
engine's typed errors back to the model for structural repairs.
"""
from __future__ import annotations

import json
import urllib.error
import urllib.request
from dataclasses import dataclass
from typing import Any, Protocol


@dataclass
class CompileOutcome:
    ok: bool
    verification_status: str | None
    errors: list[dict[str, Any]]

    @property
    def structural_errors(self) -> list[dict[str, Any]]:
        """Errors the model can fix by re-reading the source (shape/reference), as
        opposed to `unresolved_source_value`, which is the *correct* outcome for
        genuinely unstated semantics."""
        return [e for e in self.errors if e.get("code") not in ("unresolved_source_value",)]


class Compiler(Protocol):
    def compile(self, surface: dict[str, Any]) -> CompileOutcome: ...


class NullCompiler:
    """No engine available: report nothing (used in tests / offline)."""

    def compile(self, surface: dict[str, Any]) -> CompileOutcome:
        return CompileOutcome(ok=True, verification_status=None, errors=[])


@dataclass
class ApiCompiler:
    base_url: str = "http://127.0.0.1:8080"

    def compile(self, surface: dict[str, Any]) -> CompileOutcome:
        req = urllib.request.Request(
            f"{self.base_url}/cards/compile",
            data=json.dumps({"spec": surface}).encode("utf-8"),
            headers={"Content-Type": "application/json"},
        )
        try:
            with urllib.request.urlopen(req, timeout=60) as resp:
                body = json.loads(resp.read())
        except urllib.error.HTTPError as e:
            body = json.loads(e.read())
        if body.get("status") == "compiled":
            return CompileOutcome(ok=True, verification_status=body.get("verification_status"), errors=[])
        return CompileOutcome(ok=False, verification_status=None, errors=body.get("errors") or [body.get("error") or {"code": "unknown", "message": str(body)}])
