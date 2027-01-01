#!/usr/bin/env python3
"""Idempotent poller for the `#835` Firestore feedback collection (#934).

Reads unprocessed feedback submissions with a persisted cursor (last seen
`submitted_at` + document name) and a per-submission processed-state record, so
records are never skipped or reprocessed. Pagination is ascending with a
composite cursor, so no submission starves behind newer arrivals. The collection
path is configurable (`--collection` / `FEEDBACK_COLLECTION`, default `feedback`)
so the pipeline works against the `#835` contract without requiring `#835`/`#260`
to exist in `lib/`.
"""

from __future__ import annotations

import argparse
import json
import os
import sys
from pathlib import Path
from typing import Any, Callable

ROOT = Path(__file__).resolve().parents[2]
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

from scripts.monitoring.feedback_schema import (  # noqa: E402
    DEFAULT_COLLECTION,
    FeedbackSubmission,
    normalize_feedback_payload,
)
from scripts.monitoring.poll_firebase_telemetry import (  # noqa: E402
    default_http_post_list,
    resolve_access_token,
)

DEFAULT_STATE_PATH = ROOT / ".agents/state/feedback_intake_state.json"
DEFAULT_PAGE_SIZE = 25
DEFAULT_MAX_PAGES = 20


class FeedbackState:
    """Persisted cursor + per-submission outcome records (idempotent reruns)."""

    def __init__(self, path: Path, collection: str = DEFAULT_COLLECTION) -> None:
        self.path = path
        self.collection = collection
        self.cursor: dict[str, str] | None = None
        self.processed: dict[str, dict[str, Any]] = {}
        self.cluster_reach: dict[str, int] = {}
        self.load()

    def load(self) -> None:
        if not self.path.exists():
            return
        try:
            data = json.loads(self.path.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError):
            return
        if data.get("collection") and data.get("collection") != self.collection:
            # A different collection invalidates the cursor and processed markers.
            return
        cursor = data.get("cursor")
        self.cursor = cursor if isinstance(cursor, dict) else None
        processed = data.get("processed")
        self.processed = processed if isinstance(processed, dict) else {}
        reach = data.get("cluster_reach")
        self.cluster_reach = reach if isinstance(reach, dict) else {}

    def save(self) -> None:
        self.path.parent.mkdir(parents=True, exist_ok=True)
        payload = {
            "collection": self.collection,
            "cursor": self.cursor,
            "processed": self.processed,
            "cluster_reach": self.cluster_reach,
        }
        self.path.write_text(json.dumps(payload, indent=2) + "\n", encoding="utf-8")

    def is_processed(self, submission_id: str) -> bool:
        return submission_id in self.processed

    def record_outcome(self, submission_id: str, outcome: dict[str, Any]) -> None:
        self.processed[submission_id] = outcome
        fingerprint = outcome.get("fingerprint")
        if fingerprint:
            self.cluster_reach[fingerprint] = self.cluster_reach.get(fingerprint, 0) + 1

    def advance_cursor(self, submitted_at: str, name: str) -> None:
        candidate = {"submitted_at": submitted_at, "name": name}
        current = self.cursor
        if current is None or (candidate["submitted_at"], candidate["name"]) > (
            current.get("submitted_at", ""),
            current.get("name", ""),
        ):
            self.cursor = candidate


def _firestore_value(value: Any) -> dict[str, Any]:
    if isinstance(value, str):
        return {"stringValue": value}
    if isinstance(value, bool):
        return {"booleanValue": value}
    if isinstance(value, int):
        return {"integerValue": str(value)}
    if isinstance(value, float):
        return {"doubleValue": value}
    return {"stringValue": str(value)}


def build_page_query(collection: str, cursor: dict[str, str] | None, limit: int) -> dict[str, Any]:
    """Ascending (submitted_at, __name__) query with a composite startAt cursor."""
    query: dict[str, Any] = {
        "from": [{"collectionId": collection}],
        "orderBy": [
            {"field": {"fieldPath": "submitted_at"}, "direction": "ASCENDING"},
            {"field": {"fieldPath": "__name__"}, "direction": "ASCENDING"},
        ],
        "limit": limit,
    }
    if cursor:
        query["startAt"] = {
            "values": [
                _firestore_value(cursor.get("submitted_at", "")),
                _firestore_value(cursor.get("name", "")),
            ],
            "before": False,
        }
    return {"structuredQuery": query}


