#!/usr/bin/env python3
"""Unit tests for the unified FoodSavr developer CLI (./foodsavr + scripts/cli/)."""

from __future__ import annotations

import io
import json
import os
import subprocess
import sys
import tempfile
import unittest
from contextlib import redirect_stderr, redirect_stdout
from pathlib import Path
from unittest.mock import MagicMock, patch

ROOT = Path(__file__).resolve().parents[2]
CLI_DIR = Path(__file__).resolve().parent
if str(CLI_DIR) not in sys.path:
    sys.path.insert(0, str(CLI_DIR))

import checks  # noqa: E402
import common  # noqa: E402
import emulators  # noqa: E402
import foodsavr  # noqa: E402
import handlers  # noqa: E402


class CliContractTest(unittest.TestCase):
    def test_top_level_dev_commands_are_bounded_to_ten(self):
        self.assertEqual(len(foodsavr.TOP_LEVEL_COMMANDS), 10)
        names = [name for name, _ in foodsavr.TOP_LEVEL_COMMANDS]
        self.assertEqual(names, ["setup", "run", "check", "work", "pr", "deploy", "agents", "doctor", "todo", "e2e"])

    def test_help_prints_overview_and_exits_zero(self):
        proc = subprocess.run(
            [str(ROOT / "foodsavr"), "--help"],
            cwd=ROOT,
            capture_output=True,
            text=True,
            stdin=subprocess.DEVNULL,
        )
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertIn("Developer commands:", proc.stdout)
        self.assertIn("App runtime:", proc.stdout)
        self.assertIn("app", proc.stdout)

    def test_bare_off_tty_prints_overview_and_exits_nonzero_without_hanging(self):
        proc = subprocess.run(
            [str(ROOT / "foodsavr")],
            cwd=ROOT,
            capture_output=True,
            text=True,
            stdin=subprocess.DEVNULL,
            timeout=10,
        )
        self.assertEqual(proc.returncode, 2)
        self.assertIn("Developer commands:", proc.stdout)

    def test_bare_on_tty_launches_interactive_flow(self):
        with patch.object(foodsavr, "is_interactive_tty", return_value=True), \
                patch.object(foodsavr, "run_interactive", return_value=0) as interactive:
            code = foodsavr.main([])
        self.assertEqual(code, 0)
        interactive.assert_called_once()

    def test_unknown_command_exits_nonzero_with_suggestions(self):
        proc = subprocess.run(
            [str(ROOT / "foodsavr"), "deply"],
            cwd=ROOT,
            capture_output=True,
            text=True,
            stdin=subprocess.DEVNULL,
        )
        self.assertEqual(proc.returncode, 2)
        self.assertIn("invalid choice: 'deply'", proc.stderr)
        self.assertIn("Did you mean: deploy?", proc.stderr)

    def test_totally_bogus_command_never_silently_exits_zero(self):
        proc = subprocess.run(
            [str(ROOT / "foodsavr"), "totally-bogus-target"],
            cwd=ROOT,
            capture_output=True,
            text=True,
            stdin=subprocess.DEVNULL,
        )
        self.assertEqual(proc.returncode, 2)
        self.assertIn("totally-bogus-target", proc.stderr)

    def test_unknown_flag_exits_nonzero(self):
        proc = subprocess.run(
            [str(ROOT / "foodsavr"), "check", "--not-a-real-flag"],
            cwd=ROOT,
            capture_output=True,
            text=True,
            stdin=subprocess.DEVNULL,
        )
        self.assertEqual(proc.returncode, 2)
        self.assertIn("unrecognized arguments", proc.stderr)

    def test_firebase_options_is_not_called_at_cli_parse_time(self):
        with patch.object(handlers, "firebase_define_flags") as fb, \
                patch.object(handlers, "run_cmd", return_value=0):
            self.assertEqual(foodsavr.main(["pr", "validate", "--ref", "develop"]), 0)
            self.assertEqual(foodsavr.main(["check", "web-js"]), 0)
        fb.assert_not_called()


