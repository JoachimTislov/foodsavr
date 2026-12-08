# GitHub automation

`.agents/github/labels.json` is the source of truth for repository labels and
classification rules. The `labels` job of `ops-maintenance.yml` checks out the trusted
default branch and reacts to issue, pull-request, and selected workflow-run
events.

The synchronizer manages only purpose-driven namespaced labels (`type/`,
`priority/`, `area/`, and `risk/`). GitHub remains the source of truth for CI
state and open/closed, draft/ready, and review state, so those states are
deliberately not duplicated as labels. Explicit `type/*` labels on issues and
`priority/*` / `risk/*` labels are preserved across syncs; stale managed and
explicitly retired legacy labels (the retired `status/ci-*` labels are in
`legacy_label_map` mapped to `null`) are removed while other human triage
labels are preserved. It is safe to preview the result without mutation:

```sh
python3 scripts/github/sync_labels.py --repo OWNER/REPO --number 123
```

The `merge/auto` label is outside the managed prefixes: authors set it, and
`merge-gate.yml` integrates labeled PRs (ADR 0006). Preview its next step with
`python3 scripts/github/merge_gate.py --repo OWNER/REPO`.

The workflow applies the same result with `--apply` and creates missing managed
labels idempotently.
