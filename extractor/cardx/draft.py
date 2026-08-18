"""Deterministic mapping: extraction record -> Surface DSL draft (dict).

Grounding: every excerpt is checked against the snapshot text; excerpts that
are not found are dropped and noted, and the provenance stays `unverified`.
Unknown values become `unresolved` markers. The result is a *draft* — the
mapper has no way to emit `status: verified`.
"""
from __future__ import annotations

import re
from dataclasses import dataclass, field
from typing import Any

from .segment import excerpt_present


@dataclass
class DraftReport:
    grounded_excerpts: int = 0
    dropped_excerpts: list[str] = field(default_factory=list)
    unresolved_paths: list[str] = field(default_factory=list)
    ambiguities: list[str] = field(default_factory=list)


def _slug(s: str) -> str:
    s = re.sub(r"[^a-z0-9]+", "-", s.lower()).strip("-")
    return s or "item"


def _unresolved(reason: str, candidates: list[str] | None = None) -> dict[str, Any]:
    u: dict[str, Any] = {"reason": reason}
    if candidates:
        u["candidates"] = candidates
    return {"unresolved": u}


class Mapper:
    def __init__(self, source_id: str, document_text: str, report: DraftReport):
        self.source_id = source_id
        self.document_text = document_text
        self.report = report

    def provenance(self, locator: str, excerpt: str | None, segments: list[int] | None = None) -> list[dict[str, Any]]:
        loc = locator + (f" (segments {', '.join(map(str, segments))})" if segments else "")
        entry: dict[str, Any] = {"source_id": self.source_id, "locator": loc, "status": "unverified"}
        if excerpt:
            if excerpt_present(self.document_text, excerpt):
                entry["excerpt"] = excerpt
                self.report.grounded_excerpts += 1
            else:
                self.report.dropped_excerpts.append(excerpt)
                entry["locator"] = loc + " — model excerpt not found in snapshot; dropped"
        return [entry]


