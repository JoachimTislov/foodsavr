# Issue tracker and domain docs

Repository configuration read by the tracker-aware skills (`issue`, `to-tickets`, `triage`, `wayfinder`, `queue-planner`, `implement`, `pr-quality`). It replaces per-skill setup.

## Issue tracker

GitHub Issues for this repository, through the `gh` CLI; `gh` infers the repo from the clone. Write multi-line bodies to a temporary file and pass `--body-file`. "Publish to the tracker" means create an issue; "fetch the ticket" means read it.

- **Read**: `gh issue view <n> --json number,title,body,labels,comments`. GitHub shares one number space: resolve a bare `#42` with `gh pr view 42`, falling back to `gh issue view 42`.
- **List**: `gh issue list --state open --json number,title,labels` with `--label`/`--search` filters.
- **Sub-issue**: `gh issue create --parent <parent> ...` or `gh issue edit <parent> --add-sub-issue <child>`; without sub-issues, start the child body with `Part of #<parent>`.
- **Blocking**: native dependencies, `gh issue create --blocked-by <n>,<n>` or `gh issue edit <child> --add-blocked-by <blocker>`; fallback, a `Blocked by: #<n>` line at the top of the body. Open blockers: `gh api repos/{owner}/{repo}/issues/<n> --jq .issue_dependencies_summary.blocked_by` (0 means startable).
- **Comment / label / close**: `gh issue comment`, `gh issue edit --add-label|--remove-label`; to close, comment first, then `gh issue close <n>`.

External pull requests are not a triage request surface.

## Wayfinding operations

Used by `wayfinder`. The **map** is one issue labeled `wayfinder:map`; its tickets are sub-issues labeled `wayfinder:<research|prototype|grilling|task>`.

- **Frontier**: the map's open sub-issues with no open blocker and no assignee; first in map order wins.
- **Claim**: `gh issue edit <n> --add-assignee @me`, the session's first write.
- **Resolve**: comment the answer, close the ticket, then append a gist and link to the map's Decisions-so-far.

## Queue operations

Used by `queue-planner`. A **batch** is one issue titled `Queue: batch N - <theme>` and labeled `queue:batch` (unmanaged, created on first use); its body holds the lanes table, integration order, owner actions, and deferred issues. Lane issues keep their epic parents and are linked from the table, never re-parented. The open `queue:batch` issue is the current batch; its closing retro feeds the next.

## Flow operations

Used by `integration-flow`. The **flow tracker** is one open issue per scope, titled `Integration flow` (whole queue) or `Integration flow: <label>` (scoped pass), and labeled `flow:tracker` (unmanaged, created on first use, pinned); its body is the current state and each pass appends one comment. Batches stay `queue:batch` issues linked from it.

## Labels

Managed classification labels (`type/`, `priority/`, `area/`, `risk/`, `domain/`, `channel/`) come from [.agents/github/labels.json](github/labels.json) and are synced by the label workflow; never hand-create them. Explicit `type/*` labels on issues and `priority/*` labels are preserved across syncs.

- **Type (`type/`)**: `type/bug`, `type/feature`, `type/improvement`, `type/architecture`, `type/domain`, `type/refactor`, `type/task`, `type/documentation`, `type/dependency`.
- **Priority (`priority/`)**: `priority/high`, `priority/medium`, `priority/low`.
- **Domain (`domain/`)**: one label per business domain, `domain/intake`, `domain/catalog`, `domain/inventory`, `domain/shopping-lists`, `domain/history`, `domain/suggestions`, `domain/insights`. On a pull request the workflow derives them from the changed files (several when the PR crosses domains); the four non-domain layers `lib/contracts/`, `lib/platform/`, `lib/ui/`, and `lib/app/` get none. A `domain/*` label you apply to an issue is preserved.
- **Channel (`channel/`)**: `channel/develop`, `channel/daily`, `channel/weekly`, `channel/stable`. Widgetbook feedback issues prefill the matching channel label. The synchronizer preserves an applied `channel/*` label and does not infer one from files.

Triage state labels use the unmanaged `triage/` prefix, created on first use with `gh label create`:

| Canonical role | Label |
|---|---|
| category `bug` | `type/bug` |
| category `enhancement` | `type/feature` (new capability) or `type/improvement` (refinement) |
| category `architecture` / `domain` / `refactor` | `type/architecture`, `type/domain`, `type/refactor` |
| priority | `priority/high`, `priority/medium`, `priority/low` |
| `needs-triage` | `triage/needs-triage` |
| `needs-info` | `triage/needs-info` |
| `ready-for-agent` | `triage/ready-for-agent` |
| `ready-for-human` | `triage/ready-for-human` |
| `wontfix` | close the issue as not planned |

`triage/ready-for-agent` marks an issue a headless runner may pick up. When the owner applies it, the `implement` operation of `.github/workflows/agent-ops.yml` runs the `implement-issue` workflow and opens a draft PR; locally or in T3 Code, run the same workflow (see [.agents/workflows/README.md](workflows/README.md#implementing-issues)).

## Domain docs

Read [specs/domains.md](../specs/domains.md) before you place code under `lib/`, name a collection, ID, or contract, add a `domain/*` label, or write a spec concept: it defines the seven business domains against the four non-domain layers, what each owns, the command and event flows, the storage boundary, and the neutral vocabulary (ADR 0013). The machine-readable list is [specs/registries/domains.yaml](../specs/registries/domains.yaml). ADRs live in [specs/decisions/](../specs/decisions/) as `NNNN-slug.md`; the canonical spec is [specs/](../specs/INDEX.md). Create a new spec section, or a glossary such as `specs/glossary.md`, only with explicit owner intent (ADR 0002).