class MutationSafetyTest(unittest.TestCase):
    def test_version_bump_defaults_to_dry_run_and_requires_apply(self):
        calls: list[list[str]] = []

        def fake_run(argv, **kwargs):
            calls.append(argv)
            return 0

        with patch.object(handlers, "run_cmd", side_effect=fake_run):
            self.assertEqual(foodsavr.main(["run", "version-bump", "patch"]), 0)
            self.assertEqual(foodsavr.main(["run", "version-bump", "minor", "--apply"]), 0)
            self.assertEqual(foodsavr.main(["run", "version-bump", "major", "--apply", "--dry-run"]), 0)

        self.assertEqual(calls[0], ["dart", "run", "scripts/version/bump_version.dart", "patch", "--dry-run"])
        self.assertEqual(calls[1], ["dart", "run", "scripts/version/bump_version.dart", "minor"])
        self.assertEqual(calls[2], ["dart", "run", "scripts/version/bump_version.dart", "major", "--dry-run"])

    def test_setup_infra_defaults_to_plan_and_applies_only_with_apply(self):
        calls: list[tuple[list[str], dict | None]] = []

        def fake_run(argv, **kwargs):
            calls.append((argv, kwargs.get("env")))
            return 0

        with patch.object(handlers, "run_cmd", side_effect=fake_run):
            self.assertEqual(foodsavr.main(["setup", "infra", "gcp", "--env", "test"]), 0)
            self.assertEqual(foodsavr.main(["setup", "infra", "gcp", "--env", "test", "--apply"]), 0)
            self.assertEqual(foodsavr.main(["setup", "infra", "gcp", "--env", "test", "--apply", "--dry-run"]), 0)
            self.assertEqual(foodsavr.main(["setup", "infra", "github"]), 0)
            self.assertEqual(foodsavr.main(["setup", "infra", "github", "--apply"]), 0)

        self.assertEqual(calls[0][0], ["bash", "scripts/infra/apply.sh", "plan"])
        self.assertEqual(calls[0][1]["ENV"], "test")
        self.assertEqual(calls[1][0], ["bash", "scripts/infra/apply.sh", "apply"])
        self.assertEqual(calls[2][0], ["bash", "scripts/infra/apply.sh", "plan"])
        self.assertEqual(calls[3][0], ["bash", "scripts/infra/apply-github.sh", "plan"])
        self.assertEqual(calls[4][0], ["bash", "scripts/infra/apply-github.sh", "apply"])

    def test_setup_secrets_lists_when_empty_and_dry_runs_by_default_when_named(self):
        calls: list[list[str]] = []
        with patch.object(handlers, "run_cmd", side_effect=lambda argv, **kw: calls.append(argv) or 0):
            self.assertEqual(foodsavr.main(["setup", "secrets"]), 0)
            self.assertEqual(foodsavr.main(["setup", "secrets", "API_KEY"]), 0)
            self.assertEqual(foodsavr.main(["setup", "secrets", "API_KEY", "--apply"]), 0)
            self.assertEqual(foodsavr.main(["setup", "secrets", "--group", "firebase", "--apply", "--dry-run"]), 0)

        self.assertIn("--list", calls[0])
        self.assertIn("--dry-run", calls[1])
        self.assertIn("API_KEY", calls[1])
        self.assertNotIn("--dry-run", calls[2])
        self.assertIn("--dry-run", calls[3])

    def test_deploy_web_defaults_to_plan_and_passes_yes_with_apply(self):
        calls: list[list[str]] = []
        with patch.object(handlers, "run_cmd", side_effect=lambda argv, **kw: calls.append(argv) or 0):
            self.assertEqual(foodsavr.main(["deploy", "web", "--env", "test", "--channel", "daily"]), 0)
            self.assertEqual(foodsavr.main(["deploy", "web", "--env", "test", "--apply"]), 0)
            self.assertEqual(foodsavr.main(["deploy", "web", "--env", "test", "--yes", "--dry-run"]), 0)

        self.assertIn("--plan", calls[0])
        self.assertNotIn("--yes", calls[0])
        self.assertIn("--yes", calls[1])
        self.assertNotIn("--plan", calls[1])
        self.assertIn("--plan", calls[2])
        self.assertNotIn("--yes", calls[2])

    def test_deploy_rules_defaults_to_dry_run(self):
        buf = io.StringIO()
        with patch.object(handlers, "_resolve_manifest_project_id", return_value="demo-proj"), \
                patch.object(handlers, "run_cmd") as run_mock, \
                redirect_stdout(buf):
            code = foodsavr.main(["deploy", "rules", "--env", "production"])
        self.assertEqual(code, 0)
        self.assertIn("[dry-run]", buf.getvalue())
        self.assertIn("demo-proj", buf.getvalue())
        run_mock.assert_not_called()

    def test_deploy_remote_config_publish_defaults_to_plan(self):
        calls: list[list[str]] = []
        with patch.object(handlers, "run_cmd", side_effect=lambda argv, **kw: calls.append(argv) or 0):
            self.assertEqual(foodsavr.main(["deploy", "remote-config", "publish", "--env", "test"]), 0)
            self.assertEqual(foodsavr.main(["deploy", "remote-config", "publish", "--env", "test", "--apply"]), 0)
        self.assertEqual(calls[0][2:5], ["plan", "--env", "test"])
        self.assertEqual(calls[1][2:5], ["apply", "--env", "test"])

    def test_pr_merge_and_gate_default_to_dry_run(self):
        calls: list[list[str]] = []
        with patch.object(handlers, "run_cmd", side_effect=lambda argv, **kw: calls.append(argv) or 0), \
                patch.object(handlers, "resolve_github_repo", return_value="owner/repo"):
            self.assertEqual(foodsavr.main(["pr", "merge", "--pr", "42"]), 0)
            self.assertEqual(foodsavr.main(["pr", "merge", "--pr", "42", "--apply"]), 0)
            self.assertEqual(foodsavr.main(["pr", "gate"]), 0)
            self.assertEqual(foodsavr.main(["pr", "gate", "--apply"]), 0)
        self.assertNotIn("--apply", calls[0])
        self.assertIn("--apply", calls[1])
        self.assertNotIn("--apply", calls[2])
        self.assertIn("--apply", calls[3])

    def test_work_linkmap_validate_and_mutations_dry_run_by_default(self):
        out = io.StringIO()
        with redirect_stdout(out):
            self.assertEqual(foodsavr.main(["work", "linkmap", "validate"]), 0)
        self.assertIn("ok:", out.getvalue())

        with tempfile.TemporaryDirectory() as tmp:
            map_path = Path(tmp) / "lm.json"
            map_path.write_text(
                json.dumps({"sources": [{"id": "a", "kind": "fixture"}], "links": []}),
                encoding="utf-8",
            )
            rel = map_path.relative_to(ROOT) if str(map_path).startswith(str(ROOT)) else None
            args = ["work", "linkmap", "add-link", "l1", "a", "a", "k", "--map", str(map_path)]
            out = io.StringIO()
            with redirect_stdout(out):
                self.assertEqual(foodsavr.main(args), 0)
            self.assertIn("dry-run", out.getvalue())
            self.assertEqual(json.loads(map_path.read_text(encoding="utf-8"))["links"], [])
            with redirect_stdout(out):
                self.assertEqual(foodsavr.main([*args, "--apply"]), 0)
            self.assertEqual(len(json.loads(map_path.read_text(encoding="utf-8"))["links"]), 1)
            assert rel is None  # map outside repo root used via absolute path

    def test_pr_risk_bypass_validates_inputs(self):
        err = io.StringIO()
        with redirect_stderr(err):
            code = foodsavr.main(["pr", "risk-bypass", "on", "--severity", "low", "--until", "bad-date"])
        self.assertEqual(code, 2)
        self.assertIn("YYYY-MM-DD", err.getvalue())

        calls: list[tuple[list[str], bool]] = []
        with patch.object(handlers, "run_cmd", side_effect=lambda argv, **kw: calls.append((argv, kw.get("dry_run", False))) or 0):
            code = foodsavr.main(["pr", "risk-bypass", "on", "--severity", "medium", "--until", "2027-01-15", "--dry-run"])
        self.assertEqual(code, 0)
        self.assertEqual(calls[0][0], ["gh", "variable", "set", "RISK_BYPASS", "--body", "medium;2027-01-15"])
        self.assertTrue(calls[0][1])

    def test_run_seed_remote_defaults_to_dry_run(self):
        buf = io.StringIO()
        with patch.object(handlers, "run_cmd") as run_mock, redirect_stdout(buf):
            code = foodsavr.main(["run", "seed", "--remote-config", "creds.json"])
        self.assertEqual(code, 0)
        self.assertIn("[dry-run]", buf.getvalue())
        run_mock.assert_not_called()

    def test_run_web_golden_path_orders_emulators_build_serve_and_prints_e2e(self):
        calls: list[str] = []

        def fake_run_cmd(argv, **kwargs):
            calls.append(" ".join(argv))
            return 0

        buf = io.StringIO()
        with (
            patch.object(handlers, "ensure_deps", side_effect=lambda root: calls.append("deps") or 0),
            patch.object(handlers, "start_emulators", side_effect=lambda root: calls.append("emulators") or 0),
            patch.object(handlers, "_build_web_bundle", side_effect=lambda root, base_href: calls.append(f"build:{base_href}") or 0),
            patch.object(handlers, "run_cmd", side_effect=fake_run_cmd),
            redirect_stdout(buf),
        ):
            code = foodsavr.main(["run", "web"])
        self.assertEqual(code, 0)
        self.assertEqual(calls[:3], ["deps", "emulators", "build:/"])
        self.assertTrue(calls[-1].endswith("http.server 8738"), calls[-1])
        out = buf.getvalue()
        self.assertIn("http://localhost:8738", out)
        self.assertIn("BASE_URL=http://localhost:8738", out)
        self.assertIn("FIREBASE_AUTH_EMULATOR_HOST=localhost:4337", out)
        self.assertIn("FIREBASE_FIRESTORE_EMULATOR_HOST=localhost:8737", out)
        self.assertIn("npx playwright test --project=smoke", out)

    def test_run_web_stops_when_emulators_fail(self):
        with (
            patch.object(handlers, "ensure_deps", return_value=0),
            patch.object(handlers, "start_emulators", return_value=1),
            patch.object(handlers, "_build_web_bundle") as build_mock,
            patch.object(handlers, "run_cmd") as run_mock,
        ):
            code = foodsavr.main(["run", "web"])
        self.assertEqual(code, 1)
        build_mock.assert_not_called()
        run_mock.assert_not_called()

    def test_agents_disable_orphaned_defaults_to_safe(self):
        calls: list[list[str]] = []
        with patch.object(handlers, "run_cmd", side_effect=lambda argv, **kw: calls.append(argv) or 0):
            self.assertEqual(foodsavr.main(["agents", "disable-orphaned-workflows"]), 0)
            self.assertEqual(foodsavr.main(["agents", "disable-orphaned-workflows", "--apply"]), 0)
        self.assertEqual(calls[0], ["scripts/agents/agentctl", "workflow", "disable-orphaned"])
        self.assertEqual(calls[1], ["scripts/agents/agentctl", "workflow", "disable-orphaned", "--apply"])


