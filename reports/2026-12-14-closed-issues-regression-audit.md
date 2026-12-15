# Audit: Closed GitHub Issues Regressions & Unfulfilled Requirements

**Date:** 2026-12-14  
**Audited `HEAD`:** `9c3aff59` (`origin/develop`, `origin/daily`)  
**Scope:** All **211** closed GitHub issues (`#4`–`#846`, closed through `2026-12-12`) audited against `9c3aff59` and cross-referenced against **201** open issues  
**Tracking Epic:** #853

> **Anti-Redundancy Protocol (Assertion for Future Audits):**  
> This document is the permanent baseline disposition record for closed GitHub issues **`#4`–`#846`** as of commit **`9c3aff59`**. Future regression audits **MUST** start here and:
> 1. **Skip re-auditing `#4`–`#846`** for issues classified as `MET`, `Intentional Evolution / Superseded`, or `Unverifiable Offline` unless a file cited for an entry changed after `9c3aff59` (`git log 9c3aff59..HEAD -- <path>`).
> 2. **Do not file duplicate issues** for the `25` untracked findings (tracked in **#853**) or the `19` gaps already mapped to open issues in §5.
> 3. Scope any new closed-issue baseline audit strictly to issues closed **after `2026-12-12`** (`> #846`), plus commits in `9c3aff59..HEAD`.

---

## 1. Summary

| Classification | Count | Disposition | Notes |
| --- | ---: | --- | --- |
| **Verified `MET`** | **151** | No action (frozen at `9c3aff59`) | Implemented and backed by current code, tests, or specs (§8) |
| **Untracked Real Findings** | **25** | Tracked in **#853** | **6 High**, **10 Medium**, **9 Low** — no open issue previously covered the gap (§2–§4) |
| **Already Tracked by Open Issues** | **19** | Keep existing open issues | Covered by `#841`, `#699`, `#601`, `#732`/`#576`, `#325`, `#444`/`#452`/`#626`–`#633`/`#665`, `#213`/`#320`/`#204`, `#141`/`#501` (§5) |
| **Intentional Evolutions / Superseded** | **14** | No action (do not re-file) | Deliberate ADR 0007, ADR 0013, `#625`, `#665`, `#532`, `#770`, or `WebBarcodeScanner` changes (§6) |
| **Unverifiable Offline (standalone)** | **2** | Runtime/external only | `#571` (live reCAPTCHA/App Check), `#413` (retired hosting target) (§7) |
| **Total Closed Issues (`#4`–`#846`)** | **211** | **100% indexed** | Zero omissions across all 211 closed issues |

**Biggest systemic cluster:** The post-`#712`/`#820` inventory cutover left multiple delete, revert, consumption order, and catalogue-write paths targeting the legacy `products` collection or sorting inventory batches backwards (`#336`, `#346`, `#350`, `#668`, `#797`, `#844`, `#683`). In parallel, barcode scan ingestion (`#192`) and daily CI auto-repair (`#595`) silently regressed.

---

## 2. Untracked High & Medium Findings — Inventory Cutover (Group A1, #853)

| Issue | Unfulfilled Requirement / Regression | Verdict | Evidence (`file:line` / commit) | Severity |
| --- | --- | --- | --- | --- |
| **#336** | "Used" / "Thrown away" consumes **soonest-expiring entry first, then undated**; reaching `0` keeps item visible as out-of-stock | `REGRESSED` | `lib/domains/inventory/src/firestore_inventory_api.dart:1083-1091` and `lib/domains/inventory/testing.dart:532` sort **undated first, then latest-expiring first** (`b.expiryDate!.compareTo(a.expiryDate!)`); `test/views/product_detail_stock_actions_test.dart:78-105` consumes all 3 units so order isn't caught. Also `lib/services/owned_stock.dart:99` (`OwnedStock.project`) drops `entry.quantity <= 0`, hiding 0-stock items from `ProductListView` & `InventoryDetailView` on reload. | **High** |
| **#346** | Deleting a product or collection removes all owned stock/references cleanly | `REGRESSED` | `lib/repositories/product_repository.dart:181-229,390-392`, `lib/views/product_detail_view.dart:427`, and `lib/views/collection_detail_base.dart:266-271` delete `products/{id}` without removing `owners/{uid}/inventory` entries, so deleted items reappear in `OwnedStock`. | **High** |
| **#350** | Bulk delete (+ Undo) removes items cleanly; bulk "Used" / "Thrown away" actions | `REGRESSED` / `PARTIAL` | `lib/repositories/bulk_items_repository.dart:252-339` & `lib/services/bulk_items_service.dart:34-49` omit `owners/{uid}/inventory` delete/restore (bulk-deleted items remain in `OwnedStock`). Bulk `Used`/`Thrown away` buttons are also still absent from `lib/views/collection_detail_base.dart:542-552` (`#805` tracks multi-select surfaces, not this delete bug). | **High** *(cutover delete)* / Low *(bulk actions)* |
| **#668** | Reverting a receipt import removes imported stock from inventory and clears stale caches | `REGRESSED` | `lib/services/receipt_ingestion_service.dart:385-396` writes stock to `owners/{userId}/inventory`, but `lib/repositories/product_repository.dart:144-177` (`revertImport`) only deletes `products` docs and `lib/services/product_service.dart:574-591` never invalidates `OwnedStock._cache` (`lib/services/owned_stock.dart:24,39-63`). | **High** |
| **#844** | Product form / detail no longer edit stock as product-bound; stock actions use inventory entry APIs end-to-end | `PARTIAL` | `214e57cc` changed translation labels, a doc comment (`lib/views/product_form_view.dart:388-389`), and tests. `lib/views/product_detail_view.dart:147-177,300-317` still wires `_addExpiry` / `StockActionButtons` via `_productService.addExpiry` & `takeStock`, and `lib/views/dashboard_view.dart:133,144` still passes `StockActions(getIt<ProductService>(), ...)`. | **Medium** |
| **#797** | No `getProducts(userId)` as a stock source; registering a product writes only a `CatalogueEntry` in `owners/{ownerId}/catalogue` | `PARTIAL` | Fallback `getProducts(userId)` stock reads remain in `lib/views/expiry_review_view.dart:55`, `lib/views/select_products_view.dart:61`, and `lib/controllers/dashboard_controller.dart:121`. Legacy `products` writes (`registryType: 'current'`) remain in `lib/views/add_product_to_collection_view.dart:154`, `lib/views/collection_detail_base.dart:408`, and `lib/services/bought_items_service.dart:56`. | **Medium** |

---

## 3. Untracked High & Medium Findings — Ingestion, CI, Monitoring, & Product Gaps (Group A2–A3, #853)

| Issue | Unfulfilled Requirement / Regression | Verdict | Evidence (`file:line` / commit) | Severity |
| --- | --- | --- | --- | --- |
| **#192** | Unify barcode scan ingestion (single & multi-scan) through `IngestionPipeline` + `core` normalizer/matcher/confidence gate | `REGRESSED` | Commit `383562bb` switched `lib/utils/product_add_helper.dart:168` and `lib/controllers/multi_scan_controller.dart:50` to `lib/services/scan_stock_service.dart:106`, calling `CatalogueApi.lookupBarcode` directly. `BarcodeScannerService.ingestBarcode` / `evaluateBarcode` have **0 callers** in `lib/`, while `specs/ingestion-pipeline.md:9` and `specs/status.md:10` still state scans route through them. | **High** |
| **#681** | Estimated expiry dates are visibly marked wherever an expiry is shown (+ marker disappears on confirm) | `REGRESSED` | Commit `b0b110b3` (`#803` rule 12, `specs/user-stories.md:129`) removed `ExpiryEntryLabel` from `lib/widgets/product/product_status_style.dart`, removed markers across 7 UI sites (`expiry_review_view.dart:91-95`, `expiring_item_card.dart:92`, `registered_expiry_list.dart:35`, `expiries_section.dart:54`, `multi_scan_panel.dart:28`, `product_card_details.dart:234`, `product_details_card.dart:74,149`), and updated `test/views/expiry_review_view_test.dart:56-68` without adding a non-prefix icon/badge. Needs owner decision: restore non-prefix badge vs waive. | **High** |
| **#595** | Dispatch bounded agent repair when a release channel goes red (`daily-ci-alert`, `dispatch_healing`, `RepairInProgress`) | `UNMET` | Accidentally auto-closed with **0 PRs** on `f3174a62` because `scripts/github/daily_ci_alert.py:17,71,234-245` closes every open issue containing `<!-- daily-ci-failure -->`, which `#595` quoted in Evidence. None of its implementation exists (`scripts/monitoring/fault_intake.py:171-187`, `.github/workflows/pull-request.yml:624-630`, `scripts/agents/system_status.py:1090-1159`). | **Medium** |
| **#700** | Every agent-opened PR body names the exact model ID in `Model-Used`, enforced by `agentctl check-pr` | `PARTIAL` | `.github/workflows/agent-ops.yml:428` (`implement-publish`) still emits `**Model-Used:** provider session \`${SESSION}\``, and `declared_model` (`scripts/agents/traceability.py:61,181-189`) does not reject `"provider session ..."`. | **Medium** |
| **#296** | Android `firebase_crashlytics` + Web `window.foodsavrMonitoringConfig` / `window.foodsavrCrashlytics` runtime wiring | `PARTIAL` | `firebase_crashlytics` is absent from `pubspec.yaml` & `android/` (`lib/services/error_reporting_service.dart:100-102` is comment-only); neither `scripts/web/deploy_web.py`, `scripts/web/write_web_config.py`, nor `web/index.html` injects `window.foodsavrMonitoringConfig` (`web/index.html:385`) or `window.foodsavrCrashlytics` (`lib/utils/monitoring_bridge_web.dart:28`). | **Medium** |
| **#65 / #70** | Caching layer / pull-to-refresh rate-limiting with invalidation rules and snackbar feedback | `REGRESSED` / `PARTIAL` | `ProductService._cacheTtl` (2 min) is bypassed by `OwnedStock.list()` (`lib/services/owned_stock.dart:39-52`), which has **no TTL** (`ProductListView` forces refresh; `DashboardController.refresh()` never refreshes `OwnedStock`). No pull-to-refresh rate limiting or snackbar feedback exists, and `CollectionService` lacks a TTL cache. | **Medium** |
| **#39** | Dynamic switching between remote Firestore and local emulators (`USE_EMULATORS`, Settings toggle, mode badge) | `REGRESSED` | Implemented in `0c7d46bc` (#44), then removed in `88e23973` (#53); `Config.useEmulators` (`lib/utils/config.dart:15`) is hardcoded to `isDevelopment`. | **Medium** |
| **#33** | Complete auth flow: **two-factor authentication (2FA)** (alongside forgot password & change email) | `PARTIAL` | Forgot password and change email are shipped; 2FA was never implemented and its placeholder UI was removed in `a9c3fb33` (`test/views/profile_view_test.dart:147-154`, `test/views/settings_view_test.dart:337,594`). | **Medium** |
| **#56** | Post-barcode "Scan expiry date?" prompt + user setting (`always yes` / `always no` / `ask`) | `PARTIAL` | No `UserPreferences` field or Settings UI exists (`lib/models/user_preferences_model.dart:21-43`, `lib/widgets/settings/functionality_section.dart`), and barcode scan does not ask before quantity. | **Medium** |

---

## 4. Untracked Low-Severity Gaps & Regressions (Group B, #853)

| Issue | Gap / Regression | Verdict | Evidence (`file:line` / commit) |
| --- | --- | --- | --- |
| **#683** | Near-empty inventory prompt gated on legacy `productIds` instead of inventory entries | `PARTIAL` | `lib/views/inventory_detail_view.dart:281` checks `currentCollection.productIds.length <= 3`, which stays `0` for `InventoryEntry.locationId` items loaded by `OwnedStock.heldIn` (`lib/views/collection_detail_base.dart:179`). |
| **#606** | Offer camera expiry scan everywhere an expiry date can be entered | `PARTIAL` | `EntryDetailView._editDate` (`lib/views/entry_detail_view.dart:177-199`, added in `383562bb`) calls `pickExpiryDate` directly without `ExpiryDateInput`'s camera scan option. |
| **#659** | Hold `#lettmat-startup-loader` until destination view's initial data renders | `PARTIAL` | `StartupLoaderGate._dataRoutes` (`lib/utils/startup_loader.dart:22`) only lists `{'/dashboard'}`; deep-linking to 8 other async `RetryScaffold` views dismisses the loader before data loads. |
| **#603** | Show busy state on collection-create controls while in flight | `PARTIAL` | `DashboardCollectionsSection`'s inline `+` button (`lib/widgets/dashboard/dashboard_collections_section.dart:108-114`) blocks duplicates via `InFlightGuard` but doesn't observe `createFlow.guard.busy`. |
| **#342** | "View all" on Expired / Expiring Soon sections + dashboard links sorted by expiry | `PARTIAL` | `lib/widgets/dashboard/expired_items_section.dart` & `lib/widgets/dashboard/expiring_soon_section.dart` lack "View all"; `lib/widgets/dashboard/dashboard_insights_section.dart:154,162` omits `sort=expiry`. |
| **#356** | Tooltip / semantics on all icon-only controls | `REGRESSED` | `lib/widgets/collection/shopping_list_item_card.dart:126-150` sets `tooltip: null` on `Icons.remove` when `quantity > 1`, and omits `tooltip` on `Icons.add`. |
| **#72** | `ValidationError.severity` + `IValidator<T>` on all Firestore write paths | `PARTIAL` | `lib/validation/validation_error.dart:13-28` omits `severity`; `lib/domains/catalogue/src/firestore_catalogue_api.dart:109-119` & `lib/domains/inventory/src/firestore_inventory_api.dart:130` use ad-hoc checks instead of `IValidator<T>`. |
| **#43** | Request OFF `EXPIRATION_DATE` field & dedicated `OCRScannerOverlay` framing widget | `PARTIAL` | `OpenFoodFactsClient._fields` (`lib/services/open_food_facts_client.dart:107-114`) omits `EXPIRATION_DATE`; `lib/views/expiry_scan_view.dart:130-162` lacks `OCRScannerOverlay` (`#288` tracks personalized shelf-life heuristics). |
| **#4** | Remove `flutter_dotenv` / `.env` runtime loading in favor of compile-time flavors | `REGRESSED` | Removed in `e230e9f5`, re-added in `6a1a6e2b` (`pubspec.yaml:64,108`, `lib/utils/env_loader.dart:5-25`, `lib/main.dart:131`). |

---

## 5. Gaps Already Tracked by Open Issues (19 Issues — Do Not Re-File)

| Closed Issue(s) | Gap / Regression Summary | Open Issue(s) |
| --- | --- | --- |
| **#845, #842, #843 (Hosting verify), #757, #711** | `daily` Web full E2E still fails on `9c3aff59` (run `49015573045`: 6 failed across `legal_modals.spec.ts:99`, `responsive_affordances.spec.ts:14`, `settings_rework.spec.ts:98`) and `Release` (`49015572970`) failed, leaving daily/weekly Hosting behind `develop`. | **#841** |
| **#680, #678 (merge)** | Same-day estimated + confirmed expiry batches stay as separate `InventoryEntry` docs (`e55b08b8`, `fb9e11d4`, `lib/domains/inventory/src/firestore_inventory_api.dart:132-163`). (`#678` also inherits `#681` marker regression in `#853`.) | **#699** |
| **#26** | Facebook authentication sign-in & account linking broken at runtime. | **#601** |
| **#390, #371** | Legal manifests (`assets/legal/legal_*.json`) & `web/about/index.html:388` carry personal email (`dev.joachim.tislov@gmail.com`), and `web/about/index.html:395-396` links `/privacy` & `/terms` instead of serving `/legal/privacy` & `/legal/terms` (landing route mismatch noted in `#853`). | **#732, #576** |
| **#349** | "Recently added" sort absent from `ListSort` (`lib/controllers/list_query.dart:5`). | **#325** |
| **#486, #450, #447, #278, #271** | Telemetry storage defaults to `"branch"` without GCS bucket/WIF SA (`#452`, `#444`); `agent_audit.py` doesn't read `#444` SQLite telemetry yet (`#444`, `#494`); session archive GCS bucket unprovisioned (`#626`–`#628`, `#633`); `.agents/ledger.jsonl` / `index.jsonl` frozen (`#665`, `#277`, `#468`). | **#452, #444, #626–#628, #633, #665, #494** |
| **#212, #190** | Root `INDEX.md`, `TODO.md`, and `README.md` Codecov `branch/main` badge drifted from `specs/` & ADR 0013 (`lib/domains/`, `owners/{ownerId}/*`, tracked `firestore.rules`). | **#213, #320, #204** |
| **#167** | Multi-mock unit/widget tests still outnumber `integration_test/` (`200+` files vs `6`). | **#141, #501** |

---

## 6. Intentional Reversals, Supersessions, & ADR Evolutions (14 Issues — Do Not Re-File)

| Issue(s) | Earlier Requirement | Current State & Superseding Decision / Commit |
| --- | --- | --- |
| **#503** | Feature-first `lib/` layout with Riverpod DI | Closed `NOT_PLANNED`; superseded by **ADR 0013** (`specs/decisions/0013-bounded-domains-and-contract-isolation.md`, `#772` / `5fe20a5`) + `#818`. |
| **#457, #164, #162, #161, #145** | Automated Android smoke/integration/release gates on PR/push | Moved to `workflow_dispatch`-only in `.github/workflows/pull-request.yml:520-524` & `release.yml:327-371` per **ADR 0007** (`ba11b18e`). |
| **#456, #458, #455** | `merge/freeze` / `merge/priority` labels & `MERGE_GATE_FREEZE` | Replaced by `AUTO_REVIEW` + oldest-first draft-hold flow in **`#625`** (`d6c05f70`). |
| **#448** | `agentctl sessions register --status completed` | Intentionally retired in **`#665`** (`4806f894`; see `scripts/agents/test_event_log.py:57`). |
| **#334, #27** | Auto-created default collections on sign-up + sub-collection layout | Default provisioning intentionally removed in `9fb4d265` (`#532`, replaced by kickstart cards); group sharing remains tracked by `#536`/`#197`. |
| **#121** | Barcode scanner disabled on web platform | Intentionally enabled on camera-capable browsers via `WebBarcodeScanner` (`d702ee40`). |
| **#79** | `go_router_builder` typed routes package | Intentionally replaced by dynamic `GoRouter` (`lib/app/router.dart`, `39a5a215`) under `#770`. |

---

## 7. Unverifiable Offline (2 Standalone Issues + Partial Runtime ACs)

- **#571** (`bug(web): App Check reCAPTCHA Enterprise token exchange returns 403 on foodsavr-test`): External Firebase Console / reCAPTCHA Enterprise allowlist state; offline checkout contains the client/CI fixes (`4fe2c202` removed build-time debug token; `scripts/secrets/registry.toml:24-33`).
- **#413** (`heal(web): PageError - Error`): Transient minified `PageError` on retired `my-foodsavr-store.web.app` with no linked PR; runtime non-recurrence cannot be checked offline on a retired target.
- **Additional runtime-only sub-criteria on Findings:** `#678` AC 2 (physical scanning of 20 items in `<= 5 minutes`) and `#296` live `web-monitor` canary probe cannot run in an offline checkout.

---

## 8. Complete Baseline Disposition Index (`#846` down to `#4` — All 211 Closed Issues)

Use this table to verify whether any closed issue `<= #846` has already been audited at `9c3aff59`.

### 8.1 Full 211-Issue Lookup Table (`#846`–`#4`)

| Issue | Closed | Reason | Disposition | Follow-Up / Reference |
| --- | --- | --- | --- | --- |
| **#846** bug(catalogue): savePersonal rejects blank id so product create fails | 2026-12-12 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#845** bug(ci): daily Web E2E regressions block channel Hosting | 2026-12-12 | `COMPLETED` | `REGRESSED / UNMET` (High, Tracked) | #841 |
| **#844** bug(inventory): expiry and units still product-bound after #820 | 2026-12-12 | `COMPLETED` | `PARTIAL` (Medium) | #853 (Group A1) |
| **#843** bug(auth): guest email upgrade stays on signup after successful signUp | 2026-12-12 | `COMPLETED` | `PARTIAL` (Low, Tracked) | #841 |
| **#842** Epic: runtime pass bugs after inventory cutover (2026-12-12) | 2026-12-12 | `COMPLETED` | `UNMET` (High, Tracked) | #841, #601 |
| **#820** task(domain): remove stock fields from the legacy Product model | 2026-12-11 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#819** task(domain): read stock from inventory on the product list and dashboard | 2026-12-10 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#816** task(decision): one shopping list with per-store filter vs many collections | 2026-12-10 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#815** fix(ui): sync local mutations so stale items cannot trigger delete errors | 2026-12-10 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#811** fix(dashboard): integrate the estimated-count banner into its section | 2026-12-10 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#809** feat(dashboard): grid composition and content-level add action on desktop widths | 2026-12-10 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#808** feat(settings): single entry point with profile, functionality and import/export sub-sections | 2026-12-10 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#804** feat(ui): dock list and view actions to one edge per user preference | 2026-12-11 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#797** task(domain): remove units-per-date from the legacy product model; inventory owns stock discovery | 2026-12-10 | `COMPLETED` | `PARTIAL` (Medium) | #853 (Group A1; #325 for sort) |
| **#794** feat(history): purchase history view without suggestions | 2026-12-11 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#771** feat(intake): implement stateless intake -> inventory StockEffect vertical slice and unblock #739 | 2026-12-09 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#770** arch(ci): add check_domain_imports gate, update CI tooling, and replace go_router_builder with dynamic GoRouter | 2026-12-09 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#769** refactor(arch): break 18-file circular import SCC (FeatureModuleScope, PreferencesController, CollectionDetailView) | 2026-12-09 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#768** task(intake): design stable duplicate-registration prevention across rescans | 2026-12-10 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#767** arch(domains): write ADR 0013, domains.yaml, lib/contracts, rename packages/core, and add domain/* labels | 2026-12-09 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#766** arch(epic): DDD and event-driven domain isolation for parallel agent development | 2026-12-10 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#763** refactor(agents): decompose PR review classification and attestation logic | 2026-12-10 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#762** fix(ci): gate never rebases a PR whose base-freshness preflight failed | 2026-12-10 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#761** fix(ci): pausing the queue does not stop an active merge-gate run | 2026-12-10 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#758** feat(catalogue): suggest private products to the FoodSavr global registry or Open Food Facts | 2026-12-10 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#757** bug(ci): daily CI regression | 2026-12-10 | `COMPLETED` | `UNMET (superseded)` (Low, Tracked) | #841 |
| **#756** task: one-command local web run (dev-chrome) in a fresh worktree | 2026-12-10 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#752** refactor(ci): retire status/ci-* labels | 2026-12-08 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#746** Queue: batch 10 - label-free merge gate, product lifecycle data, pending-items match, agentctl stats, startup loader | 2026-12-10 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#744** fix(ci): re-run a quota-skipped automated review once provider quota returns | 2026-12-10 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#743** fix(ci): make manual_merge.py use the checks.py readiness rule | 2026-12-09 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#742** docs(agents): document timing and quota fields in result.schema.json | 2026-12-09 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#741** fix(agents): point fault-intake remediation at make infra-gcp-apply ENV=test | 2026-12-09 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#740** fix(collections): show busy state on dashboard and list create buttons | 2026-12-08 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#739** feat(ingestion): complete pending-items confirmation (apply match, catalog pick, clear-all persistence, re-entry) | 2026-12-10 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#733** Queue: batch 9 - green-CI rule, CI reliability, agent timing, pending-items UI & create guard | 2026-12-08 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#731** fix(ingestion): serialize concurrent ingests of the same receipt | 2026-12-08 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#730** fix(modules): retry transient FeatureModuleRemoteConfig init failures | 2026-12-08 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#729** fix(ci): merge gate workflow does not pass RISK_BYPASS_UNTIL, so the switch reads as unset (403) | 2026-12-08 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#722** Queue: batch 8 - merge gate bypass, nav root reset, legal manifests, telemetry storage, unified ingestion & module resolver | 2026-12-07 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#714** Queue: batch 7 - daily E2E fix, bulk membership integrity, module/adapter/model seams, and telemetry extractors | 2026-12-07 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#713** task(architecture): research independently configurable food domains | 2026-12-10 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#712** feat(inventory): give inventory and shopping-list items independent identities | 2026-12-10 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#711** bug(ci): daily CI regression | 2026-12-07 | `COMPLETED` | `REGRESSED` (Medium, Tracked) | #841 |
| **#707** Receipt line matching: unmatched-unit tracking and selection gaps | 2026-12-10 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#706** feat(onboarding): entry paths for shoppers who do not use a shopping list | 2026-12-10 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#705** heal(web): MissingRootMount - Flutter root element (flutter-view / flt-glass-pane) did not mount be... | 2026-12-10 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#700** PRs must disclose the model that produced them | 2026-12-10 | `COMPLETED` | `PARTIAL` (Medium) | #853 (Group A2) |
| **#691** Increment membershipRevision on bulk collection membership writes | 2026-12-07 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#689** Integration flow | 2026-12-08 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#684** feat(privacy): tell users which grocery-history fields are imported | 2026-12-05 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#683** feat(onboarding): offer register-what-you-have outside the primary add action | 2026-12-05 | `COMPLETED` | `PARTIAL` (Low) | #853 (Group B) |
| **#682** feat(ingestion): match scanned barcodes to receipt lines and remember the match per chain | 2026-12-05 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#681** feat(expiry): confirm estimated dates, riskiest first | 2026-12-05 | `COMPLETED` | `REGRESSED` (High) | #853 (Group A2; owner decision vs #803 rule 12) |
| **#680** feat(expiry): estimate a missing expiry from the scan time and the product's earlier shelf life | 2026-12-05 | `COMPLETED` | `PARTIAL` (Medium, Tracked) | #699 |
| **#679** feat(core): read GTIN and expiry from GS1 2D codes (DataMatrix, QR, Digital Link) | 2026-12-05 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#678** Epic: register what you already have - barcode and expiry scanning with scan-time estimates | 2026-12-10 | `COMPLETED` | `PARTIAL` (Medium, Tracked) | #699 (plus #853 for #681 marker & timing) |
| **#674** fix(agents): report audit freshness and observed release and fault-intake health | 2026-12-10 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#670** Queue: batch 6 - area/ui: bulk delete and import revert follow-ups | 2026-12-03 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#668** fix(activity): follow-ups to import revert | 2026-12-03 | `COMPLETED` | `REGRESSED` (High) | #853 (Group A1) |
| **#667** fix(inventory): harden bulk delete (batch order, collection retry, deleted count) | 2026-12-03 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#660** Queue: batch 6 - security bugs, daily E2E unblocker, CI/telemetry frontier, and module seam | 2026-12-07 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#659** feat(web): keep the initial loader until the app has fully loaded | 2026-12-08 | `COMPLETED` | `PARTIAL` (Low) | #853 (Group B) |
| **#657** feat(agents): explore MERGE_TRAIN_DEPTH and report the best value in the audit | 2026-12-03 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#651** Queue: batch 5 - area/ui: guidelines, consumption actions, shopping to inventory | 2026-12-03 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#648** Agent shell commands hang on cd (eza hook); adopt git switch | 2026-12-10 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#645** feat(ci): merge gate honors the pre-production risk bypass switch | 2026-12-07 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#635** fix(ci): define green as every first-party workflow run passing, excluding third-party and advisory checks | 2026-12-07 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#625** refactor(ci): drop merge/* labels and MERGE_GATE_FREEZE; gate merges on AUTO_REVIEW, green CI and resolved threads, owner merges the rest | 2026-12-09 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#621** fix(agents): auto-registered sessions never get a summary or close | 2026-12-10 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#620** fix(e2e): Web full E2E fails on daily, blocking release since Nov 29 | 2026-12-05 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#615** fix(agents): mark only owner-class remediations as [owner] in agentctl status | 2026-12-10 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#608** feat(ui): long-press quick actions on the add button and on dashboard/collection widgets | 2026-12-03 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#606** feat(expiry): offer camera expiry scan in the add-expiry sheet and batch expiry step | 2026-12-05 | `COMPLETED` | `PARTIAL` (Low) | #853 (Group B) |
| **#603** bug(collections): repeated taps on a slow "New shopping list" create duplicate lists | 2026-12-07 | `COMPLETED` | `PARTIAL` (Low) | #853 (Group B) |
| **#602** bug(nav): switching top-level destinations restores a hidden sub-view instead of the root | 2026-12-07 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#600** feat(ui): polish pass: lighter collection add icon, non-zero insights, inline filter mode, filters below search, compact empty purchase history | 2026-12-03 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#599** feat(ui): canonical UI guidelines: fixed widget sizes, row alignment, consistent actions, empty-input rule | 2026-12-03 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#595** feat(ci): dispatch a bounded agent repair when a release channel goes red | 2026-12-05 | `COMPLETED` | `UNMET` (Medium) | #853 (Group A2; auto-closed with 0 PRs) |
| **#594** refactor(ci): one AUTO_REVIEW switch for automatic or manual reviews | 2026-12-05 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#593** refactor(di): resolve dependencies only in composition roots | 2026-12-02 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#590** fix(ci): silence passing-test output in agent system validation | 2026-12-10 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#585** bug(ci): daily CI regression | 2026-12-05 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#579** task(agents): assess agent event records, then remove or replace them | 2026-12-05 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#575** chore(dev): run code generation when creating a worktree | 2026-11-29 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#574** bug(web): install banner is clipped at the bottom of a 390px mobile viewport | 2026-11-29 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#573** bug(web): deep-linked legal modal opens over a loading skeleton when signed out | 2026-11-29 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#572** bug(web): unknown routes silently redirect to the landing page | 2026-11-29 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#571** bug(web): App Check reCAPTCHA Enterprise token exchange returns 403 on foodsavr-test | 2026-12-01 | `COMPLETED` | `UNVERIFIABLE OFFLINE` | Live reCAPTCHA Enterprise / App Check Console state on `foodsavr-test` |
| **#570** bug(auth): guest sign-in fails silently when App Check or Auth rejects the request | 2026-11-29 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#556** bug: purchase history keeps an entry when a removal is rejected after an app restart | 2026-12-10 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#534** heal(web): ConsoleError - Failed to load resource: the server responded with a status of 404 () | 2026-11-27 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#522** heal(web): ConsoleError - Failed to load resource: the server responded with a status of 404 () | 2026-11-27 | `NOT_PLANNED` | `MET` | Verified in §8.2 |
| **#516** fix(ci): do not auto-merge half-finished patches from usage-limit-paused agent runs | 2026-12-05 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#515** fix(ci): Android smoke can fail because app startup allows only 2s to reach the Firebase emulator | 2026-12-08 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#514** fix(integrations): fix unresolved #476 review findings: store logins can mix accounts, survive disconnect, or hide reconnect | 2026-12-05 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#512** test(integration): retry emulator fixture cleanup once on transient CANCELLED/UNAVAILABLE | 2026-12-05 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#511** fix(collections): membership revision so read-repair can't remove a same-ID re-add | 2026-12-05 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#503** refactor(arch): migrate lib/ to hybrid feature-first directory layout | 2026-12-09 | `NOT_PLANNED` | `UNMET (NOT_PLANNED)` | ADR 0013 / #772; #818 |
| **#496** refactor(ci): consolidate sprawling 22-workflow pipeline into cohesive domain workflows | 2026-11-27 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#489** chore(telemetry): use environment-specific fault-intake credentials | 2026-12-08 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#486** feat(agents): nightly agent-system audit with comparison against the last run | 2026-11-25 | `COMPLETED` | `PARTIAL` (Low-Medium, Tracked) | #444, #494, #665 |
| **#470** Queue: batch 4 - Actions event policy, store-connection security, delete integrity, settings, a11y, and agent quota resilience | 2026-12-07 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#467** task: remove dead GenericRepository | 2026-11-24 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#458** feat(ci): speculative rebase train with PR tree-SHA reuse for parallel linear-history integration | 2026-11-24 | `COMPLETED` | `INTENTIONAL (#625)` | d6c05f70 (oldest-first train + `AUTO_REVIEW`) |
| **#457** perf(ci): speed up Validation and Check & Test via Gradle build cache, AVD snapshot, unified integration_test, and build_runner/emulator caching | 2026-11-24 | `COMPLETED` | `INTENTIONAL (ADR 0007)` | ba11b18e (`android-smoke` manual dispatch only) |
| **#456** fix(ci): fix merge-gate queue races, per-target rebase reuse, and add integration freeze & priority preemption protocol | 2026-11-24 | `COMPLETED` | `INTENTIONAL (#625)` | d6c05f70 (`AUTO_REVIEW` + draft hold replaces freeze labels) |
| **#455** Epic: Accelerate PR integration and formalize queue freeze & multiplexing protocol | 2026-11-24 | `COMPLETED` | `INTENTIONAL (ADR 0007 / #625)` | ba11b18e + d6c05f70 |
| **#453** fix(ci): pass trusted Agent Brief comments and run agent checks in agent-implement.yml | 2026-11-27 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#451** feat(agents): agentctl stats analytics CLI, 5h limit impact report, and agent-system spec sync | 2026-12-09 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#450** feat(agents): GCS partitioned telemetry storage and SQLite projection (collect & sync) | 2026-12-07 | `COMPLETED` | `PARTIAL` (Low, Tracked) | #452, #444, #626-#628 |
| **#449** feat(agents): read-only telemetry extractors for T3 Code, Codex, Claude Code, Antigravity, and agentctl | 2026-12-07 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#448** feat(agents): record per-operation timings and 5h/weekly quota-impact events in agentctl | 2026-12-07 | `COMPLETED` | `INTENTIONAL (#665)` | 4806f894 (`sessions register` retired) |
| **#447** feat(agents): canonical telemetry schema, GCS storage config, and expanded token usage extraction | 2026-12-05 | `COMPLETED` | `PARTIAL` (Low, Tracked) | #452, #444, #626-#628 |
| **#446** fix(ci): preserve review attestation across identical-patch merge-gate rebases | 2026-11-24 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#445** feat(tooling): streamline git bisect workflow with reusable script and agent skill | 2026-11-25 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#431** fix(agents): adaptive PR review discards the model's findings and verdict | 2026-11-24 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#429** Queue: batch 3 - bug fixes, design polish, cleanup, and test/prod split | 2026-12-07 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#415** heal(web): ConsoleError - requestStorageAccess: Permission denied. | 2026-11-24 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#413** heal(web): PageError - Error | 2026-11-24 | `COMPLETED` | `UNVERIFIABLE OFFLINE` | Transient `PageError` on retired `my-foodsavr-store.web.app` |
| **#398** bug(ci): label events cancel Validation runs and CANCELLED checks block the merge gate | 2026-11-23 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#397** task(agents): repository JSONL logs make every logging PR conflict on GitHub | 2026-11-23 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#390** feat(legal): legal document sets per environment and loader | 2026-12-07 | `COMPLETED` | `PARTIAL` (Low, Tracked) | #732 |
| **#383** feat(modules): module resolver with Remote Config kill switches and user hiding | 2026-12-07 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#382** task(modules): feature-module seam and bundled module registry | 2026-12-07 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#373** heal(web): PageError - Error | 2026-11-23 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#371** feat(web): public landing page per environment hosting legal documents and plans | 2026-11-24 | `COMPLETED` | `PARTIAL` (Medium, Tracked) | #732, #576 (/legal/* link mismatch noted in #853) |
| **#369** Queue: batch 2 - independent fixes outside the product hot path | 2026-11-24 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#358** task(secrets): register WEB_ENV_B64 and classify the integration keys it ships publicly | 2026-11-26 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#357** task(cleanup): remove dead abstractions and unscoped full-collection reads | 2026-11-24 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#356** task(a11y): label icon-only controls and add accessibility guideline tests | 2026-11-27 | `COMPLETED` | `REGRESSED` (Low) | #853 (Group B) |
| **#355** bug(l10n): hard-coded English strings, English defaults, and device locale ignored on first launch | 2026-11-27 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#354** bug(auth): account deletion leaves the user's Firestore data behind | 2026-11-24 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#353** feat(shopping-list): check off bought items and move them into inventory | 2026-12-02 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#351** feat(scan): continuous scanning session for many items | 2026-12-05 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#350** feat(inventory): multi-select bulk actions with undo | 2026-12-03 | `COMPLETED` | `REGRESSED / PARTIAL` (High) | #853 (Group A1; #805 for selection surfaces) |
| **#349** feat(inventory): search, filter and sort in product and collection lists | 2026-12-02 | `COMPLETED` | `PARTIAL` (Low, Tracked) | #325 |
| **#346** bug(data): deleting products or collections leaves dangling references and wrong counts | 2026-11-26 | `COMPLETED` | `REGRESSED` (High) | #853 (Group A1) |
| **#345** bug(product): unknown-barcode manual entry cannot save; edits erase barcode, image and tags | 2026-11-22 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#343** feat(insights): waste and consumption summary on the dashboard | 2026-12-03 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#342** bug(dashboard): expired items disappear from the dashboard | 2026-11-24 | `COMPLETED` | `PARTIAL` (Low) | #853 (Group B) |
| **#339** bug(settings): theme row always shows "System" and the app version is hard-coded | 2026-11-26 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#337** feat(activity): activity feed of automated and manual changes with revert | 2026-12-03 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#336** feat(inventory): one-tap "used" and "thrown away" actions that record consumption and waste | 2026-12-02 | `COMPLETED` | `REGRESSED` (High) | #853 (Group A1) |
| **#335** feat(expiry): read Norwegian best-before phrases and month/year dates | 2026-11-23 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#334** bug(auth): Google, Facebook and guest sign-ups get no default inventory or shopping list | 2026-11-23 | `COMPLETED` | `INTENTIONAL (#532)` | 9fb4d265 (kickstart empty states replace default lists) |
| **#333** bug(receipt): scanned receipt items land outside every inventory, never expire, and duplicate on rescan | 2026-11-22 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#331** bug(integrations): OAuth callback skips state check, reuses one PKCE verifier, and mishandles token responses | 2026-11-23 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#330** bug(integrations): store connections cannot be disconnected, never refresh, and leak across accounts | 2026-11-26 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#329** task(integrations): source-adapter interface and registry instead of the Provider enum switch | 2026-12-07 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#328** task(models): move presentation out of the domain model and inject a clock | 2026-12-07 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#326** task(core): one shelf-life inferer in foodsavr_core for every add path | 2026-11-24 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#324** feat(settings): per-account preferences model synced across devices | 2026-11-22 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#322** task(decision): adopt the ADR 0005 inbox now to capture consumption history on Spark | 2026-11-22 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#319** bug(ci): label sync strips area/ and risk/ labels from new issues | 2026-11-23 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#318** task(ci): run foodsavr_core package tests in Check & Test, local CI and make check | 2026-11-22 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#296** feat(monitoring): flexible multi-deployment monitoring (Spark, Blaze, external) and autonomous healing loop | 2026-11-22 | `COMPLETED` | `PARTIAL` (Medium) | #853 (Group A2) |
| **#293** task(ci): optimize workflow change triggers and group checks to avoid redundant setup | 2026-11-22 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#292** task(ci): add develop integration branch; main becomes deploy-only | 2026-11-22 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#278** Archive agent session transcripts centrally in GCS | 2026-11-22 | `COMPLETED` | `PARTIAL` (Medium, Tracked) | #626, #627, #628, #633 |
| **#271** Make every commit, PR, issue and run traceable to its agent session | 2026-11-22 | `COMPLETED` | `PARTIAL` (Low, Tracked) | #277, #665, #468 |
| **#268** chore: enforce JSONL for repository logs | 2026-11-21 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#265** docs: require bot-managed Dependabot rebases | 2026-11-21 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#261** docs: publish vision-led spec and documentation on GitHub Pages | 2026-11-21 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#257** fix(ci): deterministic shared browser auth startup | 2026-11-21 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#218** task: Web test environment deployment (GitHub Pages) + local web dev parity | 2026-10-17 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#212** Epic: design the Markdown source of truth — architecture and spec that agents iteratively align against | 2026-10-17 | `COMPLETED` | `PARTIAL` (Low, Tracked) | #213, #320 |
| **#192** task: unify receipt/Rema/barcode ingestion through the foodsavr_core pipeline | 2026-12-07 | `COMPLETED` | `REGRESSED` (High) | #853 (Group A2) |
| **#191** task: foodsavr_core package skeleton — LineItem model, normalizer, fuzzy matcher, shelf-life inference, confidence gate | 2026-10-09 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#190** task: reconcile TODO.md and README feature matrix with merged work | 2026-10-08 | `COMPLETED` | `PARTIAL` (Low, Tracked) | #204, #213 |
| **#189** task: CI hygiene — fix runner/Node deprecation warnings and 'Decide whether to run CI' annotation | 2026-10-08 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#167** task: Mostly-integration test suite policy with unit tests only where they fit better | 2026-10-04 | `COMPLETED` | `PARTIAL` (Low, Tracked) | #141, #501 |
| **#165** task: Firebase emulator-backed integration tests (auth, Firestore CRUD, rules) | 2026-10-07 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#164** task: Flutter integration tests for Android wired into CI (emulator + MCP tooling) | 2026-10-06 | `COMPLETED` | `INTENTIONAL (ADR 0007)` | ba11b18e (`android-smoke` manual dispatch only) |
| **#163** task: Playwright E2E suite for web wired into CI | 2026-10-05 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#162** task: Smoke tests for web and Android builds | 2026-10-05 | `COMPLETED` | `INTENTIONAL (ADR 0007)` | ba11b18e (`android-smoke` manual dispatch only) |
| **#161** task: Path-filtered CI - extend change-based triggers to all validation suites | 2026-10-04 | `COMPLETED` | `INTENTIONAL (ADR 0007)` | ba11b18e (Android CI moved to manual dispatch) |
| **#145** Setup release workflow, triggered by successful builds | 2026-11-22 | `COMPLETED` | `INTENTIONAL (ADR 0007)` | ba11b18e (Android manual-only; web/hosting gated) |
| **#127** feat: Decide on and implement product image/icon placeholder | 2026-12-02 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#126** chore: Add signing config for release build | 2026-11-22 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#121** feat: Restrict barcode scanner to devices with camera | 2026-11-24 | `COMPLETED` | `INTENTIONAL (d702ee40)` | d702ee40 (`WebBarcodeScanner` gated on camera) |
| **#105** Implement account deletion in AuthService and ProfileView | 2026-11-22 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#89** Stale connection shown in WebView | 2026-12-10 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#83** feat: Scan receipts | 2026-10-07 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#80** task: Add freezed | 2026-07-22 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#79** task: Add pkg go_router_builder | 2026-08-07 | `COMPLETED` | `INTENTIONAL (#770)` | 39a5a215 (`GoRouter` in `lib/app/router.dart` replaces `go_router_builder`) |
| **#75** Privacy notice and terms_of_service are hardcoded into configs... | 2026-10-07 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#72** Develop a robust backwards compatible, flexible and clean validation (Firestore) | 2026-10-03 | `COMPLETED` | `PARTIAL` (Low) | #853 (Group B) |
| **#70** Suggestion: Add caching layer for Firebase requests | 2026-10-07 | `COMPLETED` | `REGRESSED / PARTIAL` (Medium) | #853 (Group A3) |
| **#67** task: Setup minimal scripting solution for fetching grocery API data | 2026-07-19 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#65** Add some sort of caching layer for firebase to prevent extensive requests | 2026-10-07 | `COMPLETED` | `REGRESSED / PARTIAL` (Medium) | #853 (Group A3) |
| **#63** bug: slow paint time when refreshing | 2026-11-18 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#61** Write a migration script | 2026-05-01 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#58** Support drag down to refresh | 2026-04-28 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#56** feat: implement OCR for expiry date and OpenFoodFacts integration | 2026-10-07 | `COMPLETED` | `PARTIAL` (Medium) | #853 (Group A3) |
| **#54** Application freezes when reloading | 2026-04-27 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#43** Figure out how to get expiration date from products | 2026-03-09 | `COMPLETED` | `PARTIAL` (Low) | #853 (Group B; #288 covers heuristics) |
| **#42** Localizations script is invalid (auth.terms.required) is not defined | 2026-08-05 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#41** Make target to seed database, should be used after starting the firestore emulator | 2026-03-09 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#40** Store users products separate from inventories | 2026-03-08 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#39** Create dynamic switching between remote firestore and local emulators | 2026-03-08 | `COMPLETED` | `REGRESSED` (Medium) | #853 (Group A3) |
| **#38** Swichting to Norwegian locale does not work | 2026-03-08 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#34** Finish initial firebase integration | 2026-10-05 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#33** Configure / complete auth flow | 2026-10-07 | `COMPLETED` | `PARTIAL` (Medium) | #853 (Group A3) |
| **#28** Add "Continue as a guest" option to let users try out the app without creating an account | 2026-03-10 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#27** All users shall have one inventory and shopping list by default. | 2026-10-03 | `COMPLETED` | `INTENTIONAL (#532 / #536)` | 9fb4d265 + #536/#197 for group sharing |
| **#26** Setup Facebook authentication | 2026-11-24 | `COMPLETED` | `PARTIAL` (High, Tracked) | #601 |
| **#25** Add registry of personal products in addition to current global and existing products | 2026-03-10 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#19** feat: barcode scanning with google_ml_kit | 2026-03-08 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#18** task: integrate Riverpod for state management | 2026-03-01 | `COMPLETED` | `MET` | Verified in §8.2 |
| **#4** Remove dotenv | 2026-02-15 | `COMPLETED` | `REGRESSED` (Low) | #853 (Group B) |

### 8.2 Verified `MET` Evidence Notes (151 Issues at `9c3aff59`)

- **#846**: `FirestoreCatalogueApi.savePersonal` (`lib/domains/catalogue/src/firestore_catalogue_api.dart:124`) generates an auto-id when `entry.id` is blank; fake and tests updated.
- **#820**: Stock fields (`expiries`, `nonExpiringQuantity`, `shelfLifeHistory`, `withExpiry`, `adjustQuantity`, `takeStock`, `returnStock`) stripped from `Product` (`lib/models/product_model.dart`); `#712` migration test retained.
- **#819**: Product list, dashboard, expiry review, select-products, and collection detail read stock via `OwnedStock` (`lib/services/owned_stock.dart`).
- **#816**: Decision issue resolved by owner comment (option 3: one shopping list + per-store filter; standalone house-structured inventory) and split into #817, #612, #818.
- **#815**: Local mutations drop stale items and guard missing-id deletes (`test/controllers/product_list_removal_test.dart`, `test/repositories/product_repository_delete_test.dart`, `test/services/product_service_cache_test.dart`); only manual check box unchecked.
- **#811**: `EstimatedCountBanner` passed into `DashboardInsightsSection` (`lib/views/dashboard_view.dart:116`), no longer floating between sections.
- **#809**: `DashboardSectionGrid` (`lib/views/dashboard_view.dart:254`) composes grid on desktop and column on compact; `DashboardCollectionsSection` (`lib/widgets/dashboard/dashboard_collections_section.dart:68,93`) shows content-level Add action on wide viewports.
- **#808**: Single `/settings` entry point with sub-sections including `ProfileView(embedded: true)` (`lib/views/settings_view.dart:155`, `/profile` redirects to `/settings/profile` in `lib/app/routes.dart:246`).
- **#804**: `ActionEdge` preference (`lib/models/action_edge.dart`, `lib/widgets/settings/action_edge_section.dart`) wired into `ActionDock` (`lib/widgets/common/action_dock.dart`), `CollectionHeader`, `ProductListView`, and tested across widget/controller/model tests.
- **#794**: `PurchaseHistoryView` (`lib/views/purchase_history_view.dart`) shows `purchase.recorded` + local purchase lines, ingest actions on empty state, and zero suggestion/buy-again UI.
- **#771**: `intake` -> `inventory` `StockEffect` vertical slice implemented, `check_domain_imports.dart` passes (`440 files, 0 baseline entries, no unexpected cycle`).
- **#770**: `scripts/ci/check_domain_imports.dart` enforced in CI/make, `go_router_builder` removed, dynamic `GoRouter` in `lib/app/router.dart` / `routes.dart`, `owners/{ownerId}/effects` rules added.
- **#769**: `FeatureModuleScope` moved to `lib/platform/`, domain prefs split out of `PreferencesController`, inventory vs shopping list detail views split (`collection_detail_base.dart` + subclasses); 0 cyclic SCCs.
- **#768**: Duplicate-registration prevention designed and implemented (`specs/decisions/0014-duplicate-registration-prevention.md`, `DuplicateMatcher` in `packages/core`, `SessionDuplicateGuard` in `lib/domains/intake/`).
- **#767**: `specs/domains.md`, ADR 0013, `specs/registries/domains.yaml`, `packages/core/`, `lib/contracts/`, and 7 `domain/*` labels delivered.
- **#766**: All 7 domains under `lib/domains/` with `0` legacy baseline violations in `check_domain_imports.dart` and `DomainEventBus` + `AccountErasureRunner`.
- **#763**: PR review classification/attestation decomposed in `scripts/github/pr_review.py` + regression tests in `scripts/github/test_pr_review.py` (PR #822).
- **#762**: `.github/workflows/pull-request.yml:105` passes `--allow-behind` to `scripts/ci/check_pr_base.py`.
- **#761**: `make/bypass.mk:132` invokes `scripts/github/drain_merge_gate.py` on `make review-mode MODE=manual`.
- **#758**: Global candidate queue (`lib/views/catalogue_review_queue_view.dart`, `/settings/catalogue-review`) + Open Food Facts direct contribute link (`openFoodFactsContributeUri` in `lib/views/product_form_view.dart:506,729`).
- **#756**: `make dev-chrome` (`make/app.mk:31`, `make/firebase.mk:120-165`, `doc/local-web.md`) checks Flutter CI pin, starts emulators or reports exact occupying port/pid, and documents empty-emulator reload behavior.
- **#752**: `status/ci-*` label generation retired (`scripts/github/sync_labels.py`, PR #753).
- **#746**: Batch 10 queue tracker closed after shipping L1, L3-L6 and handing off #325 (still open) to batch 11 (#814, open).
- **#744**: Quota-skipped review retry & distinct gate summary implemented in `scripts/github/merge_gate.py:563-595,1336` and `scripts/github/test_pr_review.py:996`.
- **#743**: `scripts/github/manual_merge.py:27,203-206,372` delegates readiness checks to `checks.py` and passes all 22 tests in `scripts/github/test_manual_merge.py`.
- **#742**: `.agents/workflows/result.schema.json` and `.agents/telemetry/record.schema.json` document timing/quota fields, passing `scripts/agents/test_result_schema.py`.
- **#741**: `scripts/agents/system_status.py:956` points fault-intake remediation at `make infra-gcp-apply ENV=test` (verified in `test_system_status.py:390`).
- **#740**: All three collection create entry points (`lib/widgets/collection/create_collection_button.dart:41-62`, `lib/widgets/dashboard/dashboard_entry_points.dart:123-131,187-200`, `lib/views/collection_list_view.dart:129-145`) observe `CollectionCreateFlow.guard.busy` with matching widget tests.
- **#739**: `ReceiptIngestionService` (`lib/services/receipt_ingestion_service.dart:95-113,257-334,406-444`), `PendingItemsController`, `PendingItemsView`, `ReceiptListView`, and `specs/ingestion-pipeline.md:10,26,31` implement apply-match, catalog pick, quantity edit, clear-all persistence, and session re-entry (loyalty UI wiring explicitly gated on `#332`/`#194`).
- **#733**: All 5 Batch 9 lanes (`#734`-`#738`) merged cleanly; follow-ups (`#739`-`#745`) closed and owner actions/deferrals tracked in open issues.
- **#731**: `ReceiptIngestionService` (`lib/services/receipt_ingestion_service.dart:124-153`) serializes concurrent ingests per `'$userId/$receiptId'` (`test/services/receipt_ingestion_service_test.dart:906-933`).
- **#730**: `FeatureModuleRemoteConfig` (`lib/services/feature_module_remote_config.dart:31-45,93,120-136`) retries transient init failures with `[2s, 6s]` delays (`test/services/feature_module_remote_config_test.dart:93-155`).
- **#729**: `.github/workflows/merge-gate.yml:120` exports `RISK_BYPASS_UNTIL` into `scripts/github/merge_gate.py:1120`.
- **#722**: All 6 Batch 8 lanes (`#723`-`#728`) merged cleanly; follow-ups `#729`-`#731` closed and `#732`/`#628` open.
- **#714**: All 6 Batch 7 lanes (`#715`-`#720`) merged cleanly; carried owner actions and deferrals remain tracked in open issues.
- **#713**: Reconciled via `specs/decisions/0013-bounded-domains-and-contract-isolation.md`, `specs/domains.md`, `specs/registries/domains.yaml`, `lib/contracts/`, 7 domains in `lib/domains/`, and `dart run scripts/ci/check_domain_imports.dart` passing (`440 files, 0 baseline entries, no unexpected cycle`).
- **#712**: Independent `InventoryEntry` (`owners/{ownerId}/inventory`) and `ShoppingListEntry` (`owners/{ownerId}/shopping`), `DomainMigrationCoordinator` (`lib/app/domain_migration_coordinator.dart`), idempotent `markBought` (`lib/domains/shopping_lists/src/firestore_shopping_lists_api.dart:170-250`), entry-level discard/consume UI (`test/views/inventory_detail_view_test.dart`), and catalogue lookup/global review gate (`lib/views/product_form_view.dart:467-517`, `lib/domains/catalogue/src/firestore_catalogue_api.dart:187-341`, `firestore.rules:361-400`) are all implemented.
- **#707**: All 6 receipt-line matching ACs are satisfied via `SessionReceiptLineTracker` (`lib/domains/intake/src/session_receipt_line_tracker.dart`), `ProductService.matchReceiptLine`/`confirmExpiry`/`takeStock` (`lib/services/product_service.dart:287-420`), `BatchExpiryController` (`lib/controllers/batch_expiry_controller.dart:107-120,572-591,647-678`), `BatchExpiryStep` (`lib/widgets/expiry/batch_expiry_step.dart:143`), and tests.
- **#706**: All 4 planning ACs met in `#706` comments; 10 variants classified and chosen paths split into `#794` (closed via PR `#825`), `#795` (open), and `#796` (open).
- **#705**: `web/index.html:348-352` registers `web/sw.js` (`web/sw.js:49-60`) on `flutter-first-frame`.
- **#691**: `BulkItemsRepository` (`lib/repositories/bulk_items_repository.dart:59-66,125-143,167-171`) increments `membershipRevision` once per collection per batch matching `firestore.rules:124-129` (`test/repositories/bulk_items_repository_test.dart:196-328`).
- **#689**: Batch 6 integration flow tracker completed; all 6 tracked PRs (`#676`, `#677`, `#685`, `#686`, `#687`, `#688`) merged on 2026-12-05.
- **#684**: `GroceryImportNotice` (`lib/widgets/receipt/grocery_import_notice.dart:5-14`, `assets/translations/{en,nb}.json:685`) is shown in `lib/views/receipt_scan_view.dart:328` and `lib/features/third_party_integration/widgets/connections_list.dart:45`, alongside `batchExpiry.scanHint` (`lib/widgets/expiry/batch_product_step.dart:34`) and localization tests (`test/widgets/grocery_import_notice_test.dart:9-23`).
- **#682**: `BatchExpiryController` (`lib/controllers/batch_expiry_controller.dart:431-519,572-591`), `ReceiptBarcodeMapping` (`lib/services/receipt_barcode_mapping.dart`), `ReceiptIngestionService` (`lib/services/receipt_ingestion_service.dart:192`), and `isStoreBarcode` (`lib/services/scan_stock_service.dart:391-392`) implement chain-scoped matching and skip external lookup for prefix `20-29` codes (`test/controllers/receipt_scan_match_test.dart`).
- **#679**: `Gs1Code.parse` (`packages/core/lib/src/gs1.dart`, `packages/core/test/gs1_test.dart` passing in 88 `dart test` cases), `BarcodeScannerService` (`lib/services/barcode_scanner_service.dart:72-78,351-367`), `WebBarcodeScanner` (`lib/widgets/product/web_barcode_scanner.dart:21-29`), and `BatchExpiryController` (`lib/controllers/batch_expiry_controller.dart:407-423`, `test/controllers/batch_expiry_controller_test.dart:66-84`) handle GS1 DataMatrix/QR/Digital Link parsing and expiry fill.
- **#674**: `scripts/agents/system_status.py:744,988-1085,1137-1154` reports audit freshness and release/fault-intake health (`scripts/agents/test_system_status.py`).
- **#670**: Batch 6 shipped in PR `#672` (`2bcc11b`), closing `#667` and `#668`, with deferred follow-ups tracked (`#193` closed; `#344`, `#532` open).
- **#667**: (`fix(inventory): harden bulk delete`): `lib/repositories/bulk_items_repository.dart:94-116,146-164,187-207,278-305,338` batches product deletes with membership removals, retries without vanished collections on `skipGone`, and returns `stored.length + textItems.length` (`lib/widgets/inventory/bulk_actions.dart:110-112`, `test/repositories/bulk_items_repository_test.dart`, `#691` follow-up `6c88e119`).
- **#660**: (`Queue: batch 6`): All 6 planned lanes merged (`#685`, `#686`, `#687`, etc.) and follow-ups landed (`#691` -> `6c88e119`).
- **#657**: (`feat(agents): explore MERGE_TRAIN_DEPTH`): `.agents/tuning.json`, `scripts/github/tuning.py`, `scripts/github/merge_gate.py:789-798`, `scripts/agents/agent_audit.py:278-311` (`queue-hours-ready-v2` adapted cleanly to #625 readiness), covered by `test_agent_audit.py` and `test_merge_gate.py`.
- **#651**: (`Queue: batch 5`): Planned lanes (`#336` -> `99b7af3b`, `#353` -> `fb270e7b`, `#599` -> `c8580363`) merged and follow-ups `#667`/`#668` shipped.
- **#648**: (`Agent shell commands hang on cd; adopt git switch`): `AGENTS.md:34` local-shell rule, `scripts/agents/shell_hooks.py` + `test_shell_hooks.py` + `test_agentctl.py:3336-3342` + `test_system_status.py:772-778`, `.githooks/pre-push:9-10` uses `timeout` + `< /dev/null`, and zero branch-switching `git checkout` instructions remain.
- **#645**: (`feat(ci): merge gate honors RISK_BYPASS_UNTIL`): `scripts/github/merge_gate.py:81-83,431-500,1120-1152`, `test_merge_gate.py:1308-1435`, `specs/decisions/0012-pre-production-risk-bypass.md`, `.agents/skills/pr-integrate/SKILL.md`, `.agents/skills/integration-flow/SKILL.md`.
- **#635**: (`fix(ci): define green CI`): `.github/check-classes.json`, `scripts/github/checks.py`, `scripts/github/test_checks.py:184+`, `scripts/github/gitguardian_followup.py`, `scripts/agents/system_status.py:1190-1230` (`delivery/branch-ci`), `specs/ci-workflows.md`, `specs/agent-system.md:65`.
- **#625**: (`refactor(ci): drop merge/* labels & MERGE_GATE_FREEZE`): `merge/(auto|priority|freeze)` and `MERGE_GATE_FREEZE` removed outside historical records/ADRs; `.github/workflows/pull-request.yml:85` validates every non-draft PR; `.github/PULL_REQUEST_TEMPLATE.md:18-20` has `Door` and `Blast Radius`; `.agents/reviews/owner-merge.json` shared by `pr_review.py` and `merge_gate.py:643-658`.
- **#621**: (`fix(agents): auto-registered sessions never get a summary or close`): `scripts/agents/agentctl.py:721-749` (`ensure_session` derives from PR title / commit subject, explicit wins), `876-900` (`present_sessions` + `.agents/state/session-hygiene.jsonl` leaving frozen index untouched), `918-988` (`observability/sessions` status row), `1000-1053` (`sessions maintain --close-stale`); `AGENTCTL_ONLINE=0 scripts/agents/agentctl sessions list` reports `nosum_with_work=0`; covered in `scripts/agents/test_agentctl.py:222-265,3126-3260`.
- **#620**: (`fix(e2e): Web full E2E fails on daily`): Fixes from PR #677 (`f9ef6136` in `test/e2e/tests/{auth,camera_barcode_expiry,dashboard_home}.spec.ts`) still pass on `daily` in run `49015573045` (HEAD `9c3aff59`); the current `daily` failure in `#841` is unrelated specs (`legal_modals.spec.ts:99`, `responsive_affordances.spec.ts:14`, `settings_rework.spec.ts:98`).
- **#615**: (`fix(agents): mark only owner-class remediations as [owner]`): `scripts/agents/system_status.py:37-67` uses single `ACTION_CLASS_OWNER` table (0 `owner="owner"` calls), `586-632` (`BillingNotLinked` / `make session-archive`), `1175-1182` (`DISABLE_ORPHANED_COMMAND`), `scripts/human/menu.toml:115-120` & `make/human.mk:8-9` point to `agentctl workflow disable-orphaned --apply`, `specs/agent-system.md:52`, tested in `scripts/agents/test_system_status.py:461-550`.
- **#608**: (`feat(ui): long-press quick actions`): Shared `QuickActions` (`lib/widgets/common/quick_actions.dart`) handles `onLongPressStart` & `onSecondaryTapUp`; used by `AddProductQuickActions`, `CollectionQuickActions`, `StockActions`, `ShoppingListItemCard` (`lib/widgets/shopping/shopping_list_item_card.dart:91`); tested in `test/widgets/{common/quick_actions,product/add_product_quick_actions,collection/collection_quick_actions}_test.dart`.
- **#602**: (`bug(nav): switching top-level destinations restores sub-view`): `MainNavigationView._onDestinationSelected` (`lib/views/main_navigation_view.dart:44-48`) pops `PageTrail` and calls `goBranch(index, initialLocation: true)`; tested in `test/views/main_navigation_view_test.dart:216-277`.
- **#600**: (`feat(ui): polish pass`): `DashboardCollectionsSection` uses `Icon(Icons.add)` (`:109`), `DashboardInsightsSection` (`lib/widgets/dashboard/dashboard_insights_section.dart:133-216`) hides zero counts, `ListSortMenu` inline in `CollectionHeader`, `ListQueryControls` (`lib/widgets/inventory/list_query_controls.dart:40-53`) puts search above filter chips, empty shopping list (`lib/views/shopping_list_detail_view.dart:825-845`) collapses to compact `Wrap` and hides empty `_purchaseHistory`.
- **#599**: (`feat(ui): canonical UI guidelines`): `specs/user-stories.md#ui-guidelines` linked from `.gemini/skills/flutter-standards/SKILL.md:40`, `AppSizes` in `lib/ui/app_theme.dart`, `InlineSubmitField` reused, enforced by `test/validation/ui_guidelines_test.dart` (remaining rollout tracked in `#803-#811`).
- **#594**: (`refactor(ci): one AUTO_REVIEW switch`): `SELF_MANAGED_MERGE` & `AGENT_AUTO_REVIEW_ENABLED` removed across workflows/scripts/Terraform (`infra/terraform/github/variables.tf:112,150`); `.github/workflows/agent-ops.yml:98,105,489`, `.github/workflows/merge-gate.yml:117`, `scripts/github/merge_gate.py:102,599-634,1296`, `scripts/agents/system_status.py:25,823-824`, `make/bypass.mk:123-135`, `scripts/human/menu.toml:218-224`; `.github/workflows/pull-request.yml:85` decouples Validation.
- **#593**: (`refactor(di): resolve dependencies only in composition roots`): Zero `getIt` calls outside composition roots, enforced by `scripts/ci/check_di_roots.dart` with empty `scripts/ci/di_roots_baseline.txt` (`449f8ddd`, `7239ccc1`).
- **#590**: (`fix(ci): silence passing-test output in agent system validation`): `scripts/ci/local_ci.py:92-94,144,156` passes `-b` to all `unittest discover` runs, and `scripts/web/test_deploy_web.py:398-423` (`63bda2dd`) forwards child stdout/stderr through Python's buffered streams so passing runs emit no errors/annotations.
- **#585**: (`bug(ci): daily CI regression`): The Nov 29 `daily` failure recovered on `f3174a62` (run `47522583068`, verified after `#620` landed). The newer `daily` failure at `1ed5365f` / `9c3aff59` is tracked separately by open `#841`.
- **#579**: (`task(agents): assess agent event records, then remove or replace them`): Decision and no-new-records disposition recorded (`specs/agent-system.md:21`, comment referencing superseding `#665`); repository event writers retired and legacy records frozen in `4806f894` (`knowledge` skill migrated to Repowise/git/GitHub; before/after benchmark telemetry remains tracked in open `#665`).
- **#575**: (`chore(dev): run code generation when creating a worktree`): `make/repo.mk:26-31` (`worktree`) calls `scripts/create_worktree.sh`, which runs `flutter pub get` (`:62`) then `dart run build_runner build --delete-conflicting-outputs` (`:67-70`).
- **#574**: (`bug(web): install banner clipped on 390px mobile`): `LandingPageView` (`lib/views/landing_page_view.dart:98-114`) places `PwaInstallBanner` in `Scaffold.bottomNavigationBar` inside `Center(heightFactor: 1)` + `ConstrainedBox` with `SingleChildScrollView` body.
- **#573**: (`bug(web): deep-linked legal modal over skeleton`): `lib/routes/modal_underlay.dart` + `lib/app/router.dart:104`, tested in `test/routes/modal_underlay_test.dart` and `test/router_auth_flow_test.dart:617-665`.
- **#572**: (`bug(web): unknown routes silently redirect to /`): `lib/views/not_found_view.dart`, `lib/app/router.dart:62`, `lib/routes/redirect.dart:45,81-91`, tested in `test/router_auth_flow_test.dart:596-615`.
- **#570**: (`bug(auth): guest sign-in fails silently`): `GuestSignInButton` (`lib/widgets/auth/guest_sign_in_button.dart`), `AuthStatusMessages` with `onRetry` (`lib/widgets/auth/auth_status_messages.dart`), `AuthErrorHandler.isAppCheckFailure` (`lib/utils/auth_error_handler.dart:59-82`), `FirebaseAuthService._reportingFailures` (`lib/services/firebase_auth_service.dart:204-233`), tested in `test/views/auth_view_test.dart:321-371`.
- **#556**: `PendingPurchaseRemovalReconciler`, `PurchaseHistoryService`, `CollectionService.getSettledCollection`, and `ShoppingListDetailView` retain manual removal overrides across restarts until purchased items clear (`lib/services/pending_purchase_removal_reconciler.dart:21-105`, `lib/services/purchase_history_service.dart:14-281`, `lib/views/shopping_list_detail_view.dart:57-95,326-336`, `lib/main.dart:211-213`, `lib/register_module.dart:181-187`, `test/services/pending_purchase_removal_reconciler_test.dart`).
- **#534**: `heal(web)` 404 on deprecated `https://my-foodsavr-store.web.app`; resolved by pointing `MONITOR_TARGET_URL` to `https://foodsavr-test.web.app`, with repo-level stale-URL rejection verified in `scripts/setup/monitoring.sh` and `scripts/monitoring/test_setup_monitoring.py:195-209`.
- **#522**: Earlier `heal(web)` 404 on deprecated `https://my-foodsavr-store.web.app` (closed at owner request when monitor was disabled); stale-URL guard active in `scripts/setup/monitoring.sh` and `scripts/monitoring/test_setup_monitoring.py:195-209`.
- **#516**: Non-`succeeded` agent implement runs produce draft `(incomplete)` PRs stamped `<!-- agent-run: incomplete -->` (`.github/workflows/agent-ops.yml:390-437`), and `scripts/github/merge_gate.py:99-101,522-523` refuses to merge PRs matching `INCOMPLETE_RUN`.
- **#515**: `ensureEmulatorReachable` waits up to 20s (2s per attempt, 500ms delay) for Firebase Auth/Firestore emulators before `runApp` (`lib/main.dart:64-97`, `test/emulator_reachability_test.dart:1-90`).
- **#514**: Store OAuth credentials scoped per user/provider in secure storage (`StoreCredentials`, `OAuthController`, `OAuthService`, `SecureStorage`), revocation URLs configured (`assets/.env.example:23,34,44`, `scripts/secrets/registry.toml:306,378,442`), and Settings disconnect/reconnect UI wired (`connections_list.dart:78`, `connection_tile.dart:72-93`, `test/features/third_party_integration/`).
- **#512**: Transient connection/reset retries on emulator REST cleanup helpers implemented in `_retryEmulatorRequest` (`integration_test/test_harness.dart:95-131`), `fetchEmulator` (`test/e2e/tests/helpers.ts:28-40`), and `test/integration_test_harness_test.dart:1-71`.
- **#511**: Collection membership `revision` monotonic guard enforced in `firestore.rules:106-140`, `specs/schemas/collection.schema.json:26-31`, `lib/models/collection_model.dart:14,29`, `collection_repository.dart:47-61,488-533`, `product_repository.dart:279-282,343-369`, `bulk_items_repository.dart:65`, and tests (`collection_repository_revision_test.dart`, `firestore_crud_test.dart`, `firestore.rules.test.js:311-460`).
- **#496**: 22 workflows consolidated into 6 domain workflows (`pull-request.yml`, `merge-gate.yml`, `release.yml`, `agent-ops.yml`, `ops-maintenance.yml`, `manual-tools.yml`, plus `_reusable-*.yml` in `ba11b18e`) with job-level check mapping (`scripts/github/checks.py:49-238`, `.github/check-classes.json`), `validation_status.py:31-55`, `already_tested.sh`, `local_ci.py:64-198`, `.agents/system.json`, `specs/ci-workflows.md`, and zero dangling workflow references.
- **#489**: Environment-specific fault-intake credentials resolved via `levels env --env "$TELEMETRY_ENV"` (`test` on schedule) -> `PROJECT_ID` + `VAR_SUFFIX` matching `GCP_WORKLOAD_IDENTITY_PROVIDER$VAR_SUFFIX` and `GCP_TELEMETRY_SERVICE_ACCOUNT$VAR_SUFFIX` in `.github/workflows/ops-maintenance.yml:150-154,200-265` and `scripts/infra/apply.sh:331-334`.
- **#470**: Batch 4 queue tracker issue (closed as superseded by subsequent queue batches; current open batch `#814`).
- **#467**: Dead `GenericRepository` removed (`0` references across `lib/`, `test/`, `packages/`).
- **#453**: `agent-ops.yml` fetches & stages trusted (`OWNER`/`COLLABORATOR`/`MEMBER`) issue comments newest-first (`agent-ops.yml:201-221`), runs `local_ci.py --staged --group agents` and `--group docs` (`agent-ops.yml:296-298`, `local_ci.py:600-602`), and isolates non-`triage/ready-for-agent` label concurrency (`agent-ops.yml:99`). *(Minor note: Dart/Flutter checks at `agent-ops.yml:277-295` still run unconditionally, permitted by AC 2's `or runs all applicable changed groups`.)*
- **#451**: `agentctl stats` (`--since`, `--pr`, `--issue`, `--batch`, `--provider`, `--group-by`, `--format table|md|json`) implemented offline over SQLite (`scripts/agents/agentctl.py:321-327,377-386`, `scripts/agents/telemetry/stats.py:1-482`), `agentctl status` includes `telemetry_24h` (`agentctl.py:2694-2695`, `system_status.py:1326-1346`), documented in `specs/agent-system.md:117-126`, tests pass in `test_stats.py` & `test_system_status.py`.
- **#449**: Read-only stdlib telemetry extractors for T3 Code (`statev2.sqlite` `?mode=ro`, subagent dedup), Codex (including embedded `rate_limits`), Claude Code (with subagents), Antigravity ACP, and `agentctl` runs (`scripts/agents/telemetry/{__init__.py,t3_code.py,codex.py,claude_code.py,antigravity.py,agentctl_runs.py,git_diff.py}`), all passing `validate_telemetry_record()`, `Redactor.scan()`, and 50/50 unit tests (`scripts/agents/telemetry/test_*.py`).
- **#446**: Patch-equivalent review attestation carry-over across clean rebases verified via immutable commit-to-commit diffing and fail-closed publish re-verification (`scripts/github/pr_review.py:964,1270-1385,1577-1640,2513-2539,3015-3282`, `scripts/github/merge_gate.py:770-786,1100-1119`, `.github/workflows/agent-ops.yml:568-587,798-841`).
- **#445**: Worktree-isolated `scripts/git_bisect.py:1-352`, `make bisect` (`make/repo.mk:33-34`), `.agents/skills/git-bisect/SKILL.md:1-42` (+ `.claude`/`.gemini` symlinks), and `.agents/skills/diagnosing-bugs/SKILL.md:27`.
- **#431**: `agentctl.py:4281` persists bounded redacted `review_output`; `scripts/github/pr_review.py:2370-2402,3053-3076` propagates findings and sets `status="skipped"` / `reason="no-review-output"` when missing, tested in `scripts/github/test_pr_review.py:773-876`.
- **#429**: Batch 3 queue tracker issue (closed as superseded by subsequent queue batches; current open batch `#814`).
- **#415**: `requestStorageAccess: Permission denied.` reCAPTCHA console noise filtered cleanly by `isRecaptchaStorageAccessNoise` (`scripts/monitoring/probe_web.mjs:19-37,138`), covered in `scripts/monitoring/test_monitor_web.py:102-150`.
- **#398**: (`bug(ci): label events cancel Validation runs and CANCELLED checks block the merge gate`) — **MET**: `.github/workflows/pull-request.yml` (`labeled` / concurrency grouping) and `scripts/github/checks.py` handle cancelled check conclusions with tests (`test_checks.py`, `test_merge_gate.py`).
- **#397**: (`task(agents): repository JSONL logs make every logging PR conflict on GitHub`) — **MET**: Per-event logs resolved merge conflicts and were later retired under `#665`; `scripts/agents/check_logs.py` passes.
- **#383**: (`feat(modules): module resolver with Remote Config kill switches and user hiding`) — **MET**: `FeatureModuleResolver` (`lib/services/feature_module_resolver.dart`), Remote Config backing, and user module preferences are wired (`#465` tracks ADR 0008 follow-up).
- **#382**: (`task(modules): feature-module seam and bundled module registry`) — **MET**: `FeatureModuleRegistry` (`lib/services/feature_module_registry.dart`) loads bundled `specs/registries/feature-modules.yaml` and is schema-checked.
- **#373**: (`heal(web): PageError - Error`) — **MET**: `lib/utils/env_loader.dart` safely handles missing/empty `.env` without throwing on web.
- **#369**: (`Queue: batch 2 - independent fixes outside the product hot path`) — **MET**: Coordination queue superseded/completed across merged batch lanes.
- **#358**: (`task(secrets): register WEB_ENV_B64 and classify the integration keys it ships publicly`) — **MET**: `scripts/secrets/registry.toml` classifies public integration keys and migrated `WEB_ENV_B64` to `APP_ENV` (`30182e56`).
- **#357**: (`task(cleanup): remove dead abstractions and unscoped full-collection reads`) — **MET**: Dead generic abstractions removed and repository queries scoped to `userId`.
- **#355**: (`bug(l10n): hard-coded English strings, English defaults, and device locale ignored on first launch`) — **MET**: Device locale respected at startup, categories localized, and literal-text check enforced.
- **#354**: (`bug(auth): account deletion leaves the user's Firestore data behind`) — **MET**: `lib/services/firebase_auth_service.dart` runs account erasure handlers across Firestore collections and clears store tokens.
- **#353**: (`feat(shopping-list): check off bought items and move them into inventory`) — **MET**: Checkbox per row (`lib/widgets/collection/shopping_list_item_card.dart:91`), immediate vs "Done shopping" batch move (`lib/views/shopping_list_detail_view.dart:272-298,702-707`), `BoughtItemsService.moveToInventory` (`lib/services/bought_items_service.dart:34-83`) with estimated expiry, and swipe-to-remove with Undo (`lib/views/shopping_list_detail_view.dart:361-396,814-819`), covered by `test/views/collection_detail_shopping_actions_test.dart:392-456,525-542` and `test/services/bought_items_service_test.dart`.
- **#351**: (`feat(scan): continuous scanning session for many items`) — **MET**: Native "Scan several" mode (`lib/views/barcode_scan_view.dart:362-435,561-588`), `MultiScanController` (`lib/controllers/multi_scan_controller.dart`) with no 2s cooldown (`_visibleCode` clears after two empty frames), stationary package deduplication, distinct expiry batching, and batch save/unknown form flow, covered by `test/controllers/multi_scan_controller_test.dart` and `test/views/multi_scan_view_test.dart:229-320`.
- **#345**: (`bug(product): unknown-barcode manual entry cannot save; edits erase barcode, image and tags`) — **MET**: `ProductFormView` (`lib/views/product_form_view.dart:325-365`) cleanly separates `widget.product` edit (`_catalogue.savePersonal` preserving `barcode`, `imageUrl`, `tags`, `unit`, `source`, `globalProductId`) from `RegistrationDraft? prefill` create (no `'0'` sentinel), validates before write (`:327`), and uses repository-generated IDs (`id: ''`), covered by `test/views/product_form_view_test.dart:170-311`.
- **#343**: (`feat(insights): waste and consumption summary on the dashboard`) — **MET**: `WasteInsightGenerator` (`lib/services/insights/waste_insight_generator.dart`), `WasteInsightCard`, and `/dashboard/waste` (`WasteInsightView`) compute 30-day metrics and weekly bars with tests (`test/services/insights/waste_insight_generator_test.dart`, `test/widgets/insights/waste_insight_card_test.dart`).
- **#339**: (`bug(settings): theme row always shows "System" and the app version is hard-coded`) — **MET**: `AppearanceSection` (`lib/widgets/settings/appearance_section.dart`) reflects live `themeNotifier` state and `SettingsView` (`lib/views/settings_view.dart`) loads runtime version via `PackageInfo.fromPlatform()`.
- **#337**: (`feat(activity): activity feed of automated and manual changes with revert`) — **MET**: `ActivityController` (`lib/controllers/activity_controller.dart`) and `/dashboard/activity` (`ActivityView`) merge and paginate events with compensating reverts, tested in `test/controllers/activity_controller_test.dart` and `test/views/activity_view_test.dart`.
- **#335**: (`feat(expiry): read Norwegian best-before phrases and month/year dates`) — **MET**: `ExpiryDateParser` (`lib/utils/expiry_date_parser.dart`) supports Norwegian phrases (`best før`, `holdbar til`, `siste forbruksdag`) and numeric/named month-year end-of-month resolution, tested in `test/utils/expiry_date_parser_test.dart:85-125`.
- **#333**: (`bug(receipt): scanned receipt items land outside every inventory, never expire, and duplicate on rescan`) — **MET**: `ReceiptIngestionService` (`lib/services/receipt_ingestion_service.dart:124-177,259-334,376-399`) resolves explicit/default inventory, assigns estimated expiry batches via `ProductService.addExpiry`, adds created IDs to target collection, and enforces idempotency via `ReceiptRecord.idFor` (`receipt:<store>:<hash>`), tested in `test/services/receipt_ingestion_service_test.dart`.
- **#331**: (`bug(integrations): OAuth callback skips state check, reuses one PKCE verifier, and mishandles token responses`) — **MET**: `OAuthUtil` (`lib/features/third_party_integration/oauth_util.dart`) uses per-attempt PKCE verifier and verifies `state`; `OAuthService` (`lib/features/third_party_integration/services/oauth_service.dart`) checks account generation, converts `expires_in`, and surfaces non-200 errors without logging secrets.
- **#330**: (`bug(integrations): store connections cannot be disconnected, never refresh, and leak across accounts`) — **MET**: `SecureStorageService` (`lib/services/secure_storage_service.dart`) uid-scopes store keys and clears on account switch/sign-out/delete; `StoreCredentials` (`lib/features/third_party_integration/services/store_credentials.dart`) implements single-flight refresh, 401 retry, and revoke/disconnect UI.
- **#329**: (`task(integrations): source-adapter interface and registry instead of the Provider enum switch`) — **MET**: `SourceAdapter` (`lib/features/third_party_integration/interfaces/source_adapter.dart`), `SourceAdapterRegistry`, and DI registration replace the enum switch.
- **#328**: `lib/models/product_model.dart` is pure Dart (no `flutter` or `easy_localization` imports); status UI moved to `lib/widgets/product/product_status_style.dart`; `Clock` from `package:clock` is injected across `ExpiryEntry`, `StockedProduct`, `ProductService`, and `ExpiryDateParser` with fixed-date tests in `test/models/stocked_product_test.dart:59-118`.
- **#326**: `packages/core/lib/src/shelf_life.dart` (`ShelfLifeInferer.estimate`) reconciles `_tagDays`, `_categoryAliases`, `_keywordCategories`, and `defaultDays`; `lib/utils/shelf_life.dart` delegates to it, `IngestionPipeline` + `ReceiptIngestionService` assign inferred expiry batches, and `lib/views/product_form_view.dart:767-803` prefills expiry on category change. (`packages/foodsavr_core` -> `packages/core` rename was intentional in `5fe20a54` / ADR 0013.)
- **#324**: `UserPreferences` (`lib/models/user_preferences_model.dart`), `IPreferencesRepository` + cached `PreferencesRepository`, `PreferencesController`, `CollectionPreferencesController`, `FunctionalitySection` UI, `en.json`/`nb.json` (`:823-828`), widget tests (`test/views/settings_view_test.dart:746-779`), and `specs/data-model.md:5` are all intact.
- **#322**: `specs/decisions/0005-hybrid-event-log-and-crud.md:7,81-105` and `specs/contracts/raw-event.schema.json` document the Inbox transition phase and `userCommand` (`consumed`, `discarded`, `dismissed`), cleanly extended by ADR 0013.
- **#319**: `scripts/github/sync_labels.py:98-111` preserves existing valid `area/*`, `risk/*`, `priority/*`, `domain/*`, `type/*` labels on non-PR issues while keeping path-based classification on PRs.
- **#318**: `packages/core/test/` runs in `scripts/ci/run_tests.dart:12-13`, `scripts/ci/select_tests.dart:27`, `scripts/ci/local_ci.py:136-137`, `make/quality.mk:38`, `.github/workflows/_reusable-dart-checks.yml:98-99`, `specs/qa-testing.md:8,16`, and `specs/ci-workflows.md:7`.
- **#293**: CI workflows were consolidated (`#496`) into `pull-request.yml`, `release.yml`, and `ops-maintenance.yml` sharing `gate`, `_reusable-dart-checks.yml`, `_reusable-web-playwright.yml`, single `build-web` reused by `release-web`, and `deps` path gating on `dependency-review-action` (`pull-request.yml:163`).
- **#292**: `origin/develop` is the default integration branch; `daily -> weekly -> stable` fast-forward promotion runs via `release.yml:650-736` (`promote_release.py`); `.github/dependabot.yml` targets `develop`; documented in `specs/decisions/0007-develop-integration-branch-and-fast-forward-deploy.md`.
- **#268**: Active logs use UTF-8 JSONL (`log/*.jsonl`, `specs/sync-ledger.jsonl`); `scripts/agents/check_logs.py` enforces UTF-8 JSONL (final newline, no blank lines, non-JSON number rejection) in `pull-request.yml:136-138` and `local_ci.py:91`, skipping frozen `#665` paths (`check_logs.py:39`).
- **#265**: `AGENTS.md:57-60` points to the canonical Dependabot rule in `.agents/skills/pr-merge/SKILL.md:31-33` (`@dependabot rebase`, wait for bot head & CI, never manually rebase/edit, close unresolvable conflicts with explanation), mirrored identically to `.claude/skills/pr-merge/SKILL.md` and `.gemini/skills/pr-merge/SKILL.md`.
- **#261**: `doc/pages-home.md`, `mkdocs.yml`, and `scripts/docs/` build and validate the vision-led spec + docs site on PRs (`pull-request.yml:371-398`) and publish to GitHub Pages from `stable` (`release.yml:594-647`), while preserving Flutter `web-build` artifacts.
- **#257**: `test/e2e/playwright.config.ts:6` runs `globalSetup: './global-setup.ts'` to seed/verify `bob@example.com`, and `test/e2e/tests/app.smoke.spec.ts:40-71` asserts Dashboard, logout to landing/auth, and zero page/console errors.
- **#218**: `make build-web` and `make serve-web` (`make/app.mk:35-44`) plus `make dev-chrome` + `doc/local-web.md` provide local web dev parity; persistent web test deployment intentionally evolved from GitHub Pages to Firebase Hosting `test` sites (`release.yml:440-552`, ADR 0007) and `doc/getting_started.md` was intentionally retired into `doc/humans.md` & `doc/local-web.md` (ADR 0011:9,22); `doc/test-strategy.md:38-40` documents the web/emulator flow.
- **#191**: `packages/core/` (renamed from `packages/foodsavr_core` per ADR 0013 `5fe20a54`) contains pure-Dart `LineItem`, `Normalizer`, `FuzzyMatcher`, `ShelfLifeInferer`, `ConfidenceGate`, `Pipeline`, unit tests, and root `pubspec.yaml:67` path dependency.
- **#189**: All workflows use `actions/github-script@v8` (`release.yml:399`), Node `22` (`_reusable-web-playwright.yml:50,110`, `agent-ops.yml:185,599,940`, `.github/actions/web-probe/action.yml:66`), `ubuntu-latest` (plus `ubuntu-24.04` for KVM `android-smoke`), and explicit `gate` (`Decide whether to run CI`) path-filter outputs (`pull-request.yml:61-294`).
- **#165**: `integration_test/auth_test.dart` (210 lines), `integration_test/firestore_crud_test.dart` (1,339 lines), and `integration_test/inventory_api_test.dart` test against Auth/Firestore emulators; `firestore-rules/tests/firestore.rules.test.js` runs `@firebase/rules-unit-testing` in `_reusable-web-playwright.yml:94-139` and `make rules-test` (`make/firebase.mk:197-199`); `firestore.rules` is now tracked at root per ADR 0010 (`specs/decisions/0010-track-firestore-rules-during-test-phase.md`) superseding the `#165`/`#185` secret workaround.
- **#163**: `test/e2e/tests/{navigation,collections,transfers}.spec.ts` (plus 11 more specs) run sequentially (`workers: 1`) against Firebase emulators in `_reusable-web-playwright.yml:29-93` with failure artifacts uploaded (`web-e2e-artifacts`).
- **#127**: `lib/widgets/product/product_card_normal.dart:59` renders `ProductIcon.fromProduct`; no `TODO` remains under `lib/widgets/product/`.
- **#126**: `android/app/build.gradle.kts:28-44,109-140` reads `android/key.properties` or `ANDROID_KEYSTORE_*` env vars to configure `signingConfigs.release` and fails `preProductionReleaseBuild` when credentials are missing.
- **#105**: (`Implement account deletion in AuthService and ProfileView`): `AuthService.deleteAccount` (`lib/services/firebase_auth_service.dart:361-374`) wired from `ProfileView` (`lib/views/profile_view.dart:110-114`) to `DeleteAccountView` (`lib/views/delete_account_view.dart`).
- **#89**: (`Stale connection shown in WebView`): `lib/features/third_party_integration/widgets/web_view.dart:48-70,107-116` clears cache & localStorage in `_clearWebViewSession()` behind a `FutureBuilder` and handles `didUpdateWidget` generation changes; tested in `test/features/third_party_integration/web_view_test.dart`.
- **#83**: (`feat: Scan receipts`): `receipt_recognition: ^0.2.9` (`pubspec.yaml:59`), `ReceiptScanView` (`lib/views/receipt_scan_view.dart`), `ReceiptPhotoReader`, and `ReceiptIngestionService` (`lib/services/receipt_ingestion_service.dart`) implemented and tested.
- **#80**: (`task: Add freezed`): `freezed` and `freezed_annotation` in `pubspec.yaml:66,93`, used in `lib/models/*.dart` and `lib/features/third_party_integration/models/*.dart`.
- **#75**: (`Privacy notice and terms_of_service are hardcoded into configs`): `LegalDocs` (`lib/constants/legal_docs.dart`) loads versioned manifests and documents from `assets/legal/` (`pubspec.yaml:110`).
- **#67**: (`task: Setup minimal scripting solution for fetching grocery API data`): Closed as superseded by in-app integration (#74 -> #76); Rema 1000, Coop, and Trumf clients/adapters live in `lib/features/third_party_integration/`.
- **#63**: (`bug: slow paint time when refreshing`): `ProductListController.load` (`lib/controllers/product_list_controller.dart:109,136`) fetches concurrently and calls `notifyListeners()` once; `DashboardController.load` (`lib/controllers/dashboard_controller.dart:146`) also publishes a single `notifyListeners()` notification.
- **#61**: (`Write a migration script`): `scripts/update_schema.dart`, `migrations/permanent.json`, and `test/scripts/update_schema_test.dart` exist (`8888254a`, #62), alongside domain migrations in `lib/domains/*/src/*migration.dart`.
- **#58**: (`Support drag down to refresh`): `AppRefreshIndicator` (`lib/widgets/common/app_refresh_indicator.dart`) integrated in `RetryScaffold` (`lib/widgets/common/retry_scaffold.dart:131,159,207`) across main views.
- **#54**: (`Application freezes when reloading`): Fixed in `c196e065` (#60); `lib/main.dart:105-111,159-168` handles `duplicate-app`/`already-initialized` and always dismisses the startup loader, and `lib/service_locator.dart:25` runs dev seeding asynchronously.
- **#42**: (`Localizations script is invalid (auth.terms.required) is not defined`): `dart run scripts/locale/check_localizations.dart` passes (`701 used keys checked`); `auth.terms.required` is gone.
- **#41**: (`Make target to seed database, should be used after starting the firestore emulator`): `scripts/seed_database.dart` uses `StandaloneSeedingService` (`lib/services/standalone_seeding_service.dart`) and is wired via `make locale-seed` in `make/firebase.mk:193-195` (note: named `locale-seed` instead of `seed`, and `make/firebase.mk:203` help text says `seed-remote` instead of `remote-seed`).
- **#40**: (`Store users products separate from inventories`): Personal products stored in `owners/{ownerId}/catalogue` separate from `owners/{ownerId}/inventory` and global `products`; `/dashboard/my-products` and `/dashboard/registry` exposed on dashboard (`lib/widgets/dashboard/dashboard_insights_section.dart:138`, `lib/widgets/dashboard/dashboard_entry_points.dart:205`).
- **#38**: (`Swichting to Norwegian locale does not work`): `LanguageTogglePill` (`lib/widgets/settings/shorthand_toggles.dart:9-33`) calls `context.setLocale(Locale('nb'))`; `EasyLocalization` and `MyApp` (`lib/main.dart:221-228,254`) wire `supportedAppLocales = [enLocale, nbLocale]`.
- **#34**: (`Finish initial firebase integration` — Remember me): `AuthView` checkbox (`lib/views/auth_view.dart:205-208`) -> `UserController.rememberMe` -> `AuthService.signIn` calls `setPersistence(LOCAL/SESSION)` before `signInWithEmailAndPassword` (`lib/services/firebase_auth_service.dart:87-93`); tested in `test/services/auth_service_test.dart:424-470`.
- **#28**: (`Add "Continue as a guest" option`): `GuestSignInButton` (`lib/widgets/auth/guest_sign_in_button.dart`), `AuthService.signInAsGuest()` (`lib/services/firebase_auth_service.dart:295-296`), anonymous-to-email linking in `signUp()` (`lib/services/firebase_auth_service.dart:110-116`), and guest cleanup on sign-out (`lib/services/firebase_auth_service.dart:338-340`).
- **#25**: (`Add registry of personal products in addition to current global and existing products`): Personal product registry stored in `owners/{ownerId}/catalogue/{entryId}` via `CatalogueApi` / `FirestoreCatalogueApi` (`lib/domains/catalogue/api.dart`, `lib/domains/catalogue/src/firestore_catalogue_api.dart`) separate from global `products`.
- **#19**: (`feat: barcode scanning with google_ml_kit`): `google_mlkit_barcode_scanning` (`pubspec.yaml:53`), `BarcodeScannerService` (`lib/services/barcode_scanner_service.dart`), `BarcodeScannerOverlay` (`lib/widgets/product/barcode_scanner_overlay.dart`), and `BarcodeScanView` (`lib/views/barcode_scan_view.dart`) add/create products.
- **#18**: (`task: integrate Riverpod for state management`): Closed via deliberate pivot (`"let's go with flutter_it"`); `watch_it` + `get_it` + `injectable` (`pubspec.yaml:42-43,49`) are integrated across the app.
