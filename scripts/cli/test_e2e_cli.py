#!/usr/bin/env python3
"""Unit tests for the `./foodsavr e2e` entry points (issue #696)."""

from __future__ import annotations

import io
import json
import subprocess
import sys
import unittest
from contextlib import redirect_stderr, redirect_stdout
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
CLI_DIR = Path(__file__).resolve().parent
if str(CLI_DIR) not in sys.path:
    sys.path.insert(0, str(CLI_DIR))

import e2e  # noqa: E402
import emulators  # noqa: E402
import foodsavr  # noqa: E402


def run_cli(argv: list[str]) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        [str(ROOT / "foodsavr"), *argv],
        cwd=ROOT,
        capture_output=True,
        text=True,
        stdin=subprocess.DEVNULL,
        timeout=30,
    )


class E2eParserTest(unittest.TestCase):
    def test_e2e_command_paths_are_registered(self):
        registered = foodsavr.registered_command_paths()
        for path in (
            "e2e",
            "e2e app",
            "e2e app start",
            "e2e app stop",
            "e2e app status",
            "e2e app seed",
            "e2e browser",
            "e2e browser open",
            "e2e browser status",
            "e2e browser playwright",
        ):
            self.assertIn(path, registered)

    def test_overview_lists_e2e(self):
        proc = run_cli(["--help"])
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertIn("e2e", proc.stdout)

    def test_e2e_help_lists_both_entry_points(self):
        proc = run_cli(["e2e", "--help"])
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertIn("app", proc.stdout)
        self.assertIn("browser", proc.stdout)

    def test_subcommand_help_exits_zero(self):
        for argv in (["e2e", "app", "start", "--help"], ["e2e", "browser", "playwright", "--help"]):
            proc = run_cli(argv)
            self.assertEqual(proc.returncode, 0, proc.stderr)
            self.assertIn("usage:", proc.stdout.lower())

    def test_unknown_e2e_action_exits_2_with_suggestion(self):
        proc = run_cli(["e2e", "appl"])
        self.assertEqual(proc.returncode, 2)
        self.assertIn("invalid choice: 'appl'", proc.stderr)
        self.assertIn("Did you mean: app?", proc.stderr)

    def test_bare_e2e_exits_2(self):
        proc = run_cli(["e2e"])
        self.assertEqual(proc.returncode, 2)
        self.assertIn("Usage: ./foodsavr e2e", proc.stderr)

    def test_serve_web_port_is_a_shared_constant(self):
        self.assertEqual(e2e.SERVE_WEB_PORT, emulators.SERVE_WEB_PORT)
        self.assertEqual(e2e.SERVE_WEB_PORT, 8738)


