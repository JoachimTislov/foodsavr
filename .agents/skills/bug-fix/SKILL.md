---
name: bug-fix
description: End-to-end bug fix chain from reproduction to filed bug issue, landed fix PR, and test/monitoring escape-gap issue. Use when asked to reproduce, open an issue, and fix a bug end to end, or when a live/test defect needs tracking, remediation, and escape-gap follow-up.
metadata:
  audience: agent
---

# Bug Fix

Run these phases in order through the named skills; each skill owns its mechanics.

1. **Reproduce and prove root cause** (`diagnosing-bugs`): work in the reported environment when named, otherwise locally, and redact credentials and raw IDs. Done when one reproducible command goes red on the user's exact symptom and probe output proves every causal layer, including deployment/rules drift and silent client error swallowing.
2. **Record the bug** (`issue`): deduplicate across open and closed issues and file or enrich one canonical bug issue whose checkable acceptance criteria cover every causal layer from step 1.
3. **Fix, verify, and open the PR** (`implement`, one issue): keep the fix safe across the rollout window when deployed rules, schema, or IAM lag hosting deploys, and name any owner-only manual step. Done when regression tests and `./foodsavr check` are green and the PR closing the bug issue is open, linked, and ready for the merge gate or its owner-merge hold is named.
4. **Track escape gaps** (`issue`): audit coverage, CI-to-live deployment parity, client telemetry/`IErrorReporter`, and post-deploy monitoring. Done when every gate the bug escaped is covered by the fix PR or tracked in a deduplicated follow-up issue cross-linked to the bug issue.
5. **Land and close** (`pr-merge`): finish review and CI, mark the PR ready, and verify the gate merges it and closes the bug issue; for an owner-merge PR, hand it to the owner with its remaining blocker named.
