"""LLM-assisted extraction of card terms into Surface DSL drafts (ARCHITECTURE.md §26–§27).

The LLM proposes; deterministic code maps its schema-constrained output to the
Surface DSL, grounds every excerpt against the snapshot, and asks the engine's
compiler for feedback. Nothing here calculates money and nothing here can mark
a card verified.
"""

__all__ = ["segment", "schema", "prompt", "model", "draft", "compiler", "pipeline"]
