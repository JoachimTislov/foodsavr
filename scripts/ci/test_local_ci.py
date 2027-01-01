#!/usr/bin/env python3
import importlib.util
import re
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("local_ci", ROOT / "scripts/ci/local_ci.py")
ci = importlib.util.module_from_spec(spec)
assert spec.loader is not None
sys.modules["local_ci"] = ci
spec.loader.exec_module(ci)


def first_paths(workflow: str) -> set[str]:
    """Items of the first `paths:` list in a workflow file."""
    lines = (ROOT / ".github/workflows" / workflow).read_text().splitlines()
    start = next(i for i, line in enumerate(lines) if line.strip().startswith("paths:"))
    items = []
    for line in lines[start + 1:]:
        match = re.match(r"\s*- ['\"]?(.+?)['\"]?\s*$", line)
        if not match:
            break
        items.append(match.group(1))
    return set(items)


def workflow_text(workflow: str) -> str:
    return (ROOT / ".github/workflows" / workflow).read_text()


def pathspecs(patterns: list[str]) -> set[str]:
    """Glob filter patterns as the git pathspecs already_tested.sh diffs."""
    return {
        f":(exclude){p[1:].removesuffix('/**')}" if p.startswith("!") else p.removesuffix("/**")
        for p in patterns
    }


