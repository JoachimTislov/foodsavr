#!/usr/bin/env python3
"""End-to-end tests for scripts/ci/check_di_roots.dart (#962).

Each test builds a small fixture tree, copies the checker into it, and runs
`dart scripts/ci/check_di_roots.dart` there, so the wiring check is exercised
exactly as CI runs it. The tests need a dart binary on PATH (or in DART_BIN);
they skip where none exists, e.g. the plain ubuntu agents job.
"""

import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "scripts/ci/check_di_roots.dart"
DART = os.environ.get("DART_BIN") or shutil.which("dart")

BASELINE_HEADER = (
    "# getIt calls outside the composition roots (#593); only shrinks.\n"
    "# Regenerate with: dart run scripts/ci/check_di_roots.dart --update\n"
)

WIRED_TREE = {
    "lib/main.dart": "import 'views/home_view.dart';\n\nvoid main() {}\n",
    "lib/views/home_view.dart": "final service = getIt<MyService>();\n",
    "lib/services/my_service.dart": "@lazySingleton\nclass MyService {}\n",
    "lib/injection.dart": "final getIt = GetIt.instance;\n",
    "scripts/ci/di_roots_baseline.txt": BASELINE_HEADER,
}


@unittest.skipUnless(DART, "dart SDK not on PATH")
class CheckDiRootsTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name).resolve()
        (self.root / "scripts" / "ci").mkdir(parents=True)
        shutil.copy(SCRIPT, self.root / "scripts" / "ci" / "check_di_roots.dart")

    def write(self, files):
        for name, content in files.items():
            path = self.root / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(content)

    def run_check(self, *args):
        return subprocess.run(
            [DART, "scripts/ci/check_di_roots.dart", *args],
            cwd=self.root,
            capture_output=True,
            text=True,
            timeout=120,
        )

    def baseline(self):
        return (self.root / "scripts/ci/di_roots_baseline.txt").read_text()

    def test_wired_registration_passes(self):
        self.write(WIRED_TREE)
        result = self.run_check()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("DI-ROOTS OK", result.stdout)
        self.assertIn("DI-WIRING OK: 1 of 1 registrations wired, 0 baselined.", result.stdout)

    def test_new_unwired_registration_fails(self):
        self.write(WIRED_TREE)
        self.write({"lib/services/ghost_service.dart": "@lazySingleton\nclass GhostService {}\n"})
        result = self.run_check()
        self.assertEqual(result.returncode, 1)
        self.assertIn("DI-WIRING FAIL: GhostService", result.stderr)
        self.assertIn("lib/services/ghost_service.dart", result.stderr)

    def test_baselined_unwired_registration_with_reason_passes(self):
        self.write(WIRED_TREE)
        self.write({"lib/services/ghost_service.dart": "@lazySingleton\nclass GhostService {}\n"})
        self.write(
            {
                "scripts/ci/di_roots_baseline.txt": BASELINE_HEADER
                + "\n# DI registrations with no caller reachable from a composition root (#962).\n"
                + "# Format: `unwired <Type> <reason>`; the reason is required. Only shrinks.\n"
                + "unwired GhostService no caller yet; entry point planned\n"
            }
        )
        result = self.run_check()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("1 of 2 registrations wired, 1 baselined.", result.stdout)

    def test_baseline_entry_without_reason_fails(self):
        self.write(WIRED_TREE)
        self.write({"lib/services/ghost_service.dart": "@lazySingleton\nclass GhostService {}\n"})
        self.write(
            {
                "scripts/ci/di_roots_baseline.txt": BASELINE_HEADER
                + "unwired GhostService\n"
            }
        )
        result = self.run_check()
        self.assertEqual(result.returncode, 1)
        self.assertIn("needs a reason", result.stderr)

    def test_stale_baseline_entry_fails_until_update_shrinks_it(self):
        self.write(WIRED_TREE)
        self.write(
            {
                "scripts/ci/di_roots_baseline.txt": BASELINE_HEADER
                + "unwired MyService was unwired once\n"
            }
        )
        result = self.run_check()
        self.assertEqual(result.returncode, 1)
        self.assertIn("MyService has a caller reachable from a composition root again", result.stderr)
        updated = self.run_check("--update")
        self.assertEqual(updated.returncode, 0, updated.stderr)
        self.assertNotIn("unwired MyService", self.baseline())
        self.assertEqual(self.run_check().returncode, 0)

    def test_update_refuses_to_baseline_a_new_unwired_registration(self):
        self.write(WIRED_TREE)
        self.write({"lib/services/ghost_service.dart": "@lazySingleton\nclass GhostService {}\n"})
        result = self.run_check("--update")
        self.assertEqual(result.returncode, 1)
        self.assertIn("GhostService", result.stderr)
        self.assertIn("by hand", result.stderr)
        self.assertNotIn("unwired GhostService", self.baseline())

    def test_caller_must_be_reachable_from_a_composition_root(self):
        self.write(
            {
                "lib/main.dart": "void main() {}\n",
                "lib/services/my_service.dart": "@lazySingleton\nclass MyService {}\n",
                "lib/utils/helper.dart": "final MyService? service;\n",
                "lib/injection.dart": "final getIt = GetIt.instance;\n",
                "scripts/ci/di_roots_baseline.txt": BASELINE_HEADER,
            }
        )
        result = self.run_check()
        self.assertEqual(result.returncode, 1)
        self.assertIn("DI-WIRING FAIL: MyService", result.stderr)
        self.assertNotIn("DI-ROOTS FAIL", result.stderr)

    def test_as_binding_counts_the_interface_not_the_impl(self):
        tree = {
            "lib/main.dart": "import 'views/home_view.dart';\n\nvoid main() {}\n",
            "lib/views/home_view.dart": "final api = getIt<XApi>();\n",
            "lib/domains/x/api.dart": "abstract class XApi {}\n",
            "lib/domains/x/src/impl.dart": "@LazySingleton(as: XApi)\nclass XImpl implements XApi {}\n",
            "lib/injection.dart": "final getIt = GetIt.instance;\n",
            "scripts/ci/di_roots_baseline.txt": BASELINE_HEADER,
        }
        self.write(tree)
        result = self.run_check()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("1 of 1 registrations wired", result.stdout)

        self.write({"lib/views/home_view.dart": "void nothing() {}\n"})
        result = self.run_check()
        self.assertEqual(result.returncode, 1)
        self.assertIn("DI-WIRING FAIL: XApi", result.stderr)

    def test_module_provider_registration_needs_a_caller(self):
        tree = {
            "lib/main.dart": "final clock = getIt<Clock>();\n\nvoid main() {}\n",
            "lib/di/mod.dart": "@module\nabstract class Mod {\n"
            "  @lazySingleton\n  Clock get clock => const Clock();\n}\n",
            "lib/injection.dart": "final getIt = GetIt.instance;\n",
            "scripts/ci/di_roots_baseline.txt": BASELINE_HEADER,
        }
        self.write(tree)
        result = self.run_check()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("1 of 1 registrations wired", result.stdout)

        self.write({"lib/main.dart": "void main() {}\n"})
        result = self.run_check()
        self.assertEqual(result.returncode, 1)
        self.assertIn("DI-WIRING FAIL: Clock", result.stderr)

    def test_wiring_file_lookup_counts_as_a_caller(self):
        self.write(
            {
                "lib/main.dart": "import 'service_locator.dart';\n\nvoid main() {}\n",
                "lib/service_locator.dart": "Future<void> setup() async {\n"
                "  final seeding = getIt<SeedingService>();\n}\n",
                "lib/services/seeding_service.dart": "@lazySingleton\nclass SeedingService {}\n",
                "lib/injection.dart": "final getIt = GetIt.instance;\n",
                "scripts/ci/di_roots_baseline.txt": BASELINE_HEADER,
            }
        )
        result = self.run_check()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("1 of 1 registrations wired", result.stdout)

    def test_constructor_injection_in_same_file_counts_as_wired(self):
        tree = {
            "lib/main.dart": "import 'domains/intake/api.dart';\n\nvoid main() {}\n",
            "lib/domains/intake/api.dart": "export 'src/session_intake_api.dart';\n",
            "lib/domains/intake/src/session_intake_api.dart": (
                "import 'duplicate_detector.dart';\n"
                "class SessionIntakeApi {\n"
                "  SessionIntakeApi({SessionDuplicateGuard? guard}) : _guard = guard;\n"
                "  final SessionDuplicateGuard? _guard;\n"
                "}\n"
            ),
            "lib/domains/intake/src/duplicate_detector.dart": (
                "import 'package:injectable/injectable.dart';\n"
                "abstract interface class IntakeDuplicateDetector {}\n"
                "@LazySingleton(as: IntakeDuplicateDetector)\n"
                "class CoreIntakeDuplicateDetector implements IntakeDuplicateDetector {}\n"
                "@LazySingleton()\n"
                "class SessionDuplicateGuard {\n"
                "  SessionDuplicateGuard(this._detector);\n"
                "  final IntakeDuplicateDetector _detector;\n"
                "}\n"
            ),
            "lib/injection.dart": "final getIt = GetIt.instance;\n",
            "scripts/ci/di_roots_baseline.txt": BASELINE_HEADER,
        }
        self.write(tree)
        result = self.run_check()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("2 of 2 registrations wired", result.stdout)

    def test_getit_outside_roots_still_fails_the_original_guard(self):
        self.write(WIRED_TREE)
        self.write({"lib/utils/leaky.dart": "final x = getIt<MyService>();\n"})
        result = self.run_check()
        self.assertEqual(result.returncode, 1)
        self.assertIn("DI-ROOTS FAIL: lib/utils/leaky.dart calls getIt 1x (allowed 0)", result.stderr)

    def test_update_refuses_to_grow_the_getit_baseline(self):
        self.write(WIRED_TREE)
        self.write({"lib/utils/leaky.dart": "final a = getIt<MyService>();\nfinal b = getIt<MyService>();\n"})
        self.write(
            {"scripts/ci/di_roots_baseline.txt": BASELINE_HEADER + "1 lib/utils/leaky.dart\n"}
        )
        result = self.run_check("--update")
        self.assertEqual(result.returncode, 1)
        self.assertIn("DI-ROOTS FAIL: lib/utils/leaky.dart has 2 getIt calls", result.stderr)
        self.assertIn("--update only shrinks the baseline.", result.stderr)


if __name__ == "__main__":
    unittest.main()
