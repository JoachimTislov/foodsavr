#!/usr/bin/env python3
import subprocess
import sys
import tempfile
import unittest
from contextlib import redirect_stdout
from io import StringIO
from pathlib import Path
from unittest.mock import call, patch

sys.path.insert(0, str(Path(__file__).resolve().parent))
import humanctl as hc  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]


class MenuResolvesTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.registry = hc.load_registry()
        cls.entries = hc.all_entries(cls.registry)
        cls.commands = hc.cli_commands()

    def test_every_entry_resolves_to_a_cli_command_or_script(self):
        self.assertEqual(hc.check_entries(self.registry, self.entries, self.commands), [])

    def test_unknown_command_is_not_registered(self):
        self.assertNotIn("definitely-not-a-command", self.commands)

    def test_every_script_under_scripts_human_is_in_the_menu(self):
        on_disk = {p.relative_to(ROOT).as_posix() for p in (ROOT / "scripts/human").glob("*/*.sh")}
        in_menu = {e.target for e in self.entries if e.kind == "script"}
        self.assertEqual(on_disk, in_menu)

    def test_every_bypass_command_is_in_the_menu(self):
        listed = {e.target for e in self.entries if e.kind == "cli"}
        for cmd in hc.declared_bypass_commands():
            self.assertTrue(cmd in listed or cmd in self.registry.excluded, cmd)

    def test_named_entries_exist(self):
        listed = {e.id for e in self.entries if e.kind == "cli"}
        required = {
            "setup", "infra-github", "infra-gcp", "secrets-rotate", "pr-merge", "validate", "promote",
            "deploy-web", "deploy-firestore-rules", "publish-remote-config", "release-candidate",
            "android-apk", "docs-publish", "deployment-poll", "monitor-web", "merge-gate",
            "disable-orphaned-workflows",
        }
        self.assertEqual(required - listed, set())

    def test_orphaned_workflow_menu_points_at_agentctl(self):
        entry = next(e for e in self.entries if e.id == "disable-orphaned-workflows")
        self.assertEqual(entry.target, "agents disable-orphaned-workflows")
        self.assertIn("agentctl workflow disable-orphaned", entry.title)

    def test_list_output_names_every_entry(self):
        text = hc.render_list(self.registry, self.entries)
        for entry in self.entries:
            self.assertIn(entry.id, text)

    def test_list_runs_without_a_terminal(self):
        listed = subprocess.run(
            ["python3", str(ROOT / "scripts/human/humanctl.py"), "--list"],
            cwd=ROOT, capture_output=True, text=True, stdin=subprocess.DEVNULL,
        )
        self.assertEqual(listed.returncode, 0, listed.stderr)
        self.assertIn("./foodsavr pr merge --pr <pr>", listed.stdout)
        cli_menu = subprocess.run(
            [str(ROOT / "foodsavr"), "doctor", "menu"],
            cwd=ROOT, capture_output=True, text=True, stdin=subprocess.DEVNULL,
        )
        self.assertEqual(cli_menu.returncode, 0, cli_menu.stderr)
        self.assertEqual(cli_menu.stdout, listed.stdout)

    def test_interactive_menu_refuses_without_a_terminal(self):
        out = subprocess.run(
            ["python3", str(ROOT / "scripts/human/humanctl.py")],
            capture_output=True, text=True, stdin=subprocess.DEVNULL,
        )
        self.assertEqual(out.returncode, 2)
        self.assertIn("interactive only", out.stderr)


class CheckEntriesTest(unittest.TestCase):
    def registry(self):
        return hc.Registry([("g", "Group")], [])

    def test_missing_cli_command_and_script_are_reported(self):
        entries = [
            hc.Entry("a", "g", "A", "cli", "gone cmd"),
            hc.Entry("b", "g", "B", "script", "scripts/human/none/missing.sh"),
            hc.Entry("c", "nogroup", "C", "cli", "present cmd"),
            hc.Entry("a", "g", "dup", "cli", "present cmd"),
        ]
        errors = hc.check_entries(self.registry(), entries, {"present cmd"})
        text = "\n".join(errors)
        self.assertIn("CLI command 'gone cmd' does not exist", text)
        self.assertIn("script scripts/human/none/missing.sh does not exist", text)
        self.assertIn("unknown group nogroup", text)
        self.assertIn("duplicate id a", text)

    def test_unlisted_bypass_command_is_reported(self):
        errors = hc.check_entries(self.registry(), [], set())
        self.assertTrue(any("is not in scripts/human/menu.toml" in e for e in errors))

    def test_excluded_bypass_command_is_accepted(self):
        registry = hc.Registry([("g", "Group")], [], excluded=hc.declared_bypass_commands())
        self.assertEqual(hc.check_entries(registry, [], set()), [])


class ParsingTest(unittest.TestCase):
    def test_confirmed_apply_replaces_dry_args_with_apply_args(self):
        entry = hc.Entry("x", "g", "X", "cli", "setup secrets", dry_args="--dry-run", apply_args="--apply")
        with patch.object(hc, "ask", return_value="yes"), patch.object(hc.subprocess, "run") as run:
            run.return_value.returncode = 0
            with redirect_stdout(StringIO()):
                hc.run_entry(entry)
        self.assertEqual(run.call_args_list, [
            call(["./foodsavr", "setup", "secrets", "--dry-run"], cwd=hc.ROOT),
            call(["./foodsavr", "setup", "secrets", "--apply"], cwd=hc.ROOT),
        ])

    def test_script_header_with_continuation(self):
        text = "#!/usr/bin/env bash\n#\n# Intent: login\n# Domain: firebase\n# Area: cli-token\n# Secrets: X\n# Why human: needs\n#   a browser.\n#\nset -e\n"
        header = hc.script_header(text)
        self.assertEqual(header["Intent"], "login")
        self.assertEqual(header["Why human"], "needs a browser.")

    def test_discovery_reads_headers(self):
        with tempfile.TemporaryDirectory() as tmp:
            human = Path(tmp) / "scripts/human"
            (human / "dom").mkdir(parents=True)
            (human / "dom/rotate-key.sh").write_text("#!/bin/bash\n# Intent: rotate\n# Domain: dom\n# Area: key\n# Why human: console\n")
            (entry,) = hc.discover_scripts(human, Path(tmp))
        self.assertEqual(entry.id, "dom/rotate-key")
        self.assertEqual(entry.target, "scripts/human/dom/rotate-key.sh")
        self.assertEqual(entry.needs, "console")

    def test_command_building(self):
        cli = hc.Entry("x", "g", "X", "cli", "pr merge")
        pr_var = hc.Var(flag="--pr", prompt="PR number", required=True)
        self.assertEqual(
            hc.command(cli, [(pr_var, "7")], ("--apply",)),
            ["./foodsavr", "pr", "merge", "--pr", "7", "--apply"],
        )
        script = hc.Entry("y", "g", "Y", "script", "scripts/human/a/b.sh", args="--role release-gate")
        self.assertEqual(hc.command(script, []), ["bash", "scripts/human/a/b.sh", "--role", "release-gate"])


if __name__ == "__main__":
    unittest.main()
