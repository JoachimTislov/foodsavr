# QA & Testing

Absorbed from `doc/test-strategy.md` and CI (@ 103a70f):

- Unit tests under `test/`, integration tests under `integration_test/`, driver under `test_driver/`.
- CI runs analyze, localization check, unit tests, coverage, validation gates (`pull-request.yml`).
- Validation/eval setup tracked by #158 (remaining: #166, #168).
- `core` is pure Dart and unit-testable without Firebase emulators. Its suites live in `packages/core/test/` and run with `dart test` inside the package: in `Check & Test` and `scripts/ci/local_ci.py` through `scripts/ci/run_tests.dart`, and in `./foodsavr check` through `./foodsavr check test`.

## Coverage matrix (#141)

Beta-visible journeys (specs/registries/feature-modules.yaml) mapped to the suite that pins them and the CI job that verifies it. "Web validation" runs `Web smoke test` on PRs and `Web full E2E` on release channels; "Android smoke test" is the manual-dispatch emulator job running `integration_test/all_tests.dart`.

| Journey | Target | Suite | Verification job |
|---|---|---|---|
| Auth sign-up/sign-in/sign-out, wrong password, account deletion | Android emulator | `integration_test/auth_test.dart` | Android smoke test |
| Auth redirects, sign-out redirect, route guards | Widget (fake repos) | `test/router_auth_flow_test.dart` (#136) | Check & Test |
| Auth session transitions (sign-out to landing, form sign-in, wrong password) and unsupported routes | Web, emulators | `test/e2e/tests/session_and_routes.spec.ts`, `test/e2e/tests/auth.spec.ts` | Web validation |
| Product/inventory CRUD, reload persistence, stock events, offline sync | Android emulator | `integration_test/firestore_crud_test.dart`, `integration_test/inventory_api_test.dart` | Android smoke test |
| Product create/update/delete in an inventory across reload | Web, emulators | `test/e2e/tests/inventory_products.spec.ts` | Web validation |
| Shopping list create, quick import, essentials, check-off into inventory | Web, emulators | `test/e2e/tests/shopping_list_checkout.spec.ts`, `test/e2e/tests/collections.spec.ts`, `test/e2e/tests/essentials_and_quick_import.spec.ts` | Web validation |
| Barcode scan, unknown barcode, camera denial, expiry batch entry | Web, emulators | `test/e2e/tests/camera_barcode_expiry.spec.ts`, `test/e2e/tests/web_camera_scan.spec.ts` | Web validation |
| Collections list/create/rename/delete | Web, emulators | `test/e2e/tests/collections.spec.ts` | Web validation |
| Dashboard, navigation, deep links, modal routes | Web | `test/e2e/tests/navigation.spec.ts`, `test/e2e/tests/dashboard_home.spec.ts`, `test/e2e/tests/legal_modals.spec.ts` | Web validation |
| Settings, modes, export (CSV/JSON), theme/PWA startup | Web | `test/e2e/tests/settings_rework.spec.ts`, `test/e2e/tests/startup_and_pwa.spec.ts`, `test/e2e/tests/responsive_affordances.spec.ts` | Web validation |
| Data export download | Web, emulators | `test/e2e/tests/settings_rework.spec.ts` | Web validation |
| Transfers overview | Web | `test/e2e/tests/transfers.spec.ts` (stub module; real transfers tracked by #106) | Web validation |

## Verification loop (per ADR 0002)

The system shall behave as the intended usage induces: tests apply against the main entry points and core parts of the system, minimizing suite runtime.

- **Hash-based caching**: per-test input hashes (test file + transitive imports + Dart SDK version, plus fixture files that select the test); a matching previously-green hash skips the test as cached-green. Widgetbook tests hash `assets/translations/*.json`, and `catalog_coverage_test.dart` also hashes `design/WIDGETS.md`.
- **Relational selection**: changed files map to the tests that relate to them through import relations; only the affected slice runs. Translation JSON selects `test/widgetbook/`, and `design/WIDGETS.md` selects `test/widgetbook/catalog_coverage_test.dart`. Cataloged `lib/` and `tool/widgetbook/` Dart changes already select `test/widgetbook/widgetbook_smoke_test.dart` through that import closure.
- **Package tests**: `scripts/ci/select_tests.dart` also enumerates `packages/core/test/`; a change under `packages/core/lib/` (resolved from `package:core` imports) selects the package tests whose import closure it touches, and a change to the package `pubspec.yaml` or `analysis_options.yaml` selects all of them. `scripts/ci/run_tests.dart` runs the selected package tests with `dart test` in `packages/core` (after `dart pub get`), with the same per-test hash caching. The full suite includes them.
- **Core workflow pinning**: login (`test/services/auth_service_test.dart`, `test/router_auth_flow_test.dart`), receipt scanning (`test/services/receipt_ingestion_service_test.dart`), inventory synchronization (`test/services/collection_service_integration_test.dart`), and domain/model invariants always run on CI triggers. Device-dependent `integration_test/` suites stay out of the unit gate; `select_tests.dart` selects them when `integration_test/` or their import closure changes, and they run against the Firebase emulators in the `Android smoke test` job of `pull-request.yml` (on manual dispatch and on PRs whenever the Dart job runs, #123/#124).
- **Full suite**: on `daily` pushes (nightly, with coverage), on `weekly`/`stable` pushes without full evidence for the SHA, via `workflow_dispatch`, and whenever any selection-machinery input changes (`scripts/ci/select_tests.dart`, `.github/workflows/pull-request.yml`, `.github/workflows/_reusable-dart-checks.yml`, `pubspec.yaml`, `pubspec.lock`, `analysis_options.yaml`).
