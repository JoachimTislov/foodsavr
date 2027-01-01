# FoodSavr Core Widget Design Standard

**Status:** Accepted by the owner on December 24, 2026 ([#1033](https://github.com/JoachimTislov/foodsavr/issues/1033)). `PAGES` is the implementation target. Catalog kinds beyond products stay on [#1029](https://github.com/JoachimTislov/foodsavr/issues/1029); `design/` does not own that expansion.

## Why `design/`

- `design/` is the **tool-agnostic canonical visual & UX standard** for FoodSavr's core widgets and end-state screens, paired with Widgetbook parity and the delivery PR plan.
- `design/src/` holds the **actual runnable `.mjs` source implementation** of every `.png` in `design/renders/`, so updating any design page or component is a one-command rebuild (`node design/src/build.mjs`) with zero stale screenshots.
- Behavioral intent and hard UI rules continue to live in `specs/user-stories.md` (which remains canonical where prose conflicts).

## Core taxonomy: `PAGES` vs `WIDGETS`

| Term | Meaning | Source of truth |
| --- | --- | --- |
| **`PAGES`** | **Future / target end-state designs** to be approved by the owner before implementation begins. | [PAGES.md](PAGES.md) + [renders/pages/](renders/pages/) (built from [src/](src/)) |
| **`WIDGETS`** | **Current-state Flutter components** actually used in `lib/` today, mapped to their gaps against `PAGES`. | [WIDGETS.md](WIDGETS.md) + `lib/widgets/` |

Never mix the two: Widgetbook renders `WIDGETS` (live Flutter code) side-by-side against `PAGES` (target renders) until every gap closes.

## Core architectural spec: Global `mode` & Global Registry

- **Mode definition:** A **mode** is a combination of state in a module/widgets; one mode represents a future view an agent can generate. The active mode is held in a single global state (`mode`).
  - **v1 (Now):** Predefined modes (`Dashboard`, `Shopping`, `Expiry`, `Inventory`, `Activity`, `Catalog`).
  - **v2 (State-constrained custom modes):** User-configured custom modes limited to the state already present/available in the module/view (filters, sort, grouping, active view flags).
  - **v3 (Future — Custom View / Screen contract):** Users and agentic AI store their own combined widgets as a mode — **both agentic AI and custom modes depend on the shared Custom View / Screen feature**.
- **Products & Global Registry:** This design plan explicitly covers both **Personal (`inventory`) products** (`C7`) and **Global (`catalog`) products** (`C9`). Future Global Registry expansion will include **meals, recipes, products, and possibly meal plans**.

## Contents

| Path | Purpose |
| --- | --- |
| [MAP.md](MAP.md) | **Declared layout, pages/screens & content chart/map** (Mermaid architecture + navigation flowchart + content registry) |
| [map.json](map.json) | Machine-readable declared layout, pages, routes, ADR 0008 gates, content blocks, and navigation edges |
| [map.html](map.html) | **Interactive offline HTML map** connecting every rendered PNG with SVG arrows, breakpoint/theme switches, state pills, and inspector |
| [STANDARD.md](STANDARD.md) | Visual, interaction, breakpoint, mode-state architecture, product/registry split, and copy standard |
| [PAGES.md](PAGES.md) | Reviewable end-state design pages (`F1`, `A3`, `A5`, `A9`, `A11`, `A12`, `B1`, `C7`, `C8`, `C9`, `F3`, `F12`, `F13`, `G1–G8`) |
| [WIDGETS.md](WIDGETS.md) | Inventory of current `lib/widgets/` and `lib/views/` components and exact deltas vs `PAGES` |
| [WIDGETBOOK_PLAN.md](WIDGETBOOK_PLAN.md) | `widgetbook` setup combining live `WIDGETS` with target `PAGES` (theme, locale, breakpoint, global `mode`, ADR 0008 knobs) |
| [PR_PLAN.md](PR_PLAN.md) | Ordered pull-request roadmap: **PR 0 (Design)** → **PR 1 (Widgetbook)** → **PR 2–PR 11 (App Migration)** |
| [src/](src/) | Runnable source implementation (`build.mjs`, tokens, 33 components, 17 screens, 11 flows) generating every PNG + `map.html` |
| [renders/](renders/) | Tracked PNG approval pack (**172 PNGs**: 161 page renders + 11 flow overview boards) |
| [legacy/](legacy/) | Frozen snapshot of the **legacy live UI** (real Flutter renders captured from `origin/develop`, browsable via [legacy/index.html](legacy/index.html) + `legacy/manifest.json`) |

## Updating PNG renders & HTML map

Edit `.mjs` sources in `design/src/` or `design/map.json`, then run from repo root:

```sh
node design/src/build.mjs                 # rebuild all 172 PNGs + design/map.html
node design/src/build.mjs --only products # rebuild only matching screens/flows + design/map.html
node design/src/build.mjs --no-render     # rebuild design/map.html + HTML previews only (gitignored design/src/.build/)
node design/src/tools/check-map.mjs       # verify map.json <-> map.html <-> renders/ integrity & freshness
```

## Snapshotting the legacy UI (`legacy/`)

Before a design-overhaul wave overwrites legacy screens in `lib/`, freeze what the live app currently renders into [legacy/](legacy/):

```sh
python3 scripts/design/snapshot_legacy.py   # build harness + capture all screens into design/legacy/
```

The script builds the headless harness `tool/design_snapshot/main.dart` (which reuses the `tool/widgetbook/` in-memory fixtures to render the real legacy views), serves it locally, and screenshots each screen — Dashboard, Shell/Navigation Rail, Inventory, Inventory Detail, Shopping List, Expiry, Activity, Settings, Product Detail/Form, Import/Modals — with headless Chrome at Compact `390`, Medium `768`, and Expanded `1280` (dark-theme samples at compact and expanded). It writes `legacy/screens/*.png`, `legacy/manifest.json` (source commit SHA, capture timestamp, screen/viewport inventory), and regenerates the self-contained gallery `legacy/index.html`. `/design/legacy/` is published alongside `/design/` and `/widgetbook/` by `scripts/web/assemble_channel_design.py`. Re-run the script at each new legacy baseline; the gallery always reflects the latest committed snapshot.

## Accepted target

The owner accepted `design/` on December 24, 2026. Implementation follows [PR_PLAN.md](PR_PLAN.md). PR 0 (this folder) and PR 1 (Widgetbook) have landed. Remaining work is PR 2–PR 11.

Accepted surfaces:

- **Adaptive shell & modes (`A11`)** — global `mode` state, no radio/tab bar, `AppBreadcrumbs` + floating `ModeFab` on compact/medium, persistent left rail + `AppBreadcrumbs` on expanded (`>= 840`).
- **Dashboard variants (`A12`)** — all 6 ADR 0008 module/data combinations with concrete item-grounded copy and automatic switcher collapse.
- **Personal (`inventory`) & Global (`catalog`) products (`C7`, `C8`, `C9`)** — private stock/expiry batches, a products-only catalog hub, and shared read-only GTIN facts with bidirectional handoff.
- **Landing, add product, and batch expiry (`F1`, `A3`, `A9`)** — signed-out entry, scan-first add, and batch expiry capture.
- **Single-page Settings (`F3`)** — fixed-width centered column with merged **Appearance**, inline **Mode switcher**, **Functionality**, **Data & connections**, and merged **About**.
- **Open-source licenses (`F12`)** — Option A (row in **About** -> `/settings/licenses` searchable list + expanded split master-detail).
- **Mode switcher configuration (`F13`)** — v1 predefined toggle/reorder/FAB-edge/start-mode, v2 state-constrained custom modes, and future v3 Custom View / Screen dependency.

Exploratory suggestion renders under `design/renders/` that are absent from [PAGES.md](PAGES.md) are not implementation targets.
