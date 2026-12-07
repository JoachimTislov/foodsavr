#!/usr/bin/env python3
"""Tests for the GitGuardian follow-up (#635, requirement 4)."""

from __future__ import annotations

import base64
import json
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts/github"))
import checks  # noqa: E402
import gitguardian_followup as gg  # noqa: E402

REPO = "owner/repo"
HEAD = "a" * 40
# Built at runtime so the source holds nothing a secret scanner would flag.
SECRET_VALUE = "-".join(["leak", "sentinel", "0" * 8])
PEM_HEADER = "-" * 5 + "BEGIN " + "RSA PRIVATE KEY" + "-" * 5
REGISTRY = {
    "AGENT_APP_PRIVATE_KEY": {"groups": ["ci", "agents", "github-app"]},
    "FIREBASE_API_KEY_WEB": {"groups": ["local-env", "hosting"], "public": True},
}


def gitguardian_run(conclusion="FAILURE", run_id=901):
    return {
        "__typename": "CheckRun",
        "name": "GitGuardian Security Checks",
        "status": "COMPLETED",
        "conclusion": conclusion,
        "databaseId": run_id,
        "checkSuite": {"app": {"slug": "gitguardian"}, "workflowRun": None},
    }


class FakeGitHub:
    """Serves check-run annotations, file contents and an in-memory issue list."""

    def __init__(self, annotations, files):
        self.annotations = annotations
        self.files = files
        self.issues: dict[int, dict] = {}
        self.calls: list[tuple] = []

    def __call__(self, *args, stdin=None):
        self.calls.append((args, stdin))
        if args[0] != "api":
            raise AssertionError(args)
        endpoint = next(a for a in args[1:] if a.startswith("repos/"))
        method = args[args.index("-X") + 1] if "-X" in args else "GET"
        if "/annotations" in endpoint:
            return json.dumps(self.annotations)
        if "/check-runs/" in endpoint:
            return json.dumps({"output": {"text": ""}, "html_url": "https://github.com/owner/repo/runs/901"})
        if "/contents/" in endpoint:
            path = endpoint.split("/contents/", 1)[1].split("?", 1)[0]
            return json.dumps({"encoding": "base64", "content": base64.b64encode(self.files[path].encode()).decode()})
        if endpoint.startswith(f"repos/{REPO}/issues?"):
            return "".join(json.dumps({"number": n, "state": i["state"], "body": i["body"]}) + "\n" for n, i in self.issues.items())
        if endpoint == f"repos/{REPO}/issues" and method == "POST":
            payload = json.loads(stdin)
            number = len(self.issues) + 1
            self.issues[number] = {"state": "open", "comments": [], **payload}
            return json.dumps({"number": number})
        if endpoint.startswith(f"repos/{REPO}/issues/") and endpoint.endswith("/comments"):
            number = int(endpoint.split("/")[-2])
            self.issues[number]["comments"].append(json.loads(stdin)["body"])
            return "{}"
        if endpoint.startswith(f"repos/{REPO}/issues/") and method == "PATCH":
            number = int(endpoint.split("/")[-1])
            self.issues[number].update(json.loads(stdin))
            return "{}"
        raise AssertionError(f"unexpected call {args}")


def leak_fixture():
    annotations = [{
        "path": ".github/workflows/deploy.yml",
        "start_line": 3,
        "title": "GitHub App Keys",
        "message": f"Secret detected: {SECRET_VALUE}",
        "annotation_level": "failure",
    }]
    files = {".github/workflows/deploy.yml": f"name: x\nenv:\n  AGENT_APP_PRIVATE_KEY: {SECRET_VALUE}\n"}
    return FakeGitHub(annotations, files)


class FailedRunsTest(unittest.TestCase):
    def test_only_failed_gitguardian_runs_are_followed_up(self):
        contexts = [gitguardian_run("FAILURE", 1), gitguardian_run("SUCCESS", 2)]
        self.assertEqual(gg.failed_check_runs(contexts), [1])
        self.assertEqual(gg.failed_check_runs([{**gitguardian_run(), "checkSuite": {"app": {"slug": "other"}}}]), [])

    def test_failing_gitguardian_check_leaves_the_head_ready(self):
        contexts = [gitguardian_run(), {
            "__typename": "CheckRun", "name": "Check & Test", "status": "COMPLETED", "conclusion": "SUCCESS",
            "checkSuite": {"app": {"slug": "github-actions"}, "workflowRun": {"workflow": {"name": "Pull Request"}}},
        }]
        self.assertTrue(checks.readiness(contexts).ready)


