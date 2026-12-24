#!/usr/bin/env python3
import importlib.util
import json
import subprocess
import unittest
from contextlib import redirect_stdout
from io import StringIO
from pathlib import Path
from unittest.mock import patch
from urllib.parse import unquote


ROOT = Path(__file__).resolve().parents[2]


def load_module():
    spec = importlib.util.spec_from_file_location("sync_labels", ROOT / "scripts/github/sync_labels.py")
    module = importlib.util.module_from_spec(spec)
    assert spec.loader is not None
    spec.loader.exec_module(module)
    return module


class LabelRulesTest(unittest.TestCase):
    def setUp(self):
        self.module = load_module()
        self.config = json.loads((ROOT / ".agents/github/labels.json").read_text())

    def test_bug_pr_gets_type_area_and_risk_labels(self):
        labels = self.module.classify(
            {
                "number": 1,
                "title": "Fix auth regression",
                "is_pull_request": True,
                "labels": [{"name": "area/web"}],
            },
            [".github/workflows/pull-request.yml", "lib/auth.dart"],
            [],
            self.config,
        )
        self.assertTrue({"type/bug", "area/ci", "risk/security"} <= labels)
        self.assertNotIn("area/app", labels)
        self.assertNotIn("area/web", labels)

    def test_retired_status_ci_labels_are_never_classified_and_count_as_stale(self):
        pull = {"number": 5, "title": "Update README", "is_pull_request": True, "labels": [{"name": "status/ci-pending"}]}
        labels = self.module.classify(pull, ["README.md"], [], self.config)
        self.assertEqual(labels, {"type/task"})
        self.assertEqual(
            self.module.stale_labels({"status/ci-pending", "status/ci-failing"}, self.config),
            {"status/ci-pending", "status/ci-failing"},
        )
        # A managed domain/* label counts as stale once a pull request stops touching its domain.
        self.assertTrue(self.module.is_managed("domain/intake", self.config["managed_prefixes"]))
        # A human status/* label outside the retirement is preserved, not removed.
        self.assertEqual(self.module.stale_labels({"status/blocked"}, self.config), set())

    def test_apply_removes_a_retired_status_ci_label(self):
        commands = []

        def github_api(command, **kwargs):
            commands.append(command)
            return subprocess.CompletedProcess(command, 0, "[]", "")

        with patch.object(self.module.subprocess, "run", side_effect=github_api):
            changes = self.module.apply_labels(
                "owner/repo", 5, {"type/task", "status/ci-pending"}, {"type/task"}, self.config,
            )
        self.assertEqual(changes["removed"], ["status/ci-pending"])
        self.assertTrue(any("/issues/5/labels/status%2Fci-pending" in command[2] and "DELETE" in command for command in commands))

    def test_pr_keeps_a_manual_risk_label_without_a_matching_path(self):
        pull = {"number": 4, "title": "Add setup step", "is_pull_request": True, "labels": [{"name": "risk/security"}]}
        labels = self.module.classify(pull, ["scripts/setup/setupctl.py"], [], self.config)
        self.assertIn("risk/security", labels)
        self.assertNotIn("risk/security", self.module.classify({**pull, "labels": []}, ["scripts/setup/setupctl.py"], [], self.config))

    def test_agent_log_files_do_not_count_toward_area_agents(self):
        pull = {"number": 3, "title": "Add recipe screen", "is_pull_request": True, "labels": []}
        logs = [
            ".agents/events/2026/11/20261123T101530123456Z-t3-code-abc-1a2b3c.jsonl",
            ".agents/ledger.jsonl",
            ".agents/sessions/index.jsonl",
        ]
        app = self.module.classify(pull, ["lib/recipes/model.dart", *logs], [], self.config)
        self.assertIn("area/app", app)
        self.assertNotIn("area/agents", app)
        self.assertFalse({label for label in self.module.classify(pull, logs, [], self.config) if label.startswith("area/")})
        real = self.module.classify(pull, [*logs, ".agents/skills/commit/SKILL.md"], [], self.config)
        self.assertIn("area/agents", real)

    def test_issue_keeps_manual_area_and_risk_labels_across_syncs(self):
        expected = {"area/web", "area/agents", "risk/security", "area/ci", "type/task"}
        labels = {"area/web", "area/agents", "risk/security", "ci"}

        def github_api(command, **kwargs):
            endpoint = command[2]
            if endpoint.endswith("/labels?per_page=100"):
                return subprocess.CompletedProcess(command, 0, json.dumps([self.config["labels"]]), "")
            if endpoint.endswith("/issues/2/labels") and "POST" in command:
                labels.update(json.loads(kwargs["input"])["labels"])
            elif "/issues/2/labels/" in endpoint and "DELETE" in command:
                labels.discard(unquote(endpoint.rsplit("/", 1)[1]))
            return subprocess.CompletedProcess(command, 0, "", "")

        def fetch_issue(repo, endpoint):
            self.assertEqual(endpoint, "issues/2")
            return {
                "number": 2,
                "title": "Investigate startup",
                "labels": [{"name": label} for label in labels],
            }

        with (
            patch.object(self.module, "gh_json", side_effect=fetch_issue),
            patch.object(self.module.subprocess, "run", side_effect=github_api),
            redirect_stdout(StringIO()),
        ):
            for _ in range(2):
                self.assertEqual(
                    self.module.main(["--repo", "owner/repo", "--number", "2", "--apply"]),
                    0,
                )
                self.assertEqual(labels, expected)

    def test_apply_keeps_a_label_added_after_the_snapshot(self):
        # door/one-way lands between the read and the write; the sync must not drop it.
        labels = {"type/bug"}
        commands = []

        def github_api(command, **kwargs):
            commands.append(command)
            endpoint = command[2]
            if endpoint.endswith("/labels?per_page=100"):
                return subprocess.CompletedProcess(command, 0, json.dumps([self.config["labels"]]), "")
            if endpoint.endswith("/issues/7/labels") and "POST" in command:
                labels.update(json.loads(kwargs["input"])["labels"])
            elif "/issues/7/labels/" in endpoint and "DELETE" in command:
                labels.discard(unquote(endpoint.rsplit("/", 1)[1]))
            return subprocess.CompletedProcess(command, 0, "", "")

        snapshot = set(labels)
        labels.add("door/one-way")
        with patch.object(self.module.subprocess, "run", side_effect=github_api):
            changes = self.module.apply_labels(
                "owner/repo", 7, snapshot, {"type/bug", "area/web"}, self.config,
            )
        self.assertEqual(changes["added"], ["area/web"])
        self.assertIn("door/one-way", labels)
        self.assertFalse(any("PUT" in command for command in commands))
        self.assertFalse(any(command[2].endswith("/repo/labels") for command in commands))

    def test_apply_creates_only_missing_desired_labels_once_per_repository(self):
        commands = []

        def github_api(command, **kwargs):
            commands.append(command)
            return subprocess.CompletedProcess(command, 0, "[[]]", "")

        with patch.object(self.module.subprocess, "run", side_effect=github_api):
            for number in (1, 2):
                self.module.apply_labels("owner/repo", number, set(), {"type/bug"}, self.config)

        listings = [command for command in commands if "--paginate" in command]
        creations = [command for command in commands if command[2] == "repos/owner/repo/labels"]
        self.assertEqual(len(listings), 1)
        self.assertEqual(len(creations), len(self.config["labels"]))
        self.assertTrue(any("name=type/bug" in command for command in creations))
        self.assertTrue(any("name=channel/develop" in command for command in creations))

    def test_issue_defaults_to_task_and_preserves_human_labels_in_sync_diff(self):
        labels = self.module.classify(
            {"number": 2, "title": "Investigate startup", "body": "", "state": "open", "is_pull_request": False},
            [], [], self.config,
        )
        current = {"help wanted", "bug"}
        self.assertIn("type/task", labels)
        self.assertEqual(self.module.is_managed("help wanted", self.config["managed_prefixes"]), False)
        self.assertIn("bug", current - labels)

    def test_new_type_rules_and_legacy_architecture_mapping(self):
        cases = [
            ("refactor(arch): migrate lib/ layout", [], "type/architecture"),
            ("task(architecture): split food model", [], "type/architecture"),
            ("feat(domain): product lifecycle semantics", [], "type/domain"),
            ("refactor(ci): retire status labels", [], "type/refactor"),
            ("perf(ci): speed up release checks", [], "type/improvement"),
            ("improve: keyboard shortcuts", [], "type/improvement"),
            ("Some title", [{"name": "architecture"}], "type/architecture"),
        ]
        for title, existing, expected in cases:
            with self.subTest(title=title, existing=existing):
                labels = self.module.classify(
                    {"number": 10, "title": title, "is_pull_request": False, "labels": existing},
                    [], [], self.config,
                )
                self.assertIn(expected, labels)

    def test_issue_preserves_explicit_type_and_priority_labels_across_syncs(self):
        issue = {
            "number": 11,
            "title": "feat(collections): rework storage architecture",
            "is_pull_request": False,
            "labels": [
                {"name": "type/architecture"},
                {"name": "priority/high"},
                {"name": "priority/invalid"},
            ],
        }
        desired = self.module.classify(issue, [], [], self.config)
        self.assertEqual(desired, {"type/architecture", "priority/high"})
        current = {label["name"] for label in issue["labels"]}
        removed = self.module.stale_labels(current, self.config) - desired
        self.assertEqual(removed, {"priority/invalid"})

    def test_pr_gets_every_domain_label_whose_paths_it_touches(self):
        pull = {"number": 12, "title": "feat(domains): split intake and inventory", "is_pull_request": True, "labels": []}
        files = [
            "lib/domains/intake/api.dart",
            "test/domains/inventory/inventory_api_test.dart",
            "lib/domains/inventory/src/firestore_inventory.dart",
        ]
        domain = {label for label in self.module.classify(pull, files, [], self.config) if label.startswith("domain/")}
        self.assertEqual(domain, {"domain/intake", "domain/inventory"})

    def test_pr_domain_labels_follow_the_changed_files(self):
        pull = {"number": 13, "title": "refactor(domains): move stock", "is_pull_request": True,
                "labels": [{"name": "domain/intake"}, {"name": "domain/history"}]}
        files = ["lib/domains/history/api.dart", "lib/domains/suggestions/src/cache.dart"]
        domain = {label for label in self.module.classify(pull, files, [], self.config) if label.startswith("domain/")}
        self.assertEqual(domain, {"domain/history", "domain/suggestions"})
        self.assertEqual(self.module.stale_labels({"domain/intake", "domain/history"}, self.config), {"domain/intake", "domain/history"})

    def test_non_domain_paths_emit_no_domain_label(self):
        pull = {"number": 14, "title": "feat(contracts): add stock commands", "is_pull_request": True, "labels": []}
        files = [
            "lib/contracts/stock_command.dart",
            "test/contracts/stock_command_test.dart",
            "lib/platform/event_bus.dart",
            "lib/ui/app_theme.dart",
            "lib/app/router.dart",
            "packages/core/lib/core.dart",
            "lib/services/product_service.dart",
            "specs/domains.md",
        ]
        self.assertFalse({label for label in self.module.classify(pull, files, [], self.config) if label.startswith("domain/")})

    def test_issue_keeps_curated_domain_labels_across_syncs(self):
        issue = {
            "number": 15,
            "title": "feat(history): record reverted effects",
            "is_pull_request": False,
            "labels": [{"name": "domain/history"}, {"name": "type/feature"}, {"name": "triage/needs-info"}],
        }
        desired = self.module.classify(issue, [], [], self.config)
        self.assertIn("domain/history", desired)
        current = {label["name"] for label in issue["labels"]}
        self.assertEqual(self.module.stale_labels(current, self.config) - desired, set())

    def test_issue_keeps_prefilled_channel_labels_across_syncs(self):
        issue = {
            "number": 16,
            "title": "Widgetbook: Dashboard",
            "is_pull_request": False,
            "labels": [{"name": "channel/daily"}, {"name": "area/ui"}, {"name": "type/bug"}],
        }
        desired = self.module.classify(issue, [], [], self.config)
        self.assertIn("channel/daily", desired)
        self.assertIn("area/ui", desired)
        current = {label["name"] for label in issue["labels"]}
        self.assertEqual(self.module.stale_labels(current, self.config) - desired, set())

    def test_only_the_seven_business_domains_are_managed_domain_labels(self):
        domains = {label["name"] for label in self.config["labels"] if label["name"].startswith("domain/")}
        self.assertEqual(domains, {rule["label"] for rule in self.config["domain_rules"]})
        self.assertEqual(self.config["schema_version"], 3)
        self.assertIn("domain/", self.config["managed_prefixes"])
        self.assertIn("channel/", self.config["managed_prefixes"])
        channels = {label["name"] for label in self.config["labels"] if label["name"].startswith("channel/")}
        self.assertEqual(channels, {"channel/develop", "channel/daily", "channel/weekly", "channel/stable"})
        for rule in self.config["domain_rules"]:
            self.assertTrue(all(path.startswith(("lib/domains/", "test/domains/", "integration_test/domains/")) for path in rule["paths"]))


if __name__ == "__main__":
    unittest.main()
