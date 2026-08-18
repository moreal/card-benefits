"""Model backends: the Anthropic SDK (structured outputs) or a replay file.

The replay backend makes the whole pipeline testable offline and reproducible:
a recorded model output is fed through the same deterministic mapping.
"""
from __future__ import annotations

import json
from dataclasses import dataclass, field
from typing import Any, Protocol

from .prompt import SYSTEM_PROMPT, repair_prompt, user_prompt
from .schema import EXTRACTION_SCHEMA


class Model(Protocol):
    def extract(self, card_hint: str, segments_text: str) -> dict[str, Any]: ...

    def repair(self, errors_json: str) -> dict[str, Any]: ...


@dataclass
class ReplayModel:
    """Returns pre-recorded outputs (first call = extract, later calls = repairs)."""

    outputs: list[dict[str, Any]]
    calls: int = 0

    def extract(self, card_hint: str, segments_text: str) -> dict[str, Any]:
        return self._next()

    def repair(self, errors_json: str) -> dict[str, Any]:
        return self._next()

    def _next(self) -> dict[str, Any]:
        if self.calls >= len(self.outputs):
            raise RuntimeError("replay exhausted")
        out = self.outputs[self.calls]
        self.calls += 1
        return out

    @classmethod
    def from_file(cls, path: str) -> "ReplayModel":
        with open(path, encoding="utf-8") as f:
            data = json.load(f)
        return cls(data if isinstance(data, list) else [data])


@dataclass
class AnthropicModel:
    """Claude via the official SDK with a JSON-schema constrained output.

    Thinking is adaptive by default on claude-opus-5; the schema is enforced
    server-side, so the response is always a single JSON text block.
    """

    model: str = "claude-opus-5"
    max_tokens: int = 16000
    effort: str = "high"
    _messages: list[dict[str, Any]] = field(default_factory=list)
    _client: Any = None
    last_usage: dict[str, Any] | None = None

    def _get_client(self) -> Any:
        if self._client is None:
            import anthropic  # imported lazily so replay mode needs no SDK

            self._client = anthropic.Anthropic()
        return self._client

    def _call(self) -> dict[str, Any]:
        client = self._get_client()
        response = client.messages.create(
            model=self.model,
            max_tokens=self.max_tokens,
            system=SYSTEM_PROMPT,
            messages=self._messages,
            output_config={"effort": self.effort, "format": {"type": "json_schema", "schema": EXTRACTION_SCHEMA}},
        )
        if response.stop_reason == "refusal":
            details = getattr(response, "stop_details", None)
            raise RuntimeError(f"model refused: {getattr(details, 'category', None)} {getattr(details, 'explanation', '')}")
        text = next(b.text for b in response.content if b.type == "text")
        self.last_usage = {"input_tokens": response.usage.input_tokens, "output_tokens": response.usage.output_tokens, "model": response.model}
        # keep the turn for repair rounds
        self._messages.append({"role": "assistant", "content": text})
        return json.loads(text)

    def extract(self, card_hint: str, segments_text: str) -> dict[str, Any]:
        self._messages = [{"role": "user", "content": user_prompt(card_hint, segments_text)}]
        return self._call()

    def repair(self, errors_json: str) -> dict[str, Any]:
        self._messages.append({"role": "user", "content": repair_prompt(errors_json)})
        return self._call()
