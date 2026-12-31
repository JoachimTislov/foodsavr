---
name: pr
description: "Open a PR and write its body: summary, evidence, door, blast radius. Use when creating or updating a PR."
metadata:
  audience: agent
  chain: "implement, pr-merge, feedback, settle"
---

# PR

1. Commit pending work with `commit`; run `python3 scripts/ci/check_pr_base.py` and rebase if it fails.
2. A user-visible change adds changelog fragments `assets/changelog/fragments/<PR number>.en.md` / `.nb.md` instead of editing the shared changelogs, and never touches `version:` in `pubspec.yaml` (#1166, #1167): a post-merge step on `develop` compiles the fragments and applies the version bump at merge time, and `scripts/ci/check_no_version_bump.py` fails a PR that edits the version line. Version rules: [specs/ci-workflows.md](../../../specs/ci-workflows.md#versioning-and-release-tags).
3. Push with `./foodsavr work push` (it uses `--force-with-lease`, so it also pushes a rebased branch). Every change reaches `develop` through a PR: direct pushes to `develop` are refused by the rulesets. Create the PR with `--base develop`.
4. Write the body to a temporary file and create the PR ready for review (ADR 0003): `gh pr create --title "type(scope): summary" --body-file <file>`. Use `--draft` only for speculative work you will not finish this session.
5. Link the PR per the host’s rules.

## Body

Fill [.github/PULL_REQUEST_TEMPLATE.md](../../../.github/PULL_REQUEST_TEMPLATE.md), the sole body structure: keep `Closes: #N`, fill Summary and Evidence, and set `**Model-Used:**` from `scripts/agents/agentctl sessions current` JSON `session.model` or `AGENT_MODEL` to the exact model ID; never leave it empty on an agent PR (`agentctl check-pr` fails that). Do not restate or invent sections or fields here — the template is the single source for the required structure. The body repeats nothing the commits already carry: the `Agent-Session` trailer identifies the session and harness, so no `Agent-Session`, `Harness` or `Authored-By` line belongs in the body. `agentctl check-pr` enforces the template on every agent PR, whatever the harness: a body that drops a template section or field, or carries a removed one, fails.

- **Summary**: the smallest view that makes the change clear, as a `card` ([VISUALS.md](../card/VISUALS.md) for code-shaped views). Use the domain language of `specs/`.
- **Evidence**: before and after. A screenshot when the change is visual; otherwise the exact test or command output that failed and now passes.
- **Door** and **Blast Radius**: the template's Merge danger fields, which declare the merge path when the PR is created; there is no later opt-in step (#625). A two-way door is cheap to roll back; destructive or hard-to-reverse changes are one-way doors. **Blast Radius** starts with `low`, `medium` or `high`, then names what the change could break (consumers, layout, platforms). A one-way door, a `high` blast radius, or a file under the security paths makes the PR `owner merge` ([.agents/reviews/owner-merge.json](../../reviews/owner-merge.json)): the merge gate keeps it rebased and validated, and the owner merges it.

No preamble; keep prose brief.
