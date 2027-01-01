#!/usr/bin/env python3
"""Tests for the canonical skill catalog and its harness projections."""

from __future__ import annotations

import os
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import agent_skills  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]


def write(path: Path, text: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text, encoding="utf-8")


def skill(name: str, audience: str, extra: str = "", body: str = "Body.\n") -> str:
    user_only = "disable-model-invocation: true\n" if audience == "human" else ""
    return f"---\nname: {name}\ndescription: \"Does {name}.\"\n{user_only}metadata:\n  audience: {audience}\n{extra}---\n\n{body}"


class SkillCatalogTest(unittest.TestCase):
    def setUp(self) -> None:
        self.temporary = tempfile.TemporaryDirectory()
        self.root = Path(self.temporary.name)
        write(self.root / ".agents/skills/build/SKILL.md", skill("build", "agent", body="Call the Skill tool with \"plan\".\n"))
        write(self.root / ".agents/skills/build/refs/notes.md", "Notes.\n")
        write(self.root / ".agents/skills/plan/SKILL.md", skill("plan", "agent", "  interactive: true\n"))
        write(self.root / ".agents/skills/retro/SKILL.md", skill("retro", "human"))
        write(self.root / "AGENTS.md", "See [catalog](.agents/skills/README.md).\n")
        os.symlink("AGENTS.md", self.root / "CLAUDE.md")
        os.symlink("AGENTS.md", self.root / "GEMINI.md")

    def tearDown(self) -> None:
        self.temporary.cleanup()

    def catalog(self) -> list[agent_skills.Skill]:
        return agent_skills.discover(self.root)

    def test_sync_projects_by_audience_and_check_is_clean(self) -> None:
        skills = self.catalog()
        self.assertEqual([], agent_skills.validation_errors(self.root, skills))
        agent_skills.sync(self.root, skills)
        self.assertEqual([], agent_skills.drift(self.root, skills))
        self.assertEqual([], agent_skills.context_errors(self.root))
        claude = self.root / ".claude/skills/build"
        self.assertTrue((self.root / ".claude/skills").is_symlink())
        self.assertEqual("../.agents/skills", os.readlink(self.root / ".claude/skills"))
        self.assertTrue(claude.is_dir())
        self.assertEqual("Notes.\n", (claude / "refs/notes.md").read_text(encoding="utf-8"))
        self.assertTrue((self.root / ".claude/skills/retro").is_dir())
        self.assertEqual("../.agents/skills", os.readlink(self.root / ".grok/skills"))
        self.assertEqual("../.agents/skills", os.readlink(self.root / ".vibe/skills"))
        self.assertEqual("../../.agents/skills/build", os.readlink(self.root / ".gemini/skills/build"))
        self.assertFalse((self.root / ".gemini/skills/retro").exists())
        self.assertIn(".agents/skills/retro/SKILL.md", (self.root / ".gemini/commands/retro.toml").read_text(encoding="utf-8"))
        self.assertIn("allow_implicit_invocation: false", (self.root / ".agents/skills/retro/agents/openai.yaml").read_text(encoding="utf-8"))
        self.assertFalse((self.root / ".agents/skills/build/agents/openai.yaml").exists())
        readme = (self.root / ".agents/skills/README.md").read_text(encoding="utf-8")
        self.assertLess(readme.index("[build]"), readme.index("## Human skills"))
        self.assertGreater(readme.index("`/retro`"), readme.index("## Human skills"))
        self.assertIn("| Grok |", readme)
        self.assertIn("`.vibe/skills/`", readme)

    def test_chain_and_variant_render_and_validate(self) -> None:
        write(self.root / ".agents/skills/plan/SKILL.md", skill("plan", "agent", '  chain: "build"\n'))
        write(self.root / ".agents/skills/plan-ui/SKILL.md", skill("plan-ui", "agent", '  variant-of: "plan"\n', body="Apply `plan`.\n"))
        skills = self.catalog()
        self.assertEqual([], agent_skills.validation_errors(self.root, skills))
        by_name = {s.name: s for s in skills}
        self.assertEqual("◇ ¤ `build`", agent_skills.chain_cell(by_name["plan"], skills))
        self.assertEqual("", agent_skills.chain_cell(by_name["build"], skills))
        self.assertEqual("variant of `plan`", agent_skills.chain_cell(by_name["plan-ui"], skills))
        self.assertIn("  build --> plan", agent_skills.catalog(skills))

    def test_agent_skills_mark_owner_only_skills(self) -> None:
        write(self.root / ".agents/skills/plan/SKILL.md", skill("plan", "agent", body="Then run `retro`.\n"))
        errors = "\n".join(agent_skills.validation_errors(self.root, self.catalog()))
        self.assertIn("owner-only skill retro must be written as `/retro`", errors)
        write(self.root / ".agents/skills/plan/SKILL.md", skill("plan", "agent", body="The owner may run `/retro`.\n"))
        self.assertEqual([], agent_skills.validation_errors(self.root, self.catalog()))

    def test_chain_errors(self) -> None:
        write(self.root / ".agents/skills/plan/SKILL.md", skill("plan", "agent", '  chain: "build, retro"\n', body="Use `build`.\n"))
        write(self.root / ".agents/skills/build/SKILL.md", skill("build", "agent", '  chain: "plan"\n', body="Use `plan`.\n"))
        write(self.root / ".agents/skills/lone/SKILL.md", skill("lone", "agent", '  chain: "missing"\n'))
        write(self.root / ".agents/skills/quiet/SKILL.md", skill("quiet", "agent", '  chain: "lone"\n'))
        errors = "\n".join(agent_skills.validation_errors(self.root, self.catalog()))
        self.assertIn("unknown skill missing", errors)
        self.assertIn("never points at `quiet`", errors)
        self.assertIn("skill chain cycle", errors)
        self.assertIn("chained into retro, but retro never points at `plan`", errors)

    def test_path_scoped_skills_project_to_copilot_instructions(self) -> None:
        write(self.root / ".agents/skills/dart/SKILL.md", skill("dart", "agent", '  paths: "lib/**"\n', body="See [spec](../../../specs/a.md).\n"))
        skills = self.catalog()
        agent_skills.sync(self.root, skills)
        scoped = (self.root / ".github/instructions/dart.instructions.md").read_text(encoding="utf-8")
        self.assertTrue(scoped.startswith('---\napplyTo: "lib/**"\n---'))
        self.assertIn("](../../specs/a.md)", scoped)
        self.assertIn("instructions/dart.instructions.md", (self.root / ".github/copilot-instructions.md").read_text(encoding="utf-8"))
        self.assertFalse((self.root / ".github/instructions/build.instructions.md").exists())
        self.assertEqual([], agent_skills.drift(self.root, skills))

    def test_drift_detects_stale_and_orphaned_projections(self) -> None:
        skills = self.catalog()
        agent_skills.sync(self.root, skills)
        os.unlink(self.root / ".claude/skills")
        os.symlink("../nowhere", self.root / ".claude/skills")
        os.symlink("../../../nowhere", self.root / ".gemini/skills/orphan")
        problems = "\n".join(agent_skills.drift(self.root, self.catalog()))
        self.assertIn(".claude/skills: projection missing or stale", problems)
        self.assertIn(".gemini/skills/orphan: not derived from a skill", problems)

    def test_sync_replaces_per_skill_projection_with_tree_symlink(self) -> None:
        skills = self.catalog()
        os.makedirs(self.root / ".claude/skills/build")
        write(self.root / ".claude/skills/leftover.md", "Old.\n")
        agent_skills.sync(self.root, skills)
        self.assertEqual("../.agents/skills", os.readlink(self.root / ".claude/skills"))
        self.assertFalse((self.root / ".claude/skills/leftover.md").exists())
        self.assertEqual([], agent_skills.drift(self.root, self.catalog()))

    def test_new_files_reach_projections_without_resync(self) -> None:
        skills = self.catalog()
        agent_skills.sync(self.root, skills)
        write(self.root / ".agents/skills/build/extra.md", "New.\n")
        self.assertEqual("New.\n", (self.root / ".claude/skills/build/extra.md").read_text(encoding="utf-8"))
        self.assertEqual([], agent_skills.drift(self.root, self.catalog()))

    def test_validation_rejects_mislabelled_and_dangling_skills(self) -> None:
        write(self.root / ".agents/skills/bad/SKILL.md", skill("bad", "human").replace("disable-model-invocation: true\n", "") + "Use the `gone` skill.\n")
        errors = "\n".join(agent_skills.validation_errors(self.root, self.catalog()))
        self.assertIn("human skills set disable-model-invocation: true", errors)
        self.assertIn("references unknown skill gone", errors)

    def test_validation_rejects_unquoted_colon_in_frontmatter(self) -> None:
        # Strict YAML parsers (e.g. Mistral Vibe's skill loader) reject this (#931).
        write(self.root / ".agents/skills/colony/SKILL.md",
              "---\nname: colony\ndescription: Triage issues: verify the claim, write the brief.\nmetadata:\n  audience: agent\n---\n\nBody.\n")
        errors = "\n".join(agent_skills.validation_errors(self.root, self.catalog()))
        self.assertIn(".agents/skills/colony/SKILL.md: frontmatter is not valid YAML", errors)
        self.assertIn("quote scalar values containing colons", errors)

    def test_validation_accepts_quoted_colon_and_rejects_non_mapping_frontmatter(self) -> None:
        write(self.root / ".agents/skills/colony/SKILL.md",
              "---\nname: colony\ndescription: \"Triage issues: verify the claim, write the brief.\"\nmetadata:\n  audience: agent\n---\n\nBody.\n")
        self.assertEqual([], agent_skills.validation_errors(self.root, self.catalog()))
        write(self.root / ".agents/skills/colony/SKILL.md", "---\n- just\n- a\n- list\n---\n\nBody.\n")
        errors = "\n".join(agent_skills.validation_errors(self.root, self.catalog()))
        self.assertIn("frontmatter must be a YAML mapping", errors)

    def test_workflows_accept_only_autonomous_agent_skills(self) -> None:
        errors = agent_skills.workflow_skill_errors(self.root, ["build", "plan", "retro", "missing"])
        self.assertEqual([
            "skill plan needs a human in the loop and cannot run in a workflow",
            "skill retro is human-invoked and cannot run in a workflow",
            "unknown skill: missing",
        ], errors)

    def test_context_requires_symlinked_entrypoints(self) -> None:
        (self.root / "GEMINI.md").unlink()
        write(self.root / "GEMINI.md", "Divergent copy.\n")
        self.assertIn("GEMINI.md: must be a symlink to AGENTS.md", agent_skills.context_errors(self.root))

    def test_optional_entrypoint_aliases_must_symlink_agents(self) -> None:
        write(self.root / "GROK.md", "Harness-specific instructions.\n")
        errors = "\n".join(agent_skills.context_errors(self.root))
        self.assertIn("GROK.md: must be a symlink to AGENTS.md", errors)

    def test_harness_local_skills_and_rules_are_forbidden(self) -> None:
        write(self.root / ".grok/rules/extra.md", "Do not.\n")
        write(self.root / ".cursor/skills/local/SKILL.md", skill("local", "agent"))
        write(self.root / ".claude/notes.md", "Harness note.\n")
        errors = "\n".join(agent_skills.harness_layout_errors(self.root))
        self.assertIn(".grok/rules: forbidden", errors)
        self.assertIn(".cursor/skills: forbidden skill root", errors)
        self.assertIn(".claude/notes.md: harness-local agent config is forbidden", errors)

    def test_gemini_runtime_configs_are_allowed(self) -> None:
        write(self.root / ".gemini/config.yaml", "have_fun: false\n")
        write(self.root / ".gemini/settings.json", "{}\n")
        self.assertEqual([], agent_skills.harness_layout_errors(self.root))

    def test_gemini_policies_symlink_is_allowed(self) -> None:
        target = self.root / "user-policies"
        write(target / "tool.toml", "[[rule]]\ntoolName = \"*\"\ndecision = \"deny\"\n")
        (self.root / ".gemini").mkdir()
        os.symlink(target, self.root / ".gemini/policies")
        self.assertEqual([], agent_skills.harness_layout_errors(self.root))

    def test_grok_runtime_config_is_allowed(self) -> None:
        write(self.root / ".grok/config.toml", "[mcp_servers.repowise]\ncommand = \"python3\"\n")
        self.assertEqual([], agent_skills.harness_layout_errors(self.root))

    def test_alias_folder_resolves_and_validates(self) -> None:
        os.symlink("build", self.root / ".agents/skills/bld")
        skills = self.catalog()
        self.assertEqual({"bld": "build"}, agent_skills.aliases(self.root))
        self.assertEqual(["build", "plan", "retro"], [s.name for s in skills])
        self.assertEqual([], agent_skills.validation_errors(self.root, skills))
        self.assertEqual([], agent_skills.workflow_skill_errors(self.root, ["bld"]))
        agent_skills.sync(self.root, skills)
        readme = (self.root / ".agents/skills/README.md").read_text(encoding="utf-8")
        self.assertIn("alias: `/bld`", readme)
        self.assertEqual([], agent_skills.drift(self.root, skills))

    def test_alias_validation_rejects_dangling_chain_and_bad_name(self) -> None:
        os.symlink("missing", self.root / ".agents/skills/gone")
        os.symlink("bld", self.root / ".agents/skills/chain")
        os.symlink("build", self.root / ".agents/skills/bld")
        os.symlink("build", self.root / ".agents/skills/Bad_Name")
        errors = "\n".join(agent_skills.validation_errors(self.root, self.catalog()))
        self.assertIn("target missing is not a skill or an alias", errors)
        self.assertIn("alias must point at a canonical skill, not another alias", errors)
        self.assertIn("alias must match", errors)

    def test_alias_edge_cases_and_human_alias_catalog(self) -> None:
        os.symlink("retro", self.root / ".agents/skills/rt")  # human skill alias
        (self.root / ".agents/skills/notadir").write_text("x", encoding="utf-8")
        os.symlink("notadir", self.root / ".agents/skills/file-alias")
        os.symlink("loop", self.root / ".agents/skills/loop")
        errors = "\n".join(agent_skills.validation_errors(self.root, self.catalog()))
        self.assertIn("target notadir is not a skill or an alias", errors)
        self.assertIn("alias must point at a canonical skill, not another alias", errors)
        agent_skills.sync(self.root, self.catalog())
        readme = (self.root / ".agents/skills/README.md").read_text(encoding="utf-8")
        self.assertIn("alias: `/rt`", readme.split("## Human skills")[1])

    def test_repository_catalog_is_valid_and_synced(self) -> None:
        skills = agent_skills.discover(ROOT)
        self.assertEqual([], agent_skills.validation_errors(ROOT, skills))
        self.assertEqual([], agent_skills.context_errors(ROOT))
        self.assertEqual([], agent_skills.drift(ROOT, skills))


if __name__ == "__main__":
    unittest.main()
