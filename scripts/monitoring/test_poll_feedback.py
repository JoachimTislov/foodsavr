#!/usr/bin/env python3
"""Unit tests for poll_feedback: cursor persistence, pagination without starvation, idempotency."""

import json
import sys
import tempfile
import unittest
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parents[2]
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

from scripts.monitoring.poll_feedback import (  # noqa: E402
    FeedbackState,
    build_page_query,
    poll_feedback_page,
    poll_new_submissions,
)


def make_doc(name: str, submitted_at: str, message: str = "broken") -> dict[str, Any]:
    return {
        "document": {
            "name": f"projects/p/databases/(default)/documents/feedback/{name}",
            "createTime": submitted_at,
            "fields": {
                "category": {"stringValue": "bug"},
                "message": {"stringValue": message},
                "submitted_at": {"timestampValue": submitted_at},
                "context": {"mapValue": {"fields": {"route": {"stringValue": "/home"}}}},
            },
        }
    }


def make_dataset() -> list[dict[str, Any]]:
    return [
        make_doc("d1", "2026-02-01T00:00:01Z", "first"),
        make_doc("d2", "2026-02-01T00:00:02Z", "second"),
        make_doc("d3", "2026-02-01T00:00:02Z", "tie on timestamp, later name"),
        make_doc("d4", "2026-02-01T00:00:03Z", "third"),
    ]


class FakeFirestore:
    """Serves ascending pages from a fixed dataset, honoring the startAt cursor."""

    def __init__(self, dataset: list[dict[str, Any]]) -> None:
        self.dataset = sorted(
            dataset,
            key=lambda row: (
                row["document"]["fields"]["submitted_at"]["timestampValue"],
                row["document"]["name"],
            ),
        )
        self.calls: list[dict[str, Any]] = []

    def __call__(self, url: str, payload: dict[str, Any], headers: dict[str, str]) -> list[dict[str, Any]]:
        query = payload["structuredQuery"]
        self.calls.append(query)
        limit = query.get("limit", 25)
        start = query.get("startAt")
        rows = self.dataset
        if start:
            cursor_ts = start["values"][0].get("stringValue", "")
            cursor_name = start["values"][1].get("stringValue", "")
            rows = [
                row for row in rows
                if (row["document"]["fields"]["submitted_at"]["timestampValue"], row["document"]["name"])
                > (cursor_ts, cursor_name)
            ]
        return rows[:limit]


class BuildQueryTest(unittest.TestCase):
    def test_query_orders_ascending_with_composite_cursor(self) -> None:
        query = build_page_query("feedback", None, 10)["structuredQuery"]
        self.assertEqual(query["from"], [{"collectionId": "feedback"}])
        self.assertEqual(query["limit"], 10)
        self.assertNotIn("startAt", query)
        fields = [o["field"]["fieldPath"] for o in query["orderBy"]]
        self.assertEqual(fields, ["submitted_at", "__name__"])

        with_cursor = build_page_query("my_feedback", {"submitted_at": "2026-01-01T00:00:00Z", "name": "d9"}, 5)["structuredQuery"]
        self.assertEqual(with_cursor["from"], [{"collectionId": "my_feedback"}])
        self.assertEqual(
            with_cursor["startAt"]["values"],
            [{"stringValue": "2026-01-01T00:00:00Z"}, {"stringValue": "d9"}],
        )


class PollTest(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = tempfile.TemporaryDirectory()
        self.state_path = Path(self.tmp.name) / "state.json"

    def tearDown(self) -> None:
        self.tmp.cleanup()

    def test_pagination_without_starvation_and_cursor_advance(self) -> None:
        fs = FakeFirestore(make_dataset())
        state = FeedbackState(self.state_path)
        subs = poll_new_submissions(project_id="p", access_token="t", state=state, limit=2, max_pages=10, http_post=fs)
        self.assertEqual([s.submission_id for s in subs], ["d1", "d2", "d3", "d4"])
        # 2 pages of size 2; the timestamp tie between d2/d3 is broken by name.
        self.assertEqual(len(fs.calls), 3)
        self.assertEqual(state.cursor, {"submitted_at": "2026-02-01T00:00:03Z", "name": "projects/p/databases/(default)/documents/feedback/d4"})
        state.save()
        reloaded = FeedbackState(self.state_path)
        self.assertEqual(reloaded.cursor, state.cursor)

    def test_processed_records_are_skipped_and_never_refetched(self) -> None:
        fs = FakeFirestore(make_dataset())
        state = FeedbackState(self.state_path)
        state.record_outcome("d1", {"outcome": "noise", "ref": None, "fingerprint": "sha256:" + "0" * 64})
        state.save()
        subs = poll_new_submissions(project_id="p", access_token="t", state=state, limit=25, http_post=fs)
        self.assertEqual([s.submission_id for s in subs], ["d2", "d3", "d4"])
        # Cursor still advances past the processed record.
        self.assertTrue(state.cursor["name"].endswith("/d4"))
        # A second run with the same state sees nothing new (idempotent).
        subs2 = poll_new_submissions(project_id="p", access_token="t", state=state, limit=25, http_post=fs)
        self.assertEqual(subs2, [])

    def test_collection_mismatch_resets_state(self) -> None:
        state = FeedbackState(self.state_path, collection="feedback")
        state.cursor = {"submitted_at": "2026-01-01T00:00:00Z", "name": "x"}
        state.processed = {"a": {"outcome": "noise"}}
        state.save()
        other = FeedbackState(self.state_path, collection="other_collection")
        self.assertIsNone(other.cursor)
        self.assertEqual(other.processed, {})

    def test_poll_feedback_page_returns_next_cursor(self) -> None:
        fs = FakeFirestore(make_dataset())
        docs, cursor = poll_feedback_page(project_id="p", access_token="t", limit=2, http_post=fs)
        self.assertEqual(len(docs), 2)
        self.assertEqual(cursor, {"submitted_at": "2026-02-01T00:00:02Z", "name": "projects/p/databases/(default)/documents/feedback/d2"})

    def test_state_save_and_load_roundtrip(self) -> None:
        state = FeedbackState(self.state_path)
        state.advance_cursor("2026-02-01T00:00:00Z", "d1")
        state.advance_cursor("2026-01-01T00:00:00Z", "older")  # must not move backwards
        state.record_outcome("d1", {"outcome": "pr", "ref": "#7", "fingerprint": "sha256:" + "a" * 64})
        state.save()
        data = json.loads(self.state_path.read_text(encoding="utf-8"))
        self.assertEqual(data["cursor"]["name"], "d1")
        self.assertIn("d1", data["processed"])
        self.assertEqual(data["cluster_reach"]["sha256:" + "a" * 64], 1)
        reloaded = FeedbackState(self.state_path)
        self.assertTrue(reloaded.is_processed("d1"))


if __name__ == "__main__":
    unittest.main()
