---
name: bug-fix
description: End-to-end bug fix chain from reproduction to filed bug issue, landed fix PR, and test/monitoring escape-gap issue. Use when asked to reproduce, open an issue, and fix a bug end to end, or when a live/test defect needs tracking, remediation, and escape-gap follow-up.
metadata:
  audience: agent
---

# Bug Fix

Chains diagnosis, tracker filing, implementation, and escape-gap follow-up into one end-to-end pass. Each phase delegates its mechanics to the named skill instead of restating them.

1. **Reproduce and prove root cause** (`diagnosing-bugs`):
   - Build a tight, red-capable loop in the reported environment (against the named hosted environment when reported on test/staging/production, otherwise locally) with all tokens, keys, and raw user IDs redacted.
   - Minimize the scenario and run falsification probes until every causal layer is proven, including deployment/config/rules drift and silent client error swallowing.
   - *Done when*: one reproducible command goes red on the user's exact symptom and the root cause is proven by probe output rather than code reading alone.

2. **Record the bug** (`issue`):
   - Deduplicate across open and closed issues (`gh issue list --state all`) so prior closed fixes with similar symptoms are distinguished rather than reopened by mistake.
   - File (or comment/enrich on an exact open match) the bug issue with environment and revision, minimal steps to reproduce, expected vs actual behavior, proven root cause, and checkable acceptance criteria.
   - *Done when*: one canonical bug issue number exists with checkable acceptance criteria covering every causal layer from step 1.

3. **Fix, verify, and open the PR** (`implement`):
   - Run the one-ticket `implement` path against the bug issue (`Closes: #<n>`): lock down red-green regression tests at the real seams before applying the fix, re-run the step 1 loop where reachable, pass `make check`, review the diff, commit, open and link the PR, and hand off to merge.
   - When an environment state (such as live security rules, schema migration, or IAM) lags Hosting deploys across shared channels, make the fix safe across the rollout window and state any one-line manual bypass if an owner-only infra step remains.
   - *Done when*: the regression tests and `make check` are green, and the PR closing the bug issue is open, linked, and ready for the merge gate (or its owner-merge hold is named).

4. **Track test and monitoring escape gaps** (`issue`):
   - Audit every gate the defect escaped: unit/widget/E2E coverage, CI-to-live deployment parity (rules, indexes, config), client error surfacing and `IErrorReporter` telemetry, and post-deploy synthetic monitoring.
   - Deduplicate against the backlog and file (or enrich) a follow-up issue cross-linked to the bug issue for structural coverage, pipeline, or monitoring gaps outside the fix PR's blast radius.
   - *Done when*: every gate the bug escaped is either covered by regression tests in the fix PR or tracked in a deduplicated issue with checkable acceptance criteria.