class AppDispatcherTest(unittest.TestCase):
    def test_app_dispatch_uses_env_override(self):
        calls: list[list[str]] = []
        with patch.dict(os.environ, {"FOODSAVR_APP_CLI": "python3 /tmp/fake_app.py"}), \
                patch.object(handlers, "run_cmd", side_effect=lambda argv, **kw: calls.append(argv) or 0):
            code = foodsavr.main(["app", "inventory", "list", "--json"])
        self.assertEqual(code, 0)
        self.assertEqual(calls[0], ["python3", "/tmp/fake_app.py", "inventory", "list", "--json"])

    def test_app_dispatch_reads_manifest(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            manifest = root / ".agents/cli/app.json"
            manifest.parent.mkdir(parents=True)
            manifest.write_text(json.dumps({"argv": ["dart", "run", "packages/cli/bin/app.dart"]}), encoding="utf-8")
            with patch.dict(os.environ, {}, clear=False):
                os.environ.pop("FOODSAVR_APP_CLI", None)
                self.assertEqual(handlers.discover_app_cli(root), ["dart", "run", "packages/cli/bin/app.dart"])

    def test_app_dispatch_exits_2_when_not_installed(self):
        with tempfile.TemporaryDirectory() as tmp:
            err = io.StringIO()
            with patch.dict(os.environ, {}, clear=False), \
                    patch.object(foodsavr, "resolve_root", return_value=Path(tmp)), \
                    redirect_stderr(err):
                os.environ.pop("FOODSAVR_APP_CLI", None)
                code = foodsavr.main(["app", "--help"])
            self.assertEqual(code, 2)
            self.assertIn("no text-mode app CLI entrypoint", err.getvalue())

    def test_app_dispatch_bootstraps_dart_package_deps(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            pkg = root / "packages/foodsavr_cli"
            (pkg / "bin").mkdir(parents=True)
            (pkg / "pubspec.yaml").write_text("name: foodsavr_cli\n", encoding="utf-8")
            (pkg / "bin/foodsavr.dart").write_text("void main() {}\n", encoding="utf-8")
            pub_calls: list[list[str]] = []
            run_calls: list[list[str]] = []

            def fake_subproc(argv, **kw):
                pub_calls.append(argv)
                return type("P", (), {"returncode": 0})()

            with patch.dict(os.environ, {}, clear=False), \
                    patch.object(foodsavr, "resolve_root", return_value=root), \
                    patch.object(handlers.subprocess, "run", side_effect=fake_subproc), \
                    patch.object(handlers, "run_cmd", side_effect=lambda argv, **kw: run_calls.append(argv) or 0):
                os.environ.pop("FOODSAVR_APP_CLI", None)
                self.assertEqual(foodsavr.main(["app", "status", "--json"]), 0)
            self.assertEqual(pub_calls, [["dart", "pub", "--directory", str(pkg.resolve()), "get"]])
            self.assertEqual(run_calls, [["dart", "run", "packages/foodsavr_cli/bin/foodsavr.dart", "status", "--json"]])

            # When package_config.json already exists, pub get is skipped.
            (pkg / ".dart_tool").mkdir()
            (pkg / ".dart_tool/package_config.json").write_text("{}", encoding="utf-8")
            pub_calls.clear()
            with patch.dict(os.environ, {}, clear=False), \
                    patch.object(foodsavr, "resolve_root", return_value=root), \
                    patch.object(handlers.subprocess, "run", side_effect=fake_subproc), \
                    patch.object(handlers, "run_cmd", side_effect=lambda argv, **kw: 0):
                os.environ.pop("FOODSAVR_APP_CLI", None)
                self.assertEqual(foodsavr.main(["app", "status"]), 0)
            self.assertEqual(pub_calls, [])


class EmulatorsTest(unittest.TestCase):
    def test_ensure_firebase_json_writes_expected_ports(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            emulators.ensure_firebase_json(root)
            content = (root / "firebase.json").read_text(encoding="utf-8")
            self.assertIn(f'"auth": {{ "port": {emulators.AUTH_PORT} }}', content)
            self.assertIn(f'"firestore": {{ "port": {emulators.FIRESTORE_PORT} }}', content)
            self.assertIn(f'"ui": {{ "enabled": true, "port": {emulators.UI_PORT} }}', content)

    def test_ensure_firebase_json_rejects_broken_symlink(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "firebase.json").symlink_to(root / "does-not-exist.json")
            with self.assertRaisesRegex(RuntimeError, "broken symlink"):
                emulators.ensure_firebase_json(root)

    def test_detect_port_status_reports_already_free_and_busy(self):
        with patch.object(emulators.shutil, "which", return_value="/usr/bin/lsof"), \
                patch.object(emulators, "hidden_listen_ports", return_value=set()):
            with patch.object(emulators, "port_listeners", side_effect=lambda p: [("12", "java")] if p in (8737, 4337) else []):
                kind, _ = emulators.detect_port_status()
                self.assertEqual(kind, "already")
            with patch.object(emulators, "port_listeners", return_value=[]):
                kind, _ = emulators.detect_port_status()
                self.assertEqual(kind, "free")
            with patch.object(emulators, "port_listeners", side_effect=lambda p: [("99", "nginx")] if p == 8737 else []):
                kind, lines = emulators.detect_port_status()
                self.assertEqual(kind, "busy")
                self.assertTrue(any("nginx" in line for line in lines))


class ChecksPipelineTest(unittest.TestCase):
    def test_check_hash_moves_with_locks_and_assets_and_ignores_readme(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            for rel in (
                "lib/main.dart",
                "packages/core/pubspec.yaml",
                "packages/core/pubspec.lock",
                "assets/translations/en-US.json",
                "pubspec.yaml",
                "analysis_options.yaml",
            ):
                p = root / rel
                p.parent.mkdir(parents=True, exist_ok=True)
                p.write_text("v1\n", encoding="utf-8")
            (root / "README.md").write_text("v1\n", encoding="utf-8")

            base = checks.compute_check_hash(root)
            (root / "packages/core/pubspec.lock").write_text("v2\n", encoding="utf-8")
            after_lock = checks.compute_check_hash(root)
            self.assertNotEqual(after_lock, base)
            (root / "assets/translations/en-US.json").write_text("v2\n", encoding="utf-8")
            after_asset = checks.compute_check_hash(root)
            self.assertNotEqual(after_asset, after_lock)
            (root / "README.md").write_text("v2\n", encoding="utf-8")
            self.assertEqual(checks.compute_check_hash(root), after_asset)

    def test_pipeline_rewrites_before_verifying_and_covers_ci_checkers(self):
        names = [name for name, _ in checks.CHECK_PIPELINE_STEPS]
        for rewrite in ("fix", "fmt"):
            for verify in ("analyze", "test"):
                self.assertLess(names.index(rewrite), names.index(verify), names)
        for required in ("analyze", "test", "locale-check", "shape-sync", "di-roots", "domain-imports", "web-js"):
            self.assertIn(required, names)

    def test_empty_test_selection_exits_nonzero(self):
        fake_ci = MagicMock()
        fake_ci.ci_filters.return_value = {"dart": True}
        fake_proc = subprocess.CompletedProcess(["dart"], 0, "files=\n", "")
        err = io.StringIO()
        with patch.object(checks, "_load_local_ci", return_value=fake_ci), \
                patch.object(checks, "_changed_files_for_tests", return_value=(["lib/main.dart"], False)), \
                patch.object(checks.subprocess, "run", return_value=fake_proc), \
                redirect_stderr(err):
            code = checks.run_selected_tests(ROOT, skip_deps=True)
        self.assertEqual(code, 1)
        self.assertIn("empty", err.getvalue())

    def test_bypass_commands_all_resolve_in_cli_registry(self):
        registered = foodsavr.registered_command_paths()
        for cmd in foodsavr.BYPASS_COMMANDS:
            self.assertIn(cmd, registered, f"bypass command '{cmd}' is not registered in foodsavr CLI")

    def test_passthrough_forwards_flags_without_intercepting_help(self):
        with patch.object(handlers, "run_cmd", return_value=0) as run_mock:
            code = foodsavr.main(["agents", "status", "--help"])
            self.assertEqual(code, 0)
            called_cmd = run_mock.call_args.args[0]
            self.assertEqual(called_cmd[-1], "--help")
            self.assertIn("agentctl", called_cmd[0])
            self.assertEqual(called_cmd[1], "status")

            code = foodsavr.main(["work", "bisect", "--help"])
            self.assertEqual(code, 0)
            called_cmd = run_mock.call_args.args[0]
            self.assertEqual(called_cmd[-1], "--help")
            self.assertIn("git_bisect.py", called_cmd[1])

    def test_setup_wizard_direct_invocation_prints_help(self):
        proc = subprocess.run(
            [sys.executable, str(ROOT / "scripts/setup/wizard.py"), "--help"],
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(proc.returncode, 0)
        self.assertIn("usage:", proc.stdout.lower())


if __name__ == "__main__":
    unittest.main()
