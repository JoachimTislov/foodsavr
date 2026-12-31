# QA & Testing

Absorbed from `doc/test-strategy.md` and CI (@ 103a70f):

- Unit tests under `test/`, integration tests under `integration_test/`, driver under `test_driver/`.
- CI runs analyze, localization check, unit tests, coverage, validation gates (`pull-request.yml`).
- Validation/eval setup tracked by #158 (remaining: #166, #168).
- `core` is pure Dart and unit-testable without Firebase emulators. Its suites live in `packages/core/test/` and run with `dart test` inside the package: in `Check & Test` and `scripts/ci/local_ci.py` through `scripts/ci/run_tests.dart`, and in `./foodsavr check` through `./foodsavr check test`.

## Verification loop (per ADR 0002)

The system shall behave as the intended usage induces: tests apply against the main entry points and core parts of the system, minimizing suite runtime.

- **Hash-based caching**: per-test input hashes (test file + transitive imports + Dart SDK version, plus fixture files that select the test); a matching previously-green hash skips the test as cached-green. Widgetbook tests hash `assets/translations/*.json`, and `catalog_coverage_test.dart` also hashes `design/WIDGETS.md`.
- **Relational selection**: changed files map to the tests that relate to them through import relations; only the affected slice runs. Translation JSON selects `test/widgetbook/`, and `design/WIDGETS.md` selects `test/widgetbook/catalog_coverage_test.dart`. Cataloged `lib/` and `tool/widgetbook/` Dart changes already select `test/widgetbook/widgetbook_smoke_test.dart` through that import closure.
- **Package tests**: `scripts/ci/select_tests.dart` also enumerates `packages/core/test/`; a change under `packages/core/lib/` (resolved from `package:core` imports) selects the package tests whose import closure it touches, and a change to the package `pubspec.yaml` or `analysis_options.yaml` selects all of them. `scripts/ci/run_tests.dart` runs the selected package tests with `dart test` in `packages/core` (after `dart pub get`), with the same per-test hash caching. The full suite includes them.
- **Core workflow pinning**: login (`test/services/auth_service_test.dart`, `test/router_auth_flow_test.dart`), receipt scanning (`test/services/receipt_ingestion_service_test.dart`), inventory synchronization (`test/services/collection_service_integration_test.dart`), and domain/model invariants always run on CI triggers. Device-dependent `integration_test/` suites stay out of the unit gate; `select_tests.dart` selects them when `integration_test/` or their import closure changes, and they run against the Firebase emulators in the `Android smoke test` job of `pull-request.yml` (on manual dispatch and on PRs whenever the Dart job runs, #123/#124).
- **Full suite**: on `daily` pushes (nightly, with coverage), on `weekly`/`stable` pushes without full evidence for the SHA, via `workflow_dispatch`, and whenever any selection-machinery input changes (`scripts/ci/select_tests.dart`, `.github/workflows/pull-request.yml`, `.github/workflows/_reusable-dart-checks.yml`, `pubspec.yaml`, `pubspec.lock`, `analysis_options.yaml`).
