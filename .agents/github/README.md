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

No label opts a PR into the merge gate (#625): `merge-gate.yml` integrates
ready (non-draft) PRs and reports those matching an owner-merge rule
([../reviews/owner-merge.json](../reviews/owner-merge.json)) as `owner merge`
(ADR 0006). A manually added `risk/*` label is preserved across syncs. While
ADR 0012 is active, the gate lifts the `risk/security` rule only when no kept
owner-merge rule or other kept hold applies. For example, a secrets hold from
changing `.env.example` still requires the owner merge. After the bypass expires,
the label keeps the PR on the owner-merge path. Preview the gate's next step with
`python3 scripts/github/merge_gate.py --repo OWNER/REPO`.

The workflow applies the same result with `--apply` and creates missing managed
labels idempotently.