def poll_feedback_page(
    *,
    project_id: str,
    access_token: str,
    collection: str = DEFAULT_COLLECTION,
    cursor: dict[str, str] | None = None,
    limit: int = DEFAULT_PAGE_SIZE,
    http_post: Callable[[str, dict[str, Any], dict[str, str]], Any] = default_http_post_list,
) -> tuple[list[dict[str, Any]], dict[str, str] | None]:
    """Fetch one page of raw feedback documents; return (rows, next_cursor)."""
    url = f"https://firestore.googleapis.com/v1/projects/{project_id}/databases/(default)/documents:runQuery"
    rows = http_post(url, build_page_query(collection, cursor, limit), {"Authorization": f"Bearer {access_token}"})
    if isinstance(rows, dict):
        rows = [rows]
    documents: list[dict[str, Any]] = []
    last: dict[str, str] | None = None
    for row in rows:
        if not isinstance(row, dict) or "document" not in row:
            continue
        doc = row["document"]
        documents.append(doc)
        fields = doc.get("fields") or {}
        submitted = fields.get("submitted_at") or {}
        submitted_at = submitted.get("stringValue") or submitted.get("timestampValue") or doc.get("createTime") or ""
        # The cursor tracks the full resource name: Firestore orders `__name__` by it.
        name = str(doc.get("name") or "")
        if submitted_at or name:
            last = {"submitted_at": str(submitted_at), "name": name}
    return documents, last


def poll_new_submissions(
    *,
    project_id: str,
    access_token: str,
    state: FeedbackState,
    limit: int = DEFAULT_PAGE_SIZE,
    max_pages: int = DEFAULT_MAX_PAGES,
    http_post: Callable[[str, dict[str, Any], dict[str, str]], Any] = default_http_post_list,
) -> list[FeedbackSubmission]:
    """Poll pages until exhausted; skip processed ids; advance the cursor monotonically."""
    submissions: list[FeedbackSubmission] = []
    cursor = state.cursor
    pages = 0
    while pages < max_pages:
        pages += 1
        documents, next_cursor = poll_feedback_page(
            project_id=project_id,
            access_token=access_token,
            collection=state.collection,
            cursor=cursor,
            limit=limit,
            http_post=http_post,
        )
        if not documents:
            break
        fresh = normalize_feedback_payload(documents, collection=state.collection)
        for submission in fresh:
            if not state.is_processed(submission.submission_id):
                submissions.append(submission)
        if next_cursor is not None:
            state.advance_cursor(next_cursor["submitted_at"], next_cursor["name"])
            cursor = next_cursor
        if len(documents) < limit:
            break
    return submissions


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project", default=os.environ.get("FIREBASE_PROJECT_ID", ""),
                        help="Firebase project (default: FIREBASE_PROJECT_ID)")
    parser.add_argument("--collection", default=os.environ.get("FEEDBACK_COLLECTION", DEFAULT_COLLECTION),
                        help="Firestore feedback collection (default: FEEDBACK_COLLECTION or 'feedback')")
    parser.add_argument("--state", default=str(DEFAULT_STATE_PATH), help="Persisted cursor/outcome state file")
    parser.add_argument("--limit", type=int, default=DEFAULT_PAGE_SIZE, help="Page size")
    parser.add_argument("--max-pages", type=int, default=DEFAULT_MAX_PAGES)
    parser.add_argument("--out", default=None, help="Write polled submissions JSON here ('-' for stdout)")
    parser.add_argument("--dry-run", action="store_true",
                        help="Poll and report, but do not persist cursor or processed state")
    args = parser.parse_args(argv)
    if not args.project:
        parser.error("no Firebase project: pass --project or set FIREBASE_PROJECT_ID")

    token = resolve_access_token()
    state = FeedbackState(Path(args.state), collection=args.collection)
    submissions = poll_new_submissions(
        project_id=args.project,
        access_token=token,
        state=state,
        limit=args.limit,
        max_pages=args.max_pages,
    )
    payload = {
        "collection": args.collection,
        "cursor": state.cursor,
        "count": len(submissions),
        "submissions": [s.to_dict() for s in submissions],
    }
    rendered = json.dumps(payload, indent=2)
    if args.out == "-":
        print(rendered)
    elif args.out:
        Path(args.out).write_text(rendered + "\n", encoding="utf-8")
    else:
        print(rendered)
    if not args.dry_run:
        state.save()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
