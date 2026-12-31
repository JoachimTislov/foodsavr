---
name: issue
description: File, expand, or update one GitHub issue (bug, feature, task, or PRD) with acceptance criteria, after a duplicate check. Use when asked to open, write up, or enrich an issue, or to turn a discussion into one.
metadata:
  audience: agent
  chain: "feedback, to-tickets, queue-planner, bug-fix, settle"
---

# Issue

Tracker operations and labels: [.agents/tracker.md](../../tracker.md).

1. **Dedupe.** Search by domain concept, not only the wording: `gh issue list --state all --search "<terms>"`. A match gets a comment with the new evidence instead of a new issue.
2. **Type** and body:
   - **Bug**: context (platform, version), steps to reproduce, expected, actual.
   - **Feature**: user story (*As a <role>, I want <goal> so that <benefit>*) and requirements.
   - **Task**: goal and acceptance criteria.
   - **PRD** (a feature with many stories or decisions): [PRD.md](PRD.md).
   - **Expand** (enrich a raw issue): add objective, affected areas and edge cases, and verification, then `gh issue edit <n> --body-file <file>`.
   Every body ends in **numbered** acceptance criteria an agent can check (`1. …`, `2. …`). Do not author GitHub task-list boxes (`- [ ]` / `- [x]`); humans may keep boxes in existing issues, but agents ignore checkbox state ([specs/agent-system.md](../../../specs/agent-system.md#25-issue-completion-ignore-github-checkboxes)).
3. **Title**: a Conventional Commit subject (`fix: crash on login`, `feat: google sign-in`).
4. **Create**: write the body to a temporary file, then `gh issue create --title "<title>" --body-file <file>` with the matching `type/*` (`type/bug`, `type/feature`, `type/improvement`, `type/architecture`, `type/domain`, `type/refactor`, `type/task`, `type/documentation`, `type/dependency`) and `priority/*` (`priority/high|medium|low`) labels when clear; the label workflow infers missing `type/*` labels and preserves explicit ones. `triage/ready-for-agent` is the owner's to apply.
5. **Attribution is mandatory** (#1194): end every body with `Agent-Session: <harness>:<id>` (only `Agent-Session: none (human)` when a human authored it), and validate with `agentctl check-issue --body-file <file>` before `gh issue create` and before every `gh issue edit` that changes the body. The check fails when an agent session is active and the footer is missing, empty or malformed; a footer-less body also gets flagged by the `Issue attribution` workflow.

Done when the issue exists (or the duplicate is commented) and its numbered acceptance criteria are checkable.