class E2eAppTest(unittest.TestCase):
    def test_status_ready_exits_zero_and_prints_json(self):
        out = io.StringIO()
        with patch.object(e2e, "detect_port_status", return_value=("already", [])), \
                patch.object(e2e, "port_listeners", return_value=[("41", "python3")]), \
                redirect_stdout(out):
            code = foodsavr.main(["e2e", "app", "status", "--json"])
        self.assertEqual(code, 0)
        payload = json.loads(out.getvalue())
        self.assertEqual(payload["emulators"]["state"], "already")
        self.assertEqual(payload["emulators"]["auth_port"], emulators.AUTH_PORT)
        self.assertEqual(payload["emulators"]["firestore_port"], emulators.FIRESTORE_PORT)
        self.assertTrue(payload["web_server"]["up"])
        self.assertEqual(payload["web_server"]["port"], emulators.SERVE_WEB_PORT)

    def test_status_down_exits_one(self):
        with patch.object(e2e, "detect_port_status", return_value=("free", [])), \
                patch.object(e2e, "port_listeners", return_value=[]):
            code = foodsavr.main(["e2e", "app", "status"])
        self.assertEqual(code, 1)

    def test_start_runs_emulators_build_and_server(self):
        out = io.StringIO()
        with patch.object(e2e, "detect_port_status", return_value=("free", [])), \
                patch.object(e2e, "start_emulators", return_value=0) as start_emu, \
                patch.object(e2e, "stop_emulators", return_value=0) as stop_emu, \
                patch.object(e2e, "build_web", return_value=0) as build, \
                patch.object(e2e, "start_web_server", return_value=(0, True)) as serve, \
                redirect_stdout(out):
            code = foodsavr.main(["e2e", "app", "start"])
        self.assertEqual(code, 0)
        start_emu.assert_called_once()
        build.assert_called_once()
        serve.assert_called_once()
        self.assertEqual(serve.call_args.args[1], emulators.SERVE_WEB_PORT)
        self.assertIn(f"http://localhost:{emulators.SERVE_WEB_PORT}", out.getvalue())
        stop_emu.assert_not_called()  # success keeps the environment up

    def test_start_busy_emulator_ports_exits_1_without_building(self):
        with patch.object(e2e, "detect_port_status", return_value=("busy", ["Firestore port 8737: nginx"])), \
                patch.object(e2e, "start_emulators", return_value=1), \
                patch.object(e2e, "build_web") as build:
            code = foodsavr.main(["e2e", "app", "start"])
        self.assertEqual(code, 1)
        build.assert_not_called()

    def test_start_build_failure_tears_down_owned_emulators(self):
        with patch.object(e2e, "detect_port_status", return_value=("free", [])), \
                patch.object(e2e, "start_emulators", return_value=0), \
                patch.object(e2e, "stop_emulators", return_value=0) as stop_emu, \
                patch.object(e2e, "build_web", return_value=1):
            code = foodsavr.main(["e2e", "app", "start"])
        self.assertEqual(code, 1)
        stop_emu.assert_called_once()

    def test_stop_tears_down_server_and_emulators(self):
        with patch.object(e2e, "stop_web_server", return_value=True) as stop_web, \
                patch.object(e2e, "stop_emulators", return_value=0) as stop_emu:
            code = foodsavr.main(["e2e", "app", "stop"])
        self.assertEqual(code, 0)
        stop_web.assert_called_once()
        stop_emu.assert_called_once()

    def test_seed_starts_emulators_and_runs_seeder(self):
        calls: list[list[str]] = []
        with patch.object(e2e, "start_emulators", return_value=0), \
                patch.object(e2e, "run_cmd", side_effect=lambda argv, **kw: calls.append(argv) or 0):
            code = foodsavr.main(["e2e", "app", "seed"])
        self.assertEqual(code, 0)
        self.assertEqual(calls, [["dart", "run", "scripts/seed_database.dart"]])


