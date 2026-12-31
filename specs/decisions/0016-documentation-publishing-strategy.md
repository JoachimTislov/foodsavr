# ADR 0016: Documentation publishing strategy

## Status

Accepted (explicit owner intent, December 31, 2026). Amends the `docs-publish` policy in [ci-workflows.md](../ci-workflows.md) and refines [ADR 0001](0001-source-of-truth-sync-loop.md), [ADR 0007](0007-develop-integration-branch-and-fast-forward-deploy.md), and [ADR 0011](0011-human-docs-cover-manual-processes-only.md).

## Context

Publishing the MkDocs site to GitHub Pages only from `stable` left public documentation weeks behind `develop` because `stable` advances on the biweekly app-release cadence, while `specs/` and contributor guides change frequently on `develop`. At the same time, `scripts/docs/prepare.py` copied historical and research material (`doc/integrations/`, `doc/implementation/`, `doc/plan/`, `doc/research/`, `doc/catalog/`, `TODO.md`, `INDEX.md`, `coding-standards.md`) into the published site, while manual navigation in `mkdocs.yml` drifted behind new specs and ADRs. Release-coupled user documentation (signed-out landing page, legal documents, changelog) and UI parity surfaces (`/design/`, `/widgetbook/`) already ship per channel on Firebase Hosting.

## Decision

FoodSavr divides documentation across three surfaces by audience and lifecycle:

1. **GitHub Pages (Project and Spec Portal, published from `develop`):** GitHub Pages serves one curated MkDocs site built from `develop` pushes touching published documentation paths (plus manual `workflow_dispatch`). It publishes the product vision (`doc/pages-home.md`), repository overview (`README.md`), human steering and contributor guides (`doc/humans.md`, `doc/local-web.md`, `doc/test-strategy.md`, `CONTRIBUTING.md`), and the canonical specification and ADRs (`specs/*.md`, `specs/decisions/*.md`).
   - Navigation completeness for `specs/` and `specs/decisions/` must be checked automatically in CI so new specs and ADRs cannot silently drop out of `mkdocs.yml`.
   - Pull requests targeting `develop` continue to run the strict MkDocs build and link validation; redundant documentation rebuilds on `daily` and `weekly` pushes are dropped.
   - Publishing from `develop` works across all `RELEASE_TOPOLOGY` modes (`single`, `two-stage`, and `full-channels`) and matches `HEAD` code links.
2. **Firebase Hosting (Per-channel product and UI parity, unchanged):** Each Hosting channel (`develop`, `daily`, `weekly`, `stable`) continues to serve only the Flutter web app (including its signed-out landing page, `assets/changelog/`, and per-environment `assets/legal/`), `/design/`, and `/widgetbook/`. Specs and MkDocs remain off Hosting to preserve Spark storage and transfer budgets.
3. **Repository-only curation and cleanup:** Historical and research documents (`doc/integrations/`, `doc/plan/`, `doc/research/`, `doc/implementation/`, `doc/catalog/`, `INDEX.md`, `coding-standards.md`, `specs/sync-ledger.jsonl`) must not be staged into GitHub Pages. `TODO.md` is retired and removed because open work lives on GitHub issues (ADR 0001). Remaining historical and research documents must be audited and either adopted into canonical locations or pruned.

## Considered options

- **Split GitHub Pages into two cadences (`stable` vision vs. `develop`/`daily` specs):** Rejected because GitHub Pages deploys one atomic artifact per repository, cross-ref links (`doc/pages-home.md` into `specs/status.md` and `specs/architecture.md`) would straddle versions, and vision copy rarely changes.
- **Minimal GitHub Pages (vision and human entry only; `specs/` repo-only):** Rejected in favor of keeping browsable, searchable rendered specs and ADRs on GitHub Pages alongside the vision.
- **Publish GitHub Pages on `daily` pushes:** Rejected so doc merges reflect immediately on `develop` and work uniformly on `single` and `two-stage` fork topologies.

## Consequences

- `release.yml` (`docs-publish`), `pull-request.yml`, `scripts/docs/prepare.py`, `scripts/docs/check_site.py`, `mkdocs.yml`, `scripts/ci/local_ci.py`, and `./foodsavr deploy docs-publish` must be updated to match this decision, and `TODO.md` plus its references must be removed.
- Historical and research files under `doc/`, `INDEX.md`, and `coding-standards.md` require a dedicated prune-or-adopt audit pass.
- **Future split trigger:** When FoodSavr launches publicly to non-technical end users on a dedicated product domain, split out a separate end-user product and help site tied to `stable`, while keeping GitHub Pages on `develop` for engineering and contributor documentation.
