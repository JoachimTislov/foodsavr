#!/usr/bin/env python3
import json
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parent))
import assemble_channel_design as assemble  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]


class AssembleChannelDesignTest(unittest.TestCase):
    def test_release_channels_resolve_from_deploy_environment(self):
        self.assertEqual(assemble.resolve_channel({"RELEASE_CHANNEL": "weekly"}), "weekly")
        self.assertEqual(assemble.resolve_channel({"BRANCH": "daily"}), "daily")
        self.assertEqual(assemble.resolve_channel({"BRANCH": "feature"}), "develop")

    def test_design_surface_and_widgetbook_are_copied_beside_the_app(self):
        with tempfile.TemporaryDirectory() as tmp:
            repo = Path(tmp)
            (repo / "tool/widgetbook").mkdir(parents=True)
            (repo / "tool/widgetbook/main.dart").write_text("// catalog\n")
            (repo / "design/renders/pages").mkdir(parents=True)
            (repo / "design/index.html").write_text("<html>design</html>\n")
            (repo / "design/map.html").write_text("<html>map</html>\n")
            (repo / "design/map.json").write_text("{}\n")
            (repo / "design/renders/pages/screen.png").write_bytes(b"png")
            widgetbook = repo / "build/widgetbook"
            widgetbook.mkdir(parents=True)
            (widgetbook / "index.html").write_text("<html>widgetbook</html>\n")
            build_web = repo / "build/web"
            build_web.mkdir(parents=True)
            (build_web / "main.dart.js").write_text("release-app")
            (build_web / "index.html").write_text("app")

            assemble.assemble_channel_design(
                build_web, root=repo, channel="stable", sha="deadbeef", build_widgetbook=False,
            )
            assemble._install_widgetbook(repo, build_web, "stable", "deadbeef")

            self.assertTrue((build_web / "design/index.html").is_file())
            self.assertTrue((build_web / "design/map.html").is_file())
            self.assertTrue((build_web / "design/renders/pages/screen.png").is_file())
            self.assertEqual(
                json.loads((build_web / "design/channel.json").read_text())["channel"],
                "stable",
            )
            self.assertTrue((build_web / "widgetbook/index.html").is_file())
            self.assertEqual((build_web / "main.dart.js").read_text(), "release-app")
            self.assertNotIn("mailto:", (ROOT / "design/index.html").read_text())
            self.assertNotIn("mailto:", (ROOT / "tool/widgetbook/feedback/github_issue.dart").read_text())

    def test_release_bundle_must_not_contain_widgetbook(self):
        with tempfile.TemporaryDirectory() as tmp:
            build_web = Path(tmp)
            (build_web / "main.dart.js").write_text("FoodSavrWidgetbookApp")
            with self.assertRaises(SystemExit):
                assemble._assert_release_bundle_excludes_widgetbook(build_web)

    def test_widgetbook_build_uses_the_shared_entrypoint(self):
        with tempfile.TemporaryDirectory() as tmp:
            repo = Path(tmp)
            captured = {}

            def fake_run(command, cwd, check):
                captured["command"] = command
                captured["cwd"] = cwd
                output = Path(command[command.index("--output") + 1])
                output.mkdir(parents=True)
                (output / "index.html").write_text("ok")

            with patch.object(assemble.subprocess, "run", side_effect=fake_run):
                assemble._build_widgetbook(repo, "develop", "abc")

            command = captured["command"]
            self.assertEqual(command[:3], ["flutter", "build", "web"])
            self.assertIn("-t", command)
            self.assertEqual(command[command.index("-t") + 1], "tool/widgetbook/main.dart")
            self.assertEqual(command[command.index("--base-href") + 1], "/widgetbook/")
            self.assertIn("--pwa-strategy=none", command)
            self.assertIn("--dart-define=WIDGETBOOK_CHANNEL=develop", command)


if __name__ == "__main__":
    unittest.main()