class E2eBrowserTest(unittest.TestCase):
    def _playwright(self, argv: list[str], *, run_code: int = 0):
        calls: list[dict] = []
        stops: list[str] = []

        def fake_run(argv, **kwargs):
            calls.append({"argv": list(argv), **kwargs})
            return run_code

        patches = [
            patch.object(e2e, "detect_port_status", return_value=("already", [])),
            patch.object(e2e, "start_emulators", return_value=0),
            patch.object(e2e, "stop_emulators", side_effect=lambda: stops.append("emulators") or 0),
            patch.object(e2e, "port_listeners", return_value=[("9", "python3")]),
            patch.object(e2e, "build_web", return_value=0),
            patch.object(e2e, "start_web_server", return_value=(0, True)),
            patch.object(e2e, "stop_web_server", side_effect=lambda root, port: stops.append(f"web:{port}") or True),
            patch.object(e2e, "_playwright_deps_installed", return_value=True),
            patch.object(e2e, "run_cmd", side_effect=fake_run),
        ]
        for p in patches:
            p.start()
        try:
            out = io.StringIO()
            with redirect_stdout(out):
                code = foodsavr.main(argv)
        finally:
            for p in patches:
                p.stop()
        return code, calls, stops, out.getvalue()

    def test_playwright_invocation_uses_dedicated_ports_and_all_projects(self):
        code, calls, stops, _out = self._playwright(["e2e", "browser", "playwright", "auth.spec.ts"])
        self.assertEqual(code, 0)
        self.assertEqual(len(calls), 1)
        call = calls[0]
        self.assertEqual(
            call["argv"][:4],
            ["npx", "playwright", "test", "--project=smoke"],
        )
        self.assertIn("--project=chromium", call["argv"])
        self.assertIn("--project=mobile-chrome", call["argv"])
        self.assertIn("tests/auth.spec.ts", call["argv"])
        self.assertEqual(call["cwd"], ROOT / "test/e2e")
        env = call["env"]
        self.assertEqual(env["BASE_URL"], f"http://localhost:{emulators.SERVE_WEB_PORT}")
        self.assertEqual(env["FIREBASE_AUTH_EMULATOR_HOST"], f"localhost:{emulators.AUTH_PORT}")
        self.assertEqual(env["FIRESTORE_EMULATOR_HOST"], f"localhost:{emulators.FIRESTORE_PORT}")
        # Server and emulators were already up: nothing owned, nothing torn down.
        self.assertEqual(stops, [])

    def test_playwright_project_filter(self):
        code, calls, _stops, _out = self._playwright(
            ["e2e", "browser", "playwright", "--project", "smoke", "app.smoke.spec.ts"]
        )
        self.assertEqual(code, 0)
        self.assertEqual(calls[0]["argv"][3:], ["--project=smoke", "tests/app.smoke.spec.ts"])

    def test_playwright_unknown_spec_exits_2(self):
        err = io.StringIO()
        with redirect_stderr(err):
            code = foodsavr.main(["e2e", "browser", "playwright", "nope.spec.ts"])
        self.assertEqual(code, 2)
        self.assertIn("spec not found", err.getvalue())
        self.assertIn("app.smoke.spec.ts", err.getvalue())

    def test_playwright_tears_down_owned_processes_on_failure(self):
        calls: list[dict] = []
        stops: list[str] = []

        def fake_run(argv, **kwargs):
            calls.append({"argv": list(argv), **kwargs})
            return 3  # playwright failure exit code propagates

        with patch.object(e2e, "detect_port_status", return_value=("free", [])), \
                patch.object(e2e, "start_emulators", return_value=0), \
                patch.object(e2e, "stop_emulators", side_effect=lambda: stops.append("emulators") or 0), \
                patch.object(e2e, "port_listeners", return_value=[]), \
                patch.object(e2e, "build_web", return_value=0), \
                patch.object(e2e, "start_web_server", return_value=(0, True)), \
                patch.object(e2e, "stop_web_server", side_effect=lambda root, port: stops.append(f"web:{port}") or True), \
                patch.object(e2e, "_playwright_deps_installed", return_value=True), \
                patch.object(e2e, "run_cmd", side_effect=fake_run):
            code = foodsavr.main(["e2e", "browser", "playwright", "--project", "smoke"])
        self.assertEqual(code, 3)
        self.assertIn(f"web:{emulators.SERVE_WEB_PORT}", stops)
        self.assertIn("emulators", stops)

    def test_playwright_no_teardown_keeps_owned_processes(self):
        stops: list[str] = []
        with patch.object(e2e, "detect_port_status", return_value=("free", [])), \
                patch.object(e2e, "start_emulators", return_value=0), \
                patch.object(e2e, "stop_emulators", side_effect=lambda: stops.append("emulators") or 0), \
                patch.object(e2e, "port_listeners", return_value=[]), \
                patch.object(e2e, "build_web", return_value=0), \
                patch.object(e2e, "start_web_server", return_value=(0, True)), \
                patch.object(e2e, "stop_web_server", side_effect=lambda root, port: stops.append("web") or True), \
                patch.object(e2e, "_playwright_deps_installed", return_value=True), \
                patch.object(e2e, "run_cmd", return_value=0):
            code = foodsavr.main(["e2e", "browser", "playwright", "--no-teardown"])
        self.assertEqual(code, 0)
        self.assertEqual(stops, [])

    def test_browser_open_requires_a_listener(self):
        err = io.StringIO()
        with patch.object(e2e, "port_listeners", return_value=[]), redirect_stderr(err):
            code = foodsavr.main(["e2e", "browser", "open"])
        self.assertEqual(code, 1)
        self.assertIn("e2e app start", err.getvalue())

    def test_browser_open_uses_default_base_url(self):
        opened: list[str] = []
        with patch.object(e2e, "port_listeners", return_value=[("9", "python3")]), \
                patch.object(e2e, "_open_url", side_effect=lambda url: opened.append(url) or 0):
            code = foodsavr.main(["e2e", "browser", "open"])
        self.assertEqual(code, 0)
        self.assertEqual(opened, [f"http://localhost:{emulators.SERVE_WEB_PORT}"])

    def test_browser_status_prints_endpoints(self):
        out = io.StringIO()
        with patch.object(e2e, "detect_port_status", return_value=("already", [])), \
                redirect_stdout(out):
            code = foodsavr.main(["e2e", "browser", "status"])
        self.assertEqual(code, 0)
        text = out.getvalue()
        self.assertIn(f"BASE_URL: http://localhost:{emulators.SERVE_WEB_PORT}", text)
        self.assertIn(f"localhost:{emulators.AUTH_PORT}", text)
        self.assertIn(f"localhost:{emulators.FIRESTORE_PORT}", text)


if __name__ == "__main__":
    unittest.main()