class FollowUpTest(unittest.TestCase):
    def subject(self, run_id=901):
        return gg.Subject(kind="pr", ref="#42", sha=HEAD, check_run_ids=(run_id,))

    def test_leak_opens_exactly_one_security_issue_without_the_value(self):
        gh = leak_fixture()
        notes = gg.follow_up(REPO, [self.subject()], gh, registry=REGISTRY)
        self.assertEqual(len(gh.issues), 1, notes)
        issue = gh.issues[1]
        self.assertEqual(issue["labels"], ["risk/security"])
        self.assertEqual(issue["state"], "open")
        body = issue["body"]
        for expected in ("#42", HEAD[:7], ".github/workflows/deploy.yml", "| 3 |", "GitHub App Keys",
                         "AGENT_APP_PRIVATE_KEY", "`agents`", "`ci`", "`github-app`",
                         "scripts/secrets/rotate.py --group agents --group ci --group github-app"):
            self.assertIn(expected, body)
        sent = json.dumps([c for c in gh.calls if c[0][0] == "api" and "-X" in c[0]])
        self.assertNotIn(SECRET_VALUE, sent)
        self.assertNotIn("Secret detected", sent)

    def test_rerun_updates_the_same_issue(self):
        gh = leak_fixture()
        gg.follow_up(REPO, [self.subject()], gh, registry=REGISTRY)
        gg.follow_up(REPO, [self.subject()], gh, registry=REGISTRY)
        self.assertEqual(len(gh.issues), 1)

    def test_new_finding_reopens_a_closed_issue(self):
        gh = leak_fixture()
        gg.follow_up(REPO, [self.subject()], gh, registry=REGISTRY)
        gh.issues[1]["state"] = "closed"
        gg.follow_up(REPO, [self.subject()], gh, registry=REGISTRY)
        self.assertEqual(gh.issues[1]["state"], "closed")
        gh.annotations[0]["start_line"] = 2
        gh.files[".github/workflows/deploy.yml"] = f"env:\n  AGENT_APP_PRIVATE_KEY: {SECRET_VALUE}\n"
        gg.follow_up(REPO, [self.subject()], gh, registry=REGISTRY)
        self.assertEqual(len(gh.issues), 1)
        self.assertEqual(gh.issues[1]["state"], "open")

    def test_public_value_records_the_reason_and_closes(self):
        gh = FakeGitHub(
            [{"path": "assets/.env", "start_line": 1, "title": "Google API Key", "message": "x"}],
            {"assets/.env": "FIREBASE_API_KEY_WEB" + "=public-web-key\n"},
        )
        gg.follow_up(REPO, [self.subject()], gh, registry=REGISTRY)
        issue = gh.issues[1]
        self.assertEqual(issue["state"], "closed")
        self.assertIn("public = true", issue["comments"][0])
        self.assertIn("FIREBASE_API_KEY_WEB", issue["comments"][0])

    def test_test_fixture_records_the_reason_and_closes(self):
        gh = FakeGitHub(
            [{"path": "test/fixtures/fake_key.pem", "start_line": 1, "title": "RSA Private Key", "message": "x"}],
            {"test/fixtures/fake_key.pem": PEM_HEADER + "\n"},
        )
        gg.follow_up(REPO, [self.subject()], gh, registry=REGISTRY)
        self.assertEqual(gh.issues[1]["state"], "closed")
        self.assertIn("test fixture", gh.issues[1]["comments"][0])

    def test_registered_private_secret_in_a_test_path_stays_open(self):
        gh = FakeGitHub(
            [{"path": "test/fixtures/env", "start_line": 1, "title": "GitHub App Keys", "message": "x"}],
            {"test/fixtures/env": f"AGENT_APP_PRIVATE_KEY={SECRET_VALUE}\n"},
        )
        gg.follow_up(REPO, [self.subject()], gh, registry=REGISTRY)
        self.assertEqual(gh.issues[1]["state"], "open")
        self.assertIn("--group agents", gh.issues[1]["body"])

    def test_private_secret_beside_a_public_one_stays_open(self):
        gh = FakeGitHub(
            [{"path": "assets/.env", "start_line": 1, "title": "Generic", "message": "x"}],
            {"assets/.env": "FIREBASE_API_KEY_WEB" + " AGENT_APP_PRIVATE_KEY" + "\n"},
        )
        gg.follow_up(REPO, [self.subject()], gh, registry=REGISTRY)
        body = gh.issues[1]["body"]
        self.assertEqual(gh.issues[1]["state"], "open")
        self.assertIn("scripts/secrets/rotate.py --group agents --group ci --group github-app", body)
        self.assertNotIn("--group hosting", body)

    def test_a_failed_subject_does_not_stop_the_others(self):
        gh = leak_fixture()
        original = gh.__call__

        def flaky(*args, stdin=None):
            if any("check-runs/902" in a for a in args):
                raise RuntimeError("gh api failed: HTTP 502")
            return original(*args, stdin=stdin)

        notes, errors = gg.follow_up(
            REPO, [gg.Subject("branch", "daily", HEAD, (902,)), self.subject()], flaky, registry=REGISTRY,
        )
        self.assertEqual(len(gh.issues), 1)
        self.assertEqual(len(errors), 1)
        self.assertIn("daily", errors[0])
        self.assertTrue(notes)

    def writes(self, gh):
        return [c for c in gh.calls if "-X" in c[0]]

    def test_unchanged_rerun_writes_nothing(self):
        gh = leak_fixture()
        gg.follow_up(REPO, [self.subject()], gh, registry=REGISTRY)
        before = len(self.writes(gh))
        notes, errors = gg.follow_up(REPO, [self.subject()], gh, registry=REGISTRY)
        self.assertEqual((len(self.writes(gh)), notes, errors), (before, [], []))

    def test_closed_dismissal_is_not_commented_again(self):
        gh = FakeGitHub(
            [{"path": "assets/.env", "start_line": 1, "title": "Google API Key", "message": "x"}],
            {"assets/.env": "FIREBASE_API_KEY_WEB" + "=public-web-key\n"},
        )
        gg.follow_up(REPO, [self.subject()], gh, registry=REGISTRY)
        before = len(self.writes(gh))
        gg.follow_up(REPO, [self.subject()], gh, registry=REGISTRY)
        self.assertEqual(len(self.writes(gh)), before)
        self.assertEqual(len(gh.issues[1]["comments"]), 1)

    def test_names_match_only_on_boundaries(self):
        finding = gg.Finding("lib/a.dart", 1, "Generic", HEAD)
        self.assertIsNone(gg.assess(finding, "X_AGENT_APP_PRIVATE_KEY=1", REGISTRY).secret)
        self.assertIsNone(gg.assess(finding, "AGENT_APP_PRIVATE_KEY_OLD=1", REGISTRY).secret)
        self.assertEqual(gg.assess(finding, "AGENT_APP_PRIVATE_KEY=1", REGISTRY).secret, "AGENT_APP_PRIVATE_KEY")

    def test_unregistered_secret_asks_for_registration(self):
        gh = FakeGitHub(
            [{"path": "lib/config.dart", "start_line": 1, "title": "Generic High Entropy Secret", "message": "x"}],
            {"lib/config.dart": "const token = 'abc';\n"},
        )
        gg.follow_up(REPO, [self.subject()], gh, registry=REGISTRY)
        body = gh.issues[1]["body"]
        self.assertIn("not registered", body)
        self.assertIn("scripts/secrets/rotate.py --group <NAME>", body)

    def test_findings_fall_back_to_the_check_run_table(self):
        # Shape of a real GitGuardian check-run text (PR #737): no annotations, a full SHA and a diff anchor.
        sha = "9c739394640d3cb1ec6bcf4bf93065af2ad02680"
        text = (
            "| GitGuardian id | GitGuardian status | Secret | Commit | Filename | |\n"
            "| -------------- | ------------------ | ------ | ------ | -------- | ---- |\n"
            f"| [1](https://dashboard.gitguardian.com/workspace/1/incidents/1) | Triggered | Example Detector | {sha} "
            f"| config/app.yml | [View secret](https://github.com/o/r/commit/{sha}#diff-8a01a286R242) |\n"
        )
        self.assertEqual(gg.parse_findings([], text, HEAD), [gg.Finding("config/app.yml", 242, "Example Detector", sha)])
        blob = text.replace(f"commit/{sha}#diff-8a01a286R242", f"blob/{sha}/config/app.yml#L9")
        self.assertEqual(gg.parse_findings([], blob, HEAD)[0].line, 9)

    def test_branch_subjects_come_from_failed_gitguardian_runs(self):
        payload = {"check_runs": [
            {"id": 5, "head_sha": HEAD, "conclusion": "failure", "app": {"slug": "gitguardian"}},
            {"id": 6, "head_sha": HEAD, "conclusion": "failure", "app": {"slug": "github-actions"}},
        ]}
        self.assertEqual(gg.branch_subject("daily", payload), gg.Subject("branch", "daily", HEAD, (5,)))
        self.assertIsNone(gg.branch_subject("daily", {"check_runs": []}))


if __name__ == "__main__":
    unittest.main()
