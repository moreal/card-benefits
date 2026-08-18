import json
import os
import sys
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, os.path.dirname(HERE))

from cardx.compiler import CompileOutcome, NullCompiler  # noqa: E402
from cardx.draft import build_draft  # noqa: E402
from cardx.model import ReplayModel  # noqa: E402
from cardx.pipeline import assert_never_verified, load_snapshot, run_pipeline, to_yaml  # noqa: E402
from cardx.segment import excerpt_present, render_segments, segment_text  # noqa: E402

FIXTURE = os.path.join(HERE, "..", "fixtures", "shinhan-happy.extraction.json")
SOURCE = os.path.join(ROOT, "fixtures", "sources", "shinhan-happy-page")


def load_record():
    with open(FIXTURE, encoding="utf-8") as f:
        return json.load(f)[0]


class SegmentTests(unittest.TestCase):
    def test_segments_are_numbered_and_skip_templates(self):
        segs = segment_text("<p>{{=$data.x}}</p><p>병원/약국 5% 할인</p><ul><li>월 2회</li></ul>")
        self.assertEqual([s.index for s in segs], [1, 2])
        self.assertEqual(segs[0].text, "병원/약국 5% 할인")
        self.assertIn("[2] 월 2회", render_segments(segs))

    def test_grounding_is_whitespace_insensitive(self):
        self.assertTrue(excerpt_present("쿠팡, SSG닷컴, 롯데ON,11번가, G마켓 5% 결제일 할인", "롯데ON, 11번가"))
        self.assertFalse(excerpt_present("쿠팡", "이 문장은 없습니다"))


class DraftTests(unittest.TestCase):
    def setUp(self):
        self.meta, self.raw = load_snapshot(SOURCE)
        self.record = load_record()
        segs = segment_text(self.raw, is_html=True)
        self.doc_text = "\n".join(s.text for s in segs)

    def test_draft_marks_unknowns_unresolved_and_never_verified(self):
        draft, report = build_draft(self.record, card_id="shinhan-happy-draft", source=self.meta, document_text=self.doc_text)
        assert_never_verified(draft)
        self.assertIn("unresolved", draft["fees"][0]["amount"])
        self.assertEqual(draft["card"]["date_basis"], "occurred_date")
        self.assertNotIn("card.date_basis", report.unresolved_paths)
        self.assertEqual(report.dropped_excerpts, [])
        self.assertGreater(report.grounded_excerpts, 10)
        self.assertEqual(draft["card"]["reversal_policy"], {"same_period": "restore_original_period"})
        self.assertEqual(draft["sources"][0]["content_hash"], self.meta["content_hash"])
        online = next(b for b in draft["benefits"] if b["id"] == "online-shopping")
        self.assertEqual(online["limits"]["eligible_transactions"]["selection"], "chronological")
        self.assertEqual(online["consumes_pool"], "integrated-discount")

    def test_hallucinated_excerpts_are_dropped_not_kept(self):
        rec = json.loads(json.dumps(self.record))
        rec["benefits"][0]["excerpt"] = "이 문장은 출처에 존재하지 않습니다"
        draft, report = build_draft(rec, card_id="x", source=self.meta, document_text=self.doc_text)
        self.assertEqual(len(report.dropped_excerpts), 1)
        prov = draft["benefits"][0]["provenance"][0]
        self.assertNotIn("excerpt", prov)
        self.assertIn("not found in snapshot", prov["locator"])
        self.assertEqual(prov["status"], "unverified")

    def test_unknown_date_basis_becomes_unresolved_when_ordering_matters(self):
        rec = json.loads(json.dumps(self.record))
        rec["date_basis"]["value"] = "unknown"
        draft, report = build_draft(rec, card_id="x", source=self.meta, document_text=self.doc_text)
        self.assertIn("unresolved", draft["card"]["date_basis"])
        self.assertIn("card.date_basis", report.unresolved_paths)

    def test_unknown_selection_becomes_unresolved(self):
        rec = json.loads(json.dumps(self.record))
        rec["benefits"][1]["selection"] = "unknown"
        draft, report = build_draft(rec, card_id="x", source=self.meta, document_text=self.doc_text)
        sel = draft["benefits"][1]["limits"]["eligible_transactions"]["selection"]
        self.assertIn("unresolved", sel)
        self.assertIn("benefits.online-shopping.limits.eligible_transactions.selection", report.unresolved_paths)

    def test_assert_never_verified_catches_promotion(self):
        with self.assertRaises(AssertionError):
            assert_never_verified({"benefits": [{"provenance": [{"status": "verified"}]}]})

    def test_yaml_emitter_quotes_strings(self):
        y = to_yaml({"a": "x: y", "b": [1, {"c": None}], "d": {}})
        self.assertIn('a: "x: y"', y)
        self.assertIn("- 1", y)
        self.assertIn("c: null", y)
        self.assertIn("d: {}", y)


class FakeCompiler:
    """Fails once with a structural error, then succeeds."""

    def __init__(self):
        self.calls = 0

    def compile(self, surface):
        self.calls += 1
        if self.calls == 1:
            return CompileOutcome(ok=False, verification_status=None, errors=[{"code": "unknown_merchant_group", "path": "benefits.x.when", "message": "unknown merchant group ghosts"}])
        return CompileOutcome(ok=False, verification_status=None, errors=[{"code": "unresolved_source_value", "path": "fees.annual-fee.amount", "message": "unresolved"}])


class PipelineTests(unittest.TestCase):
    def test_repair_loop_reruns_on_structural_errors_only(self):
        meta, raw = load_snapshot(SOURCE)
        record = load_record()
        broken = json.loads(json.dumps(record))
        broken["benefits"][1]["merchant_group"] = "ghosts"
        model = ReplayModel([broken, record])
        compiler = FakeCompiler()
        result = run_pipeline(meta=meta, raw=raw, card_id="shinhan-happy-draft", card_hint="국민행복", model=model, compiler=compiler, max_repairs=2)
        self.assertEqual(model.calls, 2)
        self.assertEqual(len(result.compile_outcomes), 2)
        # the second outcome only has unresolved errors → no further repair
        self.assertEqual(result.final_compile.structural_errors, [])
        assert_never_verified(result.draft)

    def test_offline_pipeline_produces_a_draft(self):
        meta, raw = load_snapshot(SOURCE)
        result = run_pipeline(meta=meta, raw=raw, card_id="shinhan-happy-draft", card_hint="국민행복", model=ReplayModel.from_file(FIXTURE), compiler=NullCompiler())
        self.assertEqual(result.draft["card"]["id"], "shinhan-happy-draft")
        self.assertTrue(all(p["status"] == "unverified" for b in result.draft["benefits"] for p in b["provenance"]))
        self.assertIn("DRAFT", result.draft["notes"])


if __name__ == "__main__":
    unittest.main()