def build_draft(record: dict[str, Any], *, card_id: str, source: dict[str, Any], document_text: str) -> tuple[dict[str, Any], DraftReport]:
    """`source` is the snapshot metadata (id, url, fetched_at, content_hash, snapshot_path, content_type)."""
    report = DraftReport(ambiguities=list(record.get("ambiguities") or []))
    m = Mapper(source["source_id"], document_text, report)
    card = record["card"]

    doc: dict[str, Any] = {
        "dsl_version": 1,
        "card": {
            "id": card_id,
            "display_name": card["display_name"],
            "billing_currency": "KRW",
            "timezone": "+09:00",
        },
        "sources": [
            {
                "id": source["source_id"],
                "url": source["url"],
                "fetched_at": source.get("fetched_at"),
                "content_hash": source.get("content_hash"),
                "snapshot_path": source.get("snapshot_path"),
                "content_type": source.get("content_type"),
                "note": "Snapshot taken by extractor/snapshot.py; draft produced by the LLM extractor and NOT reviewed.",
            }
        ],
        "notes": "DRAFT produced by the LLM extractor. Every provenance entry is unverified until a reviewer confirms it; unresolved values need assumptions or review.",
    }
    if card.get("issuer"):
        doc["card"]["issuer"] = card["issuer"]

    # cancellation policy
    canc = record.get("cancellation") or {}
    rp: dict[str, Any] = {}
    for key, field_name in (("same_month", "same_period"), ("later_month", "later_period")):
        v = canc.get(key)
        if v and v != "unknown":
            rp[field_name] = v
    if rp:
        doc["card"]["reversal_policy"] = rp
        doc["card"]["provenance"] = m.provenance("cancellation", canc.get("excerpt"), canc.get("segments"))

    # merchant groups
    groups = []
    for g in record.get("merchant_groups") or []:
        groups.append(
            {
                "id": _slug(g["id"]),
                "members": [_slug(x) for x in g.get("members") or []],
                "provenance": m.provenance("merchant group", g.get("excerpt"), g.get("segments")),
            }
        )
    if groups:
        doc["merchant_groups"] = groups
    group_ids = {g["id"] for g in groups}

    # spend metric
    metric_id = None
    sm = record.get("spend_metric")
    if sm:
        metric_id = "previous-month-eligible-spend"
        window = sm.get("window")
        basis = sm.get("overseas_date_basis")
        metric: dict[str, Any] = {
            "id": metric_id,
            "window": window if window and window != "unknown" else _unresolved("window not stated", ["previous_calendar_month"]),
            "domestic_date_basis": "occurred_date",
            "overseas_date_basis": basis if basis and basis != "unknown" else _unresolved("overseas date basis not stated", ["posted_date", "occurred_date"]),
            "provenance": m.provenance("previous-month spend", sm.get("excerpt"), sm.get("segments")),
        }
        if not (window and window != "unknown"):
            report.unresolved_paths.append(f"spend_metrics.{metric_id}.window")
        if not (basis and basis != "unknown"):
            report.unresolved_paths.append(f"spend_metrics.{metric_id}.overseas_date_basis")
        excl = [c for c in (sm.get("excluded_categories") or []) if c]
        if excl:
            metric["exclude"] = {"any_of": [{"category": _slug(c).replace("-", "_")} for c in excl]}
        doc["spend_metrics"] = [metric]

    # shared pool
    pool_id = None
    sp = record.get("shared_pool")
    if sp:
        pool_id = "integrated-discount"
        tiers = sp.get("tiers") or []
        if tiers and metric_id:
            capacity: Any = {
                "tiered": {
                    "metric": metric_id,
                    "tiers": [
                        {k: v for k, v in (("min_inclusive", {"KRW": t["min_krw"]}), ("max_exclusive", {"KRW": t["max_krw"]} if t.get("max_krw") is not None else None), ("value", {"KRW": t["value_krw"]})) if v is not None}
                        for t in tiers
                    ],
                }
            }
        else:
            capacity = _unresolved("pool capacity tiers not extractable" if not tiers else "tiers refer to a spend metric that was not extracted")
            report.unresolved_paths.append(f"benefit_pools.{pool_id}.capacity")
        alloc = sp.get("allocation")
        pool: dict[str, Any] = {
            "id": pool_id,
            "period": "calendar_month",
            "capacity": capacity,
            "allocation": alloc if alloc and alloc != "unknown" else _unresolved("allocation order across rules not stated", ["by_transaction_chronology"]),
            "provenance": m.provenance("shared limit", sp.get("excerpt"), sp.get("segments")),
        }
        if not (alloc and alloc != "unknown"):
            report.unresolved_paths.append(f"benefit_pools.{pool_id}.allocation")
        doc["benefit_pools"] = [pool]

    # benefits
    benefits = []
    for b in record.get("benefits") or []:
        bid = _slug(b["id"])
        conds: list[dict[str, Any]] = []
        mg = b.get("merchant_group")
        if mg:
            gid = _slug(mg)
            if gid in group_ids:
                conds.append({"merchant_group": gid})
            else:
                conds.append({"merchant_group": gid})  # reference validation will flag it
        cats = [c for c in (b.get("categories") or []) if c]
        if cats:
            cat_preds = [{"category": _slug(c).replace("-", "_")} for c in cats]
            conds.append(cat_preds[0] if len(cat_preds) == 1 else {"any_of": cat_preds})
        geo = b.get("geography")
        if geo in ("domestic", "overseas"):
            conds.append({"geography": geo})
        if b.get("direct_channel_only"):
            conds.append({"channel": "direct_card"})
        if b.get("requires_recurring"):
            conds.append({"attribute": "recurring"})
        when: Any = conds[0] if len(conds) == 1 else ({"all_of": conds} if conds else {"all_of": []})

        if b.get("reward_percentage") is not None:
            reward: Any = {"percentage_off": b["reward_percentage"]}
        elif b.get("reward_fixed_krw") is not None:
            reward = {"fixed_discount": {"KRW": b["reward_fixed_krw"]}}
        else:
            reward = _unresolved(b.get("reward_unresolved_reason") or "reward not extractable")
            report.unresolved_paths.append(f"benefits.{bid}.reward")

        benefit: dict[str, Any] = {"id": bid, "display_name": b.get("display_name") or bid, "when": when, "reward": reward}
        limits: dict[str, Any] = {}
        if b.get("per_transaction_cap_krw") is not None:
            limits["per_transaction_reward"] = {"KRW": b["per_transaction_cap_krw"]}
        if b.get("monthly_count") is not None:
            sel = b.get("selection")
            limits["eligible_transactions"] = {
                "period": "calendar_month",
                "max_count": b["monthly_count"],
                "selection": sel if sel in ("chronological",) else _unresolved("the source states a monthly count but not which transactions are selected", ["chronological", "highest_transaction_amount"]),
            }
            if sel not in ("chronological",):
                report.unresolved_paths.append(f"benefits.{bid}.limits.eligible_transactions.selection")
        if limits:
            benefit["limits"] = limits
        if b.get("consumes_shared_pool") and pool_id:
            benefit["consumes_pool"] = pool_id
        benefit["provenance"] = m.provenance(f"benefit {bid}", b.get("excerpt"), b.get("segments"))
        benefits.append(benefit)
    if benefits:
        doc["benefits"] = benefits

    # date basis for benefit ordering / period bucketing
    db = record.get("date_basis") or {}
    dbv = db.get("value")
    if dbv in ("occurred_date", "posted_date"):
        doc["card"]["date_basis"] = dbv
        doc["card"].setdefault("provenance", [])
        doc["card"]["provenance"] = doc["card"].get("provenance", []) + m.provenance("date basis", db.get("excerpt"), db.get("segments"))
    elif any(bb.get("limits", {}).get("eligible_transactions", {}).get("selection") == "chronological" for bb in benefits):
        doc["card"]["date_basis"] = _unresolved("date basis for ordering/period bucketing not stated by the source", ["occurred_date", "posted_date"])
        report.unresolved_paths.append("card.date_basis")

    # fees
    fees = []
    af = record.get("annual_fee") or {}
    if af.get("amount_krw") is not None:
        fees.append({"id": "annual-fee", "kind": "annual_fee", "amount": {"KRW": af["amount_krw"]}, "provenance": m.provenance("annual fee", af.get("excerpt"), af.get("segments"))})
    else:
        fees.append({"id": "annual-fee", "kind": "annual_fee", "amount": _unresolved(af.get("unresolved_reason") or "annual fee not readable from the source"), "provenance": m.provenance("annual fee", af.get("excerpt"), af.get("segments"))})
        report.unresolved_paths.append("fees.annual-fee.amount")
    ff = record.get("foreign_fees")
    if ff:
        if ff.get("brand_rate") is not None:
            fees.append({"id": "foreign-brand-fee", "kind": "foreign_brand_fee", "rate": ff["brand_rate"], "provenance": m.provenance("foreign brand fee", ff.get("excerpt"), ff.get("segments"))})
        if ff.get("issuer_rate") is not None:
            fees.append({"id": "issuer-foreign-service-fee", "kind": "issuer_foreign_service_fee", "rate": ff["issuer_rate"], "provenance": m.provenance("issuer foreign service fee", ff.get("excerpt"), ff.get("segments"))})
    doc["fees"] = fees

    unmodeled = []
    for u in record.get("unmodeled") or []:
        unmodeled.append({"id": _slug(u["id"]), "summary": u["summary"], "provenance": m.provenance("unmodeled clause", u.get("excerpt"), u.get("segments"))})
    if unmodeled:
        doc["unmodeled_clauses"] = unmodeled
    return doc, report
