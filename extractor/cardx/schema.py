"""JSON schema the model must produce (structured outputs).

This is deliberately *narrower* than the Surface DSL: the model fills a fixed
extraction record; deterministic code (draft.py) turns it into Surface DSL.
Every material value has an "unknown"/null escape hatch that becomes an
`unresolved` marker in the draft — the model is told to use it rather than
guess. `additionalProperties: false` everywhere.
"""
from __future__ import annotations

from typing import Any


def _obj(props: dict[str, Any], required: list[str] | None = None) -> dict[str, Any]:
    return {
        "type": "object",
        "properties": props,
        "required": required if required is not None else list(props.keys()),
        "additionalProperties": False,
    }


def _nullable(t: dict[str, Any]) -> dict[str, Any]:
    return {"anyOf": [t, {"type": "null"}]}


EXCERPT = {"type": "string", "description": "Verbatim sentence(s) copied from the segments that support this value. Never paraphrase."}
SEGMENTS = {"type": "array", "items": {"type": "integer"}, "description": "Segment numbers the excerpt was copied from."}

EXTRACTION_SCHEMA: dict[str, Any] = _obj(
    {
        "card": _obj(
            {
                "display_name": {"type": "string"},
                "issuer": _nullable({"type": "string"}),
            }
        ),
        "annual_fee": _obj(
            {
                "amount_krw": _nullable({"type": "integer"}),
                "unresolved_reason": _nullable({"type": "string", "description": "Why the amount could not be read (e.g. rendered by script)."}),
                "excerpt": _nullable(EXCERPT),
                "segments": SEGMENTS,
            }
        ),
        "merchant_groups": {
            "type": "array",
            "items": _obj(
                {
                    "id": {"type": "string", "description": "kebab-case id, e.g. major-online-malls"},
                    "members": {"type": "array", "items": {"type": "string"}, "description": "kebab-case merchant ids, e.g. coupang, ssg, lotteon"},
                    "excerpt": EXCERPT,
                    "segments": SEGMENTS,
                }
            ),
        },
        "date_basis": _obj(
            {
                "value": {"type": "string", "enum": ["occurred_date", "posted_date", "unknown"], "description": "Which date decides a purchase's month and order for benefits: usage/approval date (occurred_date) or 매입일 (posted_date). unknown unless stated."},
                "excerpt": _nullable(EXCERPT),
                "segments": SEGMENTS,
            }
        ),
        "spend_metric": _nullable(
            _obj(
                {
                    "window": {"type": "string", "enum": ["previous_calendar_month", "current_calendar_month", "unknown"]},
                    "overseas_date_basis": {"type": "string", "enum": ["occurred_date", "posted_date", "settled_date", "unknown"]},
                    "excluded_categories": {"type": "array", "items": {"type": "string"}, "description": "kebab/snake-case category ids such as taxes, utilities, national_insurance"},
                    "excerpt": EXCERPT,
                    "segments": SEGMENTS,
                }
            )
        ),
        "shared_pool": _nullable(
            _obj(
                {
                    "tiers": {
                        "type": "array",
                        "items": _obj(
                            {
                                "min_krw": {"type": "integer"},
                                "max_krw": _nullable({"type": "integer"}),
                                "value_krw": {"type": "integer"},
                            }
                        ),
                    },
                    "allocation": {"type": "string", "enum": ["by_transaction_chronology", "unknown"]},
                    "excerpt": EXCERPT,
                    "segments": SEGMENTS,
                }
            )
        ),
        "benefits": {
            "type": "array",
            "items": _obj(
                {
                    "id": {"type": "string"},
                    "display_name": {"type": "string"},
                    "merchant_group": _nullable({"type": "string", "description": "id from merchant_groups, if eligibility is a merchant list"}),
                    "categories": {"type": "array", "items": {"type": "string"}, "description": "merchant categories (업종) if eligibility is category-based"},
                    "geography": {"type": "string", "enum": ["domestic", "overseas", "any"]},
                    "direct_channel_only": {"type": "boolean", "description": "true when only direct official-site/app card payments qualify (Pay wallets / app stores excluded)"},
                    "requires_recurring": {"type": "boolean"},
                    "reward_percentage": _nullable({"type": "number", "description": "0.05 for 5%"}),
                    "reward_fixed_krw": _nullable({"type": "integer"}),
                    "reward_unresolved_reason": _nullable({"type": "string"}),
                    "per_transaction_cap_krw": _nullable({"type": "integer"}),
                    "monthly_count": _nullable({"type": "integer"}),
                    "selection": {"type": "string", "enum": ["chronological", "unknown", "not_applicable"], "description": "How the monthly count is applied. Use unknown unless the source states the order."},
                    "consumes_shared_pool": {"type": "boolean"},
                    "excerpt": EXCERPT,
                    "segments": SEGMENTS,
                }
            ),
        },
        "foreign_fees": _nullable(
            _obj(
                {
                    "brand_rate": _nullable({"type": "number"}),
                    "issuer_rate": _nullable({"type": "number"}),
                    "excerpt": EXCERPT,
                    "segments": SEGMENTS,
                }
            )
        ),
        "cancellation": _obj(
            {
                "same_month": {"type": "string", "enum": ["restore_original_period", "clawback_in_reversal_period", "unknown"]},
                "later_month": {"type": "string", "enum": ["restore_original_period", "clawback_in_reversal_period", "unknown"]},
                "excerpt": _nullable(EXCERPT),
                "segments": SEGMENTS,
            }
        ),
        "unmodeled": {
            "type": "array",
            "items": _obj({"id": {"type": "string"}, "summary": {"type": "string"}, "excerpt": EXCERPT, "segments": SEGMENTS}),
            "description": "Clauses that matter but do not fit the record (vouchers, grace periods, transit lag, financing).",
        },
        "ambiguities": {"type": "array", "items": {"type": "string"}, "description": "Anything the source leaves ambiguous, in one sentence each."},
    }
)
