# GitHub automation

`.agents/github/labels.json` is the source of truth for repository labels and
classification rules. The `labels` job of `ops-maintenance.yml` checks out the trusted
default branch and reacts to issue, pull-request, and selected workflow-run
events.

The synchronizer manages only purpose-driven namespaced labels (`type/`,
`area/`, and `risk/`). GitHub remains the source of truth for CI state and
open/closed, draft/ready, and review state, so those states are deliberately
not duplicated as labels (`status/` names stay managed only so the retired
`status/ci-*` labels are removed from issues and PRs by the sync). It removes
stale managed and explicitly retired legacy labels but preserves other human
triage labels. It is safe to preview the result without mutation:

```sh
python3 scripts/github/sync_labels.py --repo OWNER/REPO --number 123
```

The `merge/auto` label is outside the managed prefixes: authors set it, and
`merge-gate.yml` integrates labeled PRs (ADR 0006). Preview its next step with
`python3 scripts/github/merge_gate.py --repo OWNER/REPO`.

The workflow applies the same result with `--apply` and creates missing managed
labels idempotently.