class LocalCiTest(unittest.TestCase):
    def test_glob_semantics_match_github_path_filters(self):
        self.assertTrue(ci.glob_re("**.dart").match("lib/a/b.dart"))
        self.assertTrue(ci.glob_re("**.dart").match("main.dart"))
        self.assertTrue(ci.glob_re("*.md").match("README.md"))
        self.assertFalse(ci.glob_re("*.md").match("doc/a.md"))
        self.assertTrue(ci.glob_re(".agents/**").match(".agents/skills/x/SKILL.md"))
        self.assertFalse(ci.glob_re("lib/**").match("library.txt"))
        # `**/` matches zero directories, like GitHub's matcher: root-level
        # dependency files must select the dependency-review suite (#531).
        self.assertTrue(ci.glob_re("android/**/build.gradle*").match("android/build.gradle"))
        self.assertTrue(ci.glob_re("android/**/build.gradle*").match("android/app/build.gradle.kts"))
        self.assertTrue(ci.glob_re("**/package.json").match("package.json"))
        self.assertTrue(ci.glob_re("**/package.json").match("web/package.json"))
        self.assertTrue(ci.ci_filters(["android/build.gradle"])["deps"])
        self.assertTrue(ci.ci_filters(["package.json"])["deps"])
        self.assertTrue(ci.ci_filters(["package-lock.json"])["deps"])

    def test_groups_for_changed_files(self):
        self.assertEqual(ci.groups_for(["lib/main.dart"]), ["dart"])
        self.assertEqual(ci.groups_for(["lib/main.dart", ".agents/events/2026/11/x.jsonl"]), ["dart"])
        self.assertEqual(ci.groups_for([".agents/events/2026/11/x.jsonl"]), [])
        self.assertEqual(ci.groups_for([".agents/events/2026/11/x.jsonl", ".agents/skills/x/SKILL.md"]), ["agents"])
        self.assertEqual(ci.groups_for(["specs/status.md"]), ["agents", "docs"])
        self.assertEqual(ci.groups_for([".github/workflows/merge-gate.yml"]), ["agents", "workflows"])
        self.assertEqual(ci.groups_for(["foodsavr"]), ["agents"])
        self.assertEqual(ci.groups_for(["scripts/cli/foodsavr.py"]), ["agents"])
        self.assertEqual(ci.groups_for(["README.md"]), ["docs"])
        self.assertEqual(ci.groups_for(["scripts/release/prepare_android.py"]), ["release"])
        self.assertEqual(ci.groups_for(["scripts/infra/bootstrap_support.py"]), ["infra"])
        self.assertEqual(ci.groups_for(["web/sw.js"]), ["agents"])
        self.assertEqual(ci.groups_for(["web/receipt_ocr.js"]), ["agents"])
        self.assertTrue(ci.ci_filters(["web/sw.js"])["agents"])

    def test_pull_request_workflow_decides_suites_with_local_ci(self):
        # #496: suite path decisions come from this module, so CI and `./foodsavr check` agree.
        text = workflow_text("pull-request.yml")
        self.assertIn("scripts/ci/local_ci.py --ci-filters", text)
        for group, output in (("dart", "DART"), ("release", "RELEASE"), ("agents", "AGENTS"),
                              ("docs", "DOCS"), ("infra", "INFRA"), ("web", "WEB"),
                              ("rules", "RULES"), ("android", "ANDROID"), ("bff", "BFF")):
            self.assertIn(f"{output}: ${{{{ steps.paths.outputs.{group} }}}}", text)
        self.assertIn("steps.paths.outputs.deps == 'true'", text)
        self.assertEqual(set(ci.ci_filters([])), set(ci.CI_GROUPS) | set(ci.CI_FILTERS))

    def test_check_names_required_by_the_ruleset_are_unchanged(self):
        text = workflow_text("pull-request.yml")
        for name in ("Decide whether to run CI", "Check & Test"):
            self.assertIn(f"\n    name: {name}\n", text)
        # A reusable-workflow job reports as `caller / job`, so the required check is a
        # verdict job that must run (never skip) whenever the suite was selected.
        verdict = text.split("\n  check:\n", 1)[1].split("\n  agents:\n", 1)[0]
        self.assertIn("needs: [gate, dart-checks]", verdict)
        self.assertIn("if: ${{ always() && needs.gate.outputs.run == 'true' }}", verdict)
        self.assertIn('test "$RESULT" = success', verdict)

    def test_validation_starts_on_every_non_draft_pr_without_reading_labels(self):
        text = workflow_text("pull-request.yml")
        # #625: the gate env and the failed-preflight condition of `validation-result`.
        self.assertIn("AUTO_VALIDATE: ${{ !github.event.pull_request.draft }}", text)
        self.assertIn("(github.event_name == 'pull_request' &&\n"
                      "          github.event.action != 'edited' &&\n"
                      "          !github.event.pull_request.draft)", text)
        self.assertNotIn("labels.*.name", text)
        self.assertNotIn("github.event.label", text)
        # Validation is not an integration or review setting (#594, #921).
        self.assertNotIn("AUTO_MERGE", text)
        self.assertNotIn("AGENT_REVIEW", text)
        self.assertIn("env.CONTENT_EVENT == 'true' && env.AUTO_VALIDATE != 'true'", text)
        self.assertIn('validate="$AUTO_VALIDATE"', text)
        self.assertNotIn("HAS_AUTO", text)
        # #1168: ready_for_review cancels an in-progress draft run so Validation starts
        # immediately; edited still waits so title/body edits never cancel a running validation.
        self.assertIn("types: [opened, synchronize, reopened, ready_for_review, edited]", text)
        self.assertIn("github.event.action != 'edited'", text)
        self.assertNotIn("github.event.action != 'ready_for_review'", text)
        self.assertIn('"Validation passed"|"Validation failed") ;;', text)
        self.assertNotIn('"Validation running"|"Validation passed"|"Validation failed"', text)

    def test_agent_review_switch_gates_automatic_reviews(self):
        # #921: unset, empty or `false` (case-insensitive) is off; anything else on.
        condition = "vars.AGENT_REVIEW != '' && vars.AGENT_REVIEW != 'false'"
        ops = workflow_text("agent-ops.yml")
        # The concurrency group, cancel-in-progress, and the `review` job condition.
        self.assertEqual(ops.count(condition), 3)
        review = ops.split("\n  review:\n", 1)[1].split("\n    runs-on:", 1)[0]
        self.assertIn(f"       {condition} &&\n       !github.event.pull_request.draft", review)
        gate_env = workflow_text("merge-gate.yml")
        self.assertIn("AUTO_MERGE: ${{ vars.AUTO_MERGE }}", gate_env)
        self.assertIn("AGENT_REVIEW: ${{ vars.AGENT_REVIEW }}", gate_env)
        for workflow in ("agent-ops.yml", "merge-gate.yml", "pull-request.yml"):
            text = workflow_text(workflow)
            for old in ("SELF_MANAGED" + "_MERGE", "AGENT_AUTO_REVIEW" + "_ENABLED", "AUTO" + "_REVIEW"):
                self.assertNotIn(old, text, workflow)

    def test_merge_gate_has_no_label_trigger(self):
        text = workflow_text("merge-gate.yml")
        self.assertIn("types: [opened, ready_for_review]", text)
        self.assertNotIn("labeled", text)
        self.assertNotIn("FREEZE", text)
        wake = workflow_text("agent-ops.yml").split("\n  review-wake-gate:\n", 1)[1].split("\n  audit-collect:\n", 1)[0]
        self.assertIn("--json isDraft --jq .isDraft", wake)
        self.assertNotIn("labels", wake)

    def test_merge_gate_posts_dependabot_commands_as_a_push_access_actor(self):
        # #947: Dependabot ignores rebase commands from actors without push access
        # (the Release-Gate App), so the gate posts as github-actions[bot] with
        # contents: write, via the COMMANDS_TOKEN env.
        text = workflow_text("merge-gate.yml")
        gate_job = text.split("\n  gate:\n", 1)[1].split("\n  # ---", 1)[0]
        self.assertIn("COMMANDS_TOKEN: ${{ github.token }}", gate_job)
        self.assertIn("      contents: write", gate_job)
        self.assertIn("      pull-requests: write", gate_job)

    def test_incomplete_agent_runs_never_open_ready(self):
        # #516: a paused or failed implement run may leave a partial patch.
        ops = workflow_text("agent-ops.yml")
        publish = ops.split("      - name: Commit, push, and open PR\n", 1)[1].split("      - name: Report to the issue\n", 1)[0]
        self.assertIn("STATUS: ${{ needs.implement.outputs.status }}", publish)
        guard = publish.index('if [ "$STATUS" != "succeeded" ]; then')
        auto_heal = publish.index('ready_auto_heal=true')
        self.assertLess(guard, auto_heal)
        self.assertIn('elif [ "$HEALING_MODE" = "true" ] && [ "$AUTO_HEAL_MERGE" = "true" ]', publish)
        self.assertIn('echo "<!-- agent-run: incomplete -->"', publish)
        self.assertIn('pr_title="${pr_title} (incomplete)"', publish)
        # #625: a verified healing fix opens ready for review (the gate's opt-in); others stay draft.
        self.assertNotIn("--add-label", publish)
        self.assertIn('if [ "$ready_auto_heal" = "true" ]; then', publish)
        self.assertEqual(publish.count("gh pr create --draft"), 1)

    def test_post_deploy_probe_targets_the_deployed_site(self):
        text = workflow_text("release.yml")
        self.assertIn("url: ${{ steps.live.outputs.url }}", text)
        self.assertIn("URL: ${{ needs.hosting-deploy.outputs.url || secrets.MONITOR_TARGET_URL || vars.MONITOR_TARGET_URL }}", text)
        self.assertIn("target-url: ${{ needs.hosting-deploy.outputs.url || secrets.MONITOR_TARGET_URL || vars.MONITOR_TARGET_URL }}", text)
        self.assertIn("if: steps.has_target.outputs.ready == 'yes'", text)
        self.assertIn(
            "environment: ${{ needs.hosting-deploy.outputs.url != '' && needs.plan.outputs.flavor || 'production' }}",
            text,
        )
        probe_action = (ROOT / ".github/actions/web-probe/action.yml").read_text()
        self.assertIn("  environment:\n", probe_action)
        self.assertIn("ENVIRONMENT: ${{ steps.target.outputs.environment }}", probe_action)
        self.assertIn('--environment "$ENVIRONMENT"', probe_action)

    def test_release_channel_hosting_deploys_are_gated_on_release_gate(self):
        text = workflow_text("release.yml")
        gate = text.split("\n  release-gate:\n", 1)[1].split("\n  release-web:\n", 1)[0]
        self.assertIn("needs: plan", gate)
        for branch in ("daily", "weekly", "stable"):
            self.assertIn(f"refs/heads/{branch}", gate)
        self.assertIn("passed: ${{ steps.evaluate.outputs.passed }}", gate)

        web_candidate = text.split("\n  release-web:\n", 1)[1].split("\n  # --- Firebase Hosting", 1)[0]
        self.assertIn("needs: [build-web, release-gate]", web_candidate)
        self.assertIn("github.ref == 'refs/heads/stable'", web_candidate)
        self.assertIn("needs.release-gate.outputs.release_web == 'true'", web_candidate)

        hosting = text.split("\n  hosting-deploy:\n", 1)[1].split("\n  # Post-deploy probe", 1)[0]
        self.assertIn("needs: [plan, release-gate]", hosting)
        self.assertIn("github.event_name != 'push'", hosting)
        self.assertIn("github.ref == 'refs/heads/develop'", hosting)
        self.assertIn("needs.release-gate.outputs.passed == 'true'", hosting)

    def test_daily_ci_alert_job_runs_on_daily_push_with_minimal_permissions(self):
        text = workflow_text("pull-request.yml")
        job = text.split("\n  daily-ci-alert:\n", 1)[1]
        self.assertIn("needs: [gate, check, changes, web-validation, validation-result]", job)
        self.assertIn("if: always() && github.event_name == 'push' && github.ref_name == 'daily'", job)
        self.assertIn("contents: read", job)
        self.assertIn("issues: write", job)
        self.assertIn("python3 scripts/github/daily_ci_alert.py --soft-fail", job)

    def test_suite_job_names_match_the_reuse_evidence(self):
        dart = (ROOT / ci.DART_WORKFLOW).read_text()
        web = (ROOT / ci.WEB_WORKFLOW).read_text()
        reuse = (ROOT / "scripts/ci/already_tested.sh").read_text()
        self.assertIn("'Full Dart suite' || 'Relational Dart suite'", dart)
        self.assertIn("(^| / )Full Dart suite$", workflow_text("pull-request.yml"))
        self.assertIn("'Web full E2E' || 'Web smoke test'", web)
        self.assertIn("(^| / )Web full E2E$", reuse)
        for project in ("smoke", "chromium", "mobile-chrome"):
            self.assertIn(f"--project={project}", web)
            self.assertIn(f"name: '{project}'", (ROOT / "test/e2e/playwright.config.ts").read_text())

    def test_ci_filters_follow_group_paths_without_local_extras(self):
        decisions = ci.ci_filters([".agents/events/2026/11/x.jsonl", "README.md"])
        self.assertFalse(decisions["agents"])
        self.assertTrue(decisions["docs"])
        self.assertFalse(ci.ci_filters(["scripts/setup/setupctl.py"])["infra"])
        self.assertTrue(ci.ci_filters(["deploy/instance.yaml"])["infra"])
        self.assertTrue(ci.ci_filters(["lib/main.dart"])["web"])
        self.assertTrue(ci.ci_filters(["firestore.rules"])["rules"])
        self.assertTrue(ci.ci_filters(["packages/core/pubspec.yaml"])["deps"])
        self.assertFalse(any(ci.ci_filters(["scripts/github/merge_gate.py"])[k] for k in ("dart", "web", "deps")))
        self.assertTrue(ci.ci_filters(["specs/registries/feature-modules.yaml"])["dart"])
        self.assertTrue(ci.ci_filters(["design/WIDGETS.md"])["dart"])

    def test_design_files_redeploy_hosting_without_docs_publish(self):
        files = [".gitignore", "design/README.md", "design/MAP.md", "design/map.json",
                 "design/map.html", "design/index.html", "design/renders/boards/adaptive-modes.png"]
        self.assertFalse(ci.ci_filters(files)["docs"])
        self.assertTrue(ci.release_filters(files)["hosting"])
        self.assertFalse(ci.release_filters(files)["docs"])
        self.assertTrue(ci.release_filters(["tool/widgetbook/main.dart"])["hosting"])

    def test_validation_reuse_targets_match_ci_filters(self):
        text = workflow_text("pull-request.yml")
        for name in ("web", "rules", "android"):
            match = re.search(rf"--target '{name}:([^']+)'", text)
            self.assertIsNotNone(match, name)
            self.assertEqual(set(match.group(1).split(",")), pathspecs(ci.CI_FILTERS[name]))

    def test_android_and_bff_filters_scope_suites_accurately(self):
        # Test-only, widget-spec, and deploy/cli package edits must not boot Android or Web validation.
        for non_app in ("test/models/product_model_test.dart", "design/WIDGETS.md",
                        "scripts/ci/run_tests.dart", "packages/foodsavr_deploy/bin/levels.dart",
                        "packages/foodsavr_cli/bin/foodsavr.dart"):
            decisions = ci.ci_filters([non_app])
            self.assertFalse(decisions["android"], non_app)
            self.assertFalse(decisions["web"], non_app)
        # App code, shared packages, Android native files, and integration tests trigger android.
        for app_file in ("lib/main.dart", "packages/core/lib/core.dart", "packages/domain/lib/d.dart",
                         "android/app/build.gradle.kts", "integration_test/app_test.dart"):
            self.assertTrue(ci.ci_filters([app_file])["android"], app_file)
        # Go BFF only runs for services/integration-bff/** or pull-request.yml.
        self.assertTrue(ci.ci_filters(["services/integration-bff/cmd/bff/main.go"])["bff"])
        self.assertFalse(ci.ci_filters(["lib/main.dart"])["bff"])
        self.assertIn("if: needs.gate.outputs.bff == 'true'", workflow_text("pull-request.yml"))

    def test_codeql_push_and_warm_caches_efficiency_guards(self):
        codeql = workflow_text("codeql.yml")
        push_block = codeql.split("\n  push:\n", 1)[1].split("\n  pull_request:\n", 1)[0]
        self.assertIn("paths:", push_block)
        self.assertIn("android/**", push_block)
        ops = workflow_text("ops-maintenance.yml")
        self.assertIn("warm-caches", ops)
        self.assertIn("avd-34-x86_64-google_apis-v1", ops)
        self.assertIn("playwright-${{ runner.os }}-${{ hashFiles('test/e2e/package-lock.json') }}", ops)

    def test_check_and_test_reuse_scope_covers_the_dart_group(self):
        # A synchronize that changes only `assets/logo.png` must rerun Check & Test:
        # the reuse scope keeps every dart-group path area, `assets` included (#531).
        text = workflow_text("pull-request.yml")
        block = text.split("check_and_test() {", 1)[1].split("if grep -q", 1)[0]
        invocation = block.replace("\\\n", " ").split()
        scope = invocation[invocation.index("pull-request.yml") + 1:]
        for area in ("lib", "packages", "test", "assets", "design/WIDGETS.md",
                     "pubspec.yaml", "pubspec.lock",
                     "analysis_options.yaml", "integration_test", "test_driver", ci.DART_WORKFLOW):
            self.assertIn(area, scope)
        self.assertNotIn("assets/translations", scope)

    def test_changed_files_reads_literal_paths_and_rename_destinations(self):
        # `git diff`/`git status` NUL output: a non-ASCII path must arrive as the
        # literal name, never as Git's quoted escape sequence, and a staged rename
        # must count its destination (#531).
        import subprocess
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            subprocess.run(["git", "init", "-q", "-b", "main", str(root)], check=True)
            for argv in (["git", "config", "user.email", "t@t"], ["git", "config", "user.name", "t"]):
                subprocess.run(argv, cwd=root, check=True)
            (root / "assets").mkdir()
            (root / "assets" / "keep.txt").write_text("v1", encoding="utf-8")
            subprocess.run(["git", "add", "."], cwd=root, check=True)
            subprocess.run(["git", "commit", "-qm", "base"], cwd=root, check=True)
            base = subprocess.run(["git", "rev-parse", "HEAD"], cwd=root, check=True,
                                  text=True, capture_output=True).stdout.strip()
            (root / "assets" / "café.png").write_bytes(b"png")
            subprocess.run(["git", "add", "."], cwd=root, check=True)
            subprocess.run(["git", "commit", "-qm", "non-ascii"], cwd=root, check=True)
            subprocess.run(["git", "mv", "assets/keep.txt", "assets/kept.txt"], cwd=root, check=True)
            (root / "package.json").write_text("{}", encoding="utf-8")
            with patch.object(ci, "ROOT", root):
                files = ci.changed_files(base)
        self.assertIn("assets/café.png", files)
        self.assertIn("assets/kept.txt", files)
        self.assertIn("package.json", files)
        self.assertFalse(any("\\" in file or '"' in file for file in files), files)

    def test_release_push_paths_are_the_union_of_its_filters(self):
        union = set().union(*ci.RELEASE_FILTERS.values())
        self.assertEqual(first_paths("release.yml"), union)
        self.assertIn("scripts/ci/local_ci.py --release-filters", workflow_text("release.yml"))

    def test_python_tests_are_discovered_per_directory(self):
        commands = ci.GROUPS["agents"].commands
        for directory in ci.PYTHON_TEST_DIRS:
            self.assertIn(["python3", "-m", "unittest", "discover", "-b", "-s", f"scripts/{directory}", "-p", "test_*.py"],
                          commands)
            self.assertTrue(any((ROOT / "scripts" / directory).glob("test_*.py")), directory)
        self.assertIn(["python3", "-m", "unittest", "discover", "-b", "-s", "scripts", "-p", "test_*.py"], commands)
        self.assertTrue(any((ROOT / "scripts").glob("test_*.py")))
        self.assertFalse([c for c in commands if c[:3] == ["python3", "-m", "unittest"] and c[3] != "discover"])
        # Every test file in an uncovered directory must be a conscious exclusion, not an oversight.
        uncovered = {p.parent.name for p in (ROOT / "scripts").glob("*/test_*.py")} - set(ci.PYTHON_TEST_DIRS)
        self.assertEqual(uncovered, {"infra"})
        self.assertIn(["python3", "-m", "unittest", "discover", "-b", "-s", "scripts/infra", "-p", "test_*.py"],
                      ci.GROUPS["infra"].commands)

    def test_unittest_discover_buffers_passing_output(self):
        # #590: passing tests must not leak stdout/stderr (including ::error::) into CI logs.
        discovers = [command for group in ci.GROUPS.values() for command in group.commands
                     if command[:3] == ["python3", "-m", "unittest"] and "discover" in command]
        self.assertTrue(discovers)
        for command in discovers:
            self.assertIn("-b", command, command)

    def test_new_ci_scripts_trigger_the_agents_group(self):
        self.assertEqual(ci.groups_for(["scripts/ci/validation_status.py"]), ["agents"])
        self.assertEqual(ci.groups_for(["scripts/ci/test_validation_status.py"]), ["agents"])
        self.assertEqual(ci.groups_for(["scripts/ci/select_tests.dart"]), ["dart"])
        self.assertEqual(ci.groups_for(["scripts/setup/test_setupctl.py"]), ["agents"])
        self.assertEqual(ci.groups_for(["scripts/seed_global_catalog.py"]), ["agents"])
        self.assertEqual(ci.groups_for(["scripts/test_seed_global_catalog.py"]), ["agents"])
        self.assertTrue(ci.ci_filters(["scripts/seed_global_catalog.py"])["agents"])
        self.assertTrue(ci.ci_filters(["scripts/test_seed_global_catalog.py"])["agents"])
        self.assertTrue(ci.ci_filters(["lib/mock_data/global_products.dart"])["agents"])
        self.assertTrue(ci.ci_filters(["lib/constants/product_categories.dart"])["agents"])

    def test_domain_boundary_gate_runs_in_the_dart_suite(self):
        # #770: the ADR 0013 gate is a dart-group command, and its baseline
        # file selects the suite, mirroring di_roots_baseline.txt (#593).
        self.assertIn(["dart", "run", "scripts/ci/check_domain_imports.dart"],
                      ci.GROUPS["dart"].commands)
        self.assertIn("scripts/ci/domain_imports_baseline.txt", ci.GROUPS["dart"].paths)
        self.assertEqual(ci.groups_for(["scripts/ci/domain_imports_baseline.txt"]), ["dart"])
        self.assertTrue(ci.ci_filters(["scripts/ci/domain_imports_baseline.txt"])["dart"])

    def test_workflows_run_the_same_commands(self):
        checks = workflow_text("pull-request.yml")
        for group in ("agents", "docs", "release"):
            self.assertIn(f"scripts/ci/local_ci.py --group {group}", checks)
        self.assertIn("scripts/ci/local_ci.py --group docs", workflow_text("release.yml"))
        self.assertIn(f"uses: ./{ci.DART_WORKFLOW}", checks)
        self.assertIn(f"uses: ./{ci.WEB_WORKFLOW}", checks)
        dart = (ROOT / ci.DART_WORKFLOW).read_text()
        for command in ci.GROUPS["dart"].commands:
            self.assertIn(" ".join(command), dart)
        self.assertIsNotNone(ci.ci_flutter_version())

    def test_cli_check_bootstraps_and_cleans_up_after_failure(self):
        sys.path.insert(0, str(ROOT / "scripts/cli"))
        import checks as cli_checks

        with tempfile.TemporaryDirectory() as directory, patch.object(ci, "ROOT", Path(directory)):
            root = Path(directory)
            for item in ("lib", "assets"):
                (root / item).mkdir()
            analysis = root / "analysis_options.yaml"
            analysis.write_text("original")
            commands = []

            def run(command, **kwargs):
                commands.append(command)
                self.assertTrue((root / "assets/.env").is_file())
                if command == ["flutter", "pub", "get"]:
                    analysis.write_text("rewritten")
                else:
                    self.assertEqual(analysis.read_text(), "original")
                code = int(command == ["dart", "fix", "--apply"])
                return ci.subprocess.CompletedProcess(command, code, None)

            with patch.object(cli_checks, "_load_local_ci", return_value=ci), \
                    patch.object(ci, "precheck", return_value=None), \
                    patch.object(ci, "dart_environment"), \
                    patch.object(ci.subprocess, "run", side_effect=run):
                self.assertEqual(cli_checks.run_check_pipeline(root, no_cache=True), 1)
            self.assertEqual(commands, [
                ["flutter", "pub", "get"],
                ["dart", "run", "build_runner", "build", "--delete-conflicting-outputs"],
                ["dart", "fix", "--apply"],
            ])
            for rel in ci.CI_FILES:
                self.assertFalse((root / rel).exists())
            self.assertEqual(analysis.read_text(), "original")

    def test_dart_workspace_preserves_existing_ci_files(self):
        with tempfile.TemporaryDirectory() as directory, patch.object(ci, "ROOT", Path(directory)):
            (ci.ROOT / "assets").mkdir()
            dotenv = ci.ROOT / "assets/.env"
            dotenv.write_text("FOO=bar\n")
            with ci.dart_workspace():
                self.assertEqual(dotenv.read_text(), "FOO=bar\n")
            self.assertEqual(dotenv.read_text(), "FOO=bar\n")

    def test_flutter_bin_prints_selected_executable(self):
        import io
        from contextlib import redirect_stdout

        def fake_dart_env(env):
            env["PATH"] = "/pinned/flutter/bin:" + env.get("PATH", "")

        stdout = io.StringIO()
        with patch.object(ci, "dart_environment", side_effect=fake_dart_env), \
                patch.object(ci.shutil, "which", return_value="/pinned/flutter/bin/flutter") as which, \
                redirect_stdout(stdout):
            code = ci.main(["--flutter-bin"])
        self.assertEqual(code, 0)
        self.assertEqual(stdout.getvalue().strip(), "/pinned/flutter/bin/flutter")
        which.assert_called_once()
        self.assertTrue(which.call_args.kwargs["path"].startswith("/pinned/flutter/bin:"))

    def test_staged_runs_only_requested_groups_the_index_touches(self):
        cases = {
            ".github/workflows/agent-ops.yml": ["agents"],
            "mkdocs.yml": ["docs"],
            "scripts/docs/requirements.txt": ["docs"],
            "lib/main.dart": [],
        }
        for path, expected in cases.items():
            with self.subTest(path), tempfile.TemporaryDirectory() as directory, \
                    patch.object(ci, "STATE", Path(directory)), \
                    patch.object(ci, "git", return_value=path), \
                    patch.object(ci, "run_group", side_effect=lambda n, _: ci.Result(n, "PASS")) as run:
                code = ci.main(["--staged", "--no-cache", "--group", "agents", "--group", "docs"])
                self.assertEqual(code, 0)
                self.assertEqual([c.args[0] for c in run.call_args_list], expected)

    def test_skipped_requested_group_fails(self):
        with tempfile.TemporaryDirectory() as directory, patch.object(ci, "STATE", Path(directory)), \
                patch.object(ci, "run_group", return_value=ci.Result("docs", "SKIP", "no tools")):
            self.assertEqual(ci.main(["--no-cache", "--group", "docs"]), 1)
            self.assertEqual(ci.main(["--no-cache", "--all"]), 0)

    def test_pre_push_runs_only_change_scoped_static_checks(self):
        files = ["lib/models/product_model.dart", "scripts/ci/local_ci.py",
                 ".github/workflows/pull-request.yml"]
        checks = dict(ci.pre_push_commands(files))
        self.assertEqual(list(checks), ["logs", "python", "actionlint", "format", "localization", "shape-sync", "di-roots"])
        self.assertEqual(checks["format"][-1], files[0])
        self.assertEqual(checks["python"][-1], files[1])
        self.assertEqual(checks["actionlint"], ["actionlint", files[2]])
        flat = " ".join(" ".join(command) for command in checks.values())
        for heavy in ("build_runner", "analyze", "unittest", "mkdocs", "run_tests", "flutter test"):
            self.assertNotIn(heavy, flat)

    def test_pre_push_scopes_checks_to_what_changed(self):
        self.assertEqual(ci.pre_push_commands([]), [])
        self.assertEqual([n for n, _ in ci.pre_push_commands(["README.md"])], ["logs"])
        self.assertEqual([n for n, _ in ci.pre_push_commands(["assets/translations/en-US.json"])],
                         ["logs", "localization"])
        self.assertEqual([n for n, _ in ci.pre_push_commands(["specs/schemas/product.schema.json"])],
                         ["logs", "shape-sync"])
        # A deleted Dart file is not formatted but can break keys or registry anchors.
        self.assertEqual([n for n, _ in ci.pre_push_commands(["lib/services/gone.dart"])],
                         ["logs", "localization", "shape-sync", "di-roots"])
        self.assertEqual([n for n, _ in ci.pre_push_commands(["scripts/ci/di_roots_baseline.txt"])],
                         ["logs", "di-roots"])
        self.assertEqual([n for n, _ in ci.pre_push_commands(["artifacts/foodsavr-test.apk"])],
                         ["logs", "no-build-artifacts"])

    def test_pre_push_fails_on_a_dirty_tree_and_never_runs_groups(self):
        for status, expected in (("", 0), ("?? stray.txt", 1)):
            with self.subTest(status=status), tempfile.TemporaryDirectory() as directory, \
                    patch.object(ci, "STATE", Path(directory)), \
                    patch.object(ci, "changed_files", return_value=["README.md"]), \
                    patch.object(ci, "git", return_value=status), \
                    patch.object(ci, "run_fast_check", return_value=ci.Result("logs", "PASS")), \
                    patch.object(ci, "run_group") as run_group, \
                    patch.object(ci.sys.stdin, "isatty", return_value=True):
                self.assertEqual(ci.main(["--pre-push"]), expected)
                run_group.assert_not_called()

    def test_pre_push_skips_branch_deletions(self):
        zero = "0" * 40
        self.assertTrue(ci.pushes_only_deletions(f"(delete) {zero} refs/heads/x abc\n"))
        self.assertFalse(ci.pushes_only_deletions(f"refs/heads/x abc refs/heads/x {zero}\n"))

    def test_check_hash_covers_locks_assets_and_gate_inputs(self):
        # #930 items 15/18: the check cache key must move with pubspec.lock
        # and assets/**, so a lock-only or asset-only change cannot stay cached green.
        sys.path.insert(0, str(ROOT / "scripts/cli"))
        import checks as cli_checks

        for required in ("assets", "pubspec.lock", "packages", "integration_test", "test_driver",
                         "scripts/ci", "analysis_options.yaml", "web"):
            self.assertIn(required, cli_checks.CHECK_HASH_ROOTS)
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            for rel in ("lib/main.dart", "packages/core/pubspec.yaml", "packages/core/pubspec.lock",
                        "assets/translations/en-US.json", "pubspec.yaml", "analysis_options.yaml"):
                path = root / rel
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text("v1\n", encoding="utf-8")
            (root / "README.md").write_text("v1\n", encoding="utf-8")

            base = cli_checks.compute_check_hash(root)
            (root / "packages/core/pubspec.lock").write_text("v2\n", encoding="utf-8")
            after_lock = cli_checks.compute_check_hash(root)
            self.assertNotEqual(after_lock, base, "a lock-only change must invalidate the cache")
            (root / "assets/translations/en-US.json").write_text("v2\n", encoding="utf-8")
            after_asset = cli_checks.compute_check_hash(root)
            self.assertNotEqual(after_asset, after_lock, "an asset-only change must invalidate the cache")
            (root / "README.md").write_text("v2\n", encoding="utf-8")
            self.assertEqual(cli_checks.compute_check_hash(root), after_asset, "an unrelated file must not invalidate the cache")

    def test_run_checks_rewrites_before_it_verifies(self):
        # #930 item 17: fix/fmt run before analyze/test, and `check` stores
        # the hash only after the checks ran, so the cached hash covers the
        # tree that was actually verified, not one rewritten afterwards.
        sys.path.insert(0, str(ROOT / "scripts/cli"))
        import checks as cli_checks

        steps = [name for name, _ in cli_checks.CHECK_PIPELINE_STEPS]
        for rewrite in ("fix", "fmt"):
            for verify in ("analyze", "test"):
                self.assertLess(steps.index(rewrite), steps.index(verify), steps)
        src = (ROOT / "scripts/cli/checks.py").read_text(encoding="utf-8")
        self.assertLess(src.index("for step_name, cmd in CHECK_PIPELINE_STEPS"),
                        src.index("cache_file.write_text(compute_check_hash(root)"))

    def test_run_checks_runs_the_ci_dart_checks(self):
        # #930 item 22: `./foodsavr check` must not omit checkers CI runs, so green
        # locally is green on the PR.
        sys.path.insert(0, str(ROOT / "scripts/cli"))
        import checks as cli_checks

        steps = [name for name, _ in cli_checks.CHECK_PIPELINE_STEPS]
        for target in ("analyze", "test", "locale-check", "shape-sync", "di-roots", "domain-imports", "web-js"):
            self.assertIn(target, steps)
        self.assertIn(["python3", "scripts/ci/check_web_js.py"], ci.GROUPS["agents"].commands)
        src = (ROOT / "scripts/cli/checks.py").read_text(encoding="utf-8")
        for command in ci.GROUPS["dart"].commands:
            if command[:2] == ["dart", "run"] and command[2].startswith("scripts/"):
                self.assertIn(command[2], src, command)

    def test_cli_test_uses_the_ci_dart_filter_and_fails_on_empty_selection(self):
        # #930 items 16/18/22: `./foodsavr check test` decides with the same filter CI
        # uses, so lock-only and asset-only changes run tests, and an empty
        # selection exits non-zero instead of passing.
        src = (ROOT / "scripts/cli/checks.py").read_text(encoding="utf-8")
        self.assertIn("ci_filters", src)
        self.assertIn("scripts/ci/select_tests.dart", src)
        self.assertIn("scripts/ci/run_tests.dart", src)
        self.assertIn("the test selection is empty", src)
        for path in ("packages/core/pubspec.lock", "pubspec.lock", "assets/translations/en-US.json",
                     "assets/logo.png", "lib/main.dart", "integration_test/auth_test.dart",
                     "scripts/ci/select_tests.dart", "design/WIDGETS.md"):
            self.assertTrue(ci.ci_filters([path])["dart"], path)
        self.assertFalse(ci.ci_filters(["README.md"])["dart"])
        self.assertFalse(ci.ci_filters(["firestore.rules"])["dart"])

    def test_pubspec_version_only_detection(self):
        # #1167: only `version:` line changes count as version-only.
        version_only = (
            "--- a/pubspec.yaml\n+++ b/pubspec.yaml\n@@ -8 +8 @@\n"
            "-version: 1.4.7+12\n+version: 1.4.8+13\n"
        )
        self.assertTrue(ci.pubspec_version_only(version_only))
        with_dep = version_only + "@@ -20 +20 @@\n-  http: ^1.1.0\n+  http: ^1.2.0\n"
        self.assertFalse(ci.pubspec_version_only(with_dep))
        self.assertFalse(ci.pubspec_version_only(""))
        self.assertFalse(ci.pubspec_version_only("--- a/pubspec.yaml\n+++ b/pubspec.yaml\n"))

    def test_drop_version_only_pubspec(self):
        files = ["lib/main.dart", "pubspec.yaml"]
        diff = "-version: 1.4.7+12\n+version: 1.4.8+13\n"
        self.assertEqual(ci.drop_version_only_pubspec(files, diff), ["lib/main.dart"])
        self.assertEqual(ci.drop_version_only_pubspec(files, "-  http: ^1.1.0\n+  http: ^1.2.0\n"), files)
        self.assertEqual(ci.drop_version_only_pubspec(["lib/main.dart"], diff), ["lib/main.dart"])

    def test_changed_files_ignores_version_only_pubspec_hunk(self):
        # #1167: a committed change whose only pubspec.yaml hunk is the `version:`
        # line must not put pubspec.yaml (and so the dart group) in scope; a real
        # pubspec edit still does. The --ci-filters path applies the same two
        # helpers over base...head.
        import subprocess
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            subprocess.run(["git", "init", "-q", "-b", "main", str(root)], check=True)
            for argv in (["git", "config", "user.email", "t@t"], ["git", "config", "user.name", "t"]):
                subprocess.run(argv, cwd=root, check=True)
            (root / "pubspec.yaml").write_text("name: app\nversion: 1.0.0+1\n", encoding="utf-8")
            (root / "lib").mkdir()
            (root / "lib" / "main.dart").write_text("void main() {}\n", encoding="utf-8")
            subprocess.run(["git", "add", "."], cwd=root, check=True)
            subprocess.run(["git", "commit", "-qm", "base"], cwd=root, check=True)
            base = subprocess.run(["git", "rev-parse", "HEAD"], cwd=root, check=True,
                                  text=True, capture_output=True).stdout.strip()
            (root / "pubspec.yaml").write_text("name: app\nversion: 1.0.1+2\n", encoding="utf-8")
            subprocess.run(["git", "add", "."], cwd=root, check=True)
            subprocess.run(["git", "commit", "-qm", "version-only"], cwd=root, check=True)
            with patch.object(ci, "ROOT", root):
                self.assertNotIn("pubspec.yaml", ci.changed_files(base))
                self.assertEqual(ci.groups_for(ci.changed_files(base)), [])
                # The same helpers drive --ci-filters over base...head.
                names = subprocess.run(["git", "diff", "--name-only", "--no-renames", f"{base}...HEAD"],
                                       cwd=root, check=True, text=True, capture_output=True).stdout.splitlines()
                filtered = ci.drop_version_only_pubspec(names, ci.pubspec_diff(base, "HEAD"))
                self.assertEqual(filtered, [])
                self.assertFalse(any(ci.ci_filters(filtered).values()))
            (root / "pubspec.yaml").write_text("name: app\nversion: 1.0.1+2\ndependencies:\n  http: ^1.0.0\n",
                                                 encoding="utf-8")
            subprocess.run(["git", "add", "."], cwd=root, check=True)
            subprocess.run(["git", "commit", "-qm", "dep change"], cwd=root, check=True)
            with patch.object(ci, "ROOT", root):
                self.assertIn("pubspec.yaml", ci.changed_files(base))
                self.assertEqual(ci.groups_for(ci.changed_files(base)), ["dart"])

    def test_changelog_paths_skip_pr_suites_but_keep_release_deploys(self):
        # #1166: changelog fragments and compiled changelogs are checked in preflight
        # (compile_changelog.py --check), so they must not boot Dart/Web/Android PR jobs,
        # while release Hosting/Web deploys still ship updated changelogs.
        for path in ("assets/changelog/en.md", "assets/changelog/nb.md",
                     "assets/changelog/fragments/1225.en.md"):
            decisions = ci.ci_filters([path])
            self.assertFalse(decisions["dart"], path)
            self.assertFalse(decisions["web"], path)
            rel = ci.release_filters([path])
            self.assertTrue(rel["hosting"], path)
            self.assertTrue(rel["web"], path)
        # Non-changelog assets stay in scope for PR suites.
        self.assertTrue(ci.ci_filters(["assets/logo.png"])["dart"])
        self.assertTrue(ci.ci_filters(["assets/logo.png"])["web"])


if __name__ == "__main__":
    unittest.main()
