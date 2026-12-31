---
name: flutter-standards
description: FoodSavr Dart/Flutter standards. Use before writing, refactoring, testing, or reviewing code under lib/, test/, packages/.
metadata:
  audience: agent
  chain: "implement, pr-quality, pr-resolve"
  paths: "lib/**,test/**,integration_test/**,packages/**"
---

# FoodSavr Flutter standards

The single source of truth for how FoodSavr code is written. `pr-quality` applies it on the Standards axis. Where it conflicts with [architecture.md](../../../specs/architecture.md), the spec wins and the conflict is a sync finding.

Stack: Dart, Flutter (SDK >=3.32.0), Firebase Auth/Firestore, GetIt + `injectable`, `watch_it`, `logger`, `easy_localization`. Translations: `localization`.

## Layers

| Layer | Location | Holds |
|---|---|---|
| UI | `lib/views/`, `lib/widgets/` | Screens and reusable widgets; consume controllers and services only |
| Controller | `lib/controllers/` | `watch_it`-reactive view state |
| Service | `lib/services/`, `lib/features/*/services/` | Business logic, validation, orchestration |
| Data | `lib/interfaces/` (`i_*.dart`), `lib/repositories/` | Repository contracts and Firestore implementations |
| Domain | `lib/models/` | Plain data classes with `toJson`/`fromJson` |
| Contracts | `lib/contracts/` | Pure-Dart IDs, snapshots, commands, events; no Flutter, Firebase, storage types, or collection paths |
| Shared core | `packages/core/` | Pure Dart; no Flutter or Firebase imports |

A new feature follows that order: model → interface → repository → service (constructor-injected interface) → `@injectable` registration → controller/view. Run `dart run build_runner build --delete-conflicting-outputs` after DI changes.

## Rules

- **Business logic lives in models, services, or controllers.** Widget `build` methods and view helpers hold markup only.
- **One widget per file.** Extract widgets as classes, never private `_buildX()` builders; centralize duplicated markup and logic in `lib/widgets/common/`.
- **Inject, never instantiate.** Constructor injection with `@injectable`; depend on `i_*` interfaces; call `getIt<T>()` only in a composition root (`main.dart`, `lib/views/**`, `lib/routes/routes.dart`) and pass dependencies down; no `getIt` fallbacks in widgets, utils, or services. `scripts/ci/check_di_roots.dart` enforces it against a shrinking baseline.
- **Registration is `injectable` annotations only**: `@lazySingleton` by default, `@singleton` when eager, `@preResolve` for async, `@Named` for primitives, third-party instances in a `@module`; no `getIt.register*` in `lib/`. The accessor is `getIt` from `lib/injection.dart`. Guard optional or platform-only services with `getIt.isRegistered<T>()` in the composition root and pass `null` down.
- **Reactive views extend `WatchingWidget` or `WatchingStatefulWidget`** and watch `ChangeNotifier` controllers with `watchIt<C>()`, or one field with `watchPropertyValue((C c) => c.field)` to narrow rebuilds. Every `watch*` call runs at the top of `build`, unconditionally and in the same order each build, never inside callbacks or builders.
- **Firestore transactions return data.** Update application state after the transaction completes, never inside it.
- **Layouts adapt to the window width.** Branch on `WindowSize` (compact, medium, expanded), never on the platform; bottom navigation on compact, a navigation rail beyond; list-and-detail screens use `MasterDetailLayout` on expanded; cap page content with `ContentConstraint`/`SliverContentConstraint` inside the scroll view; keep the compact layout unchanged.
- **Lightweight forms are bottom sheets.** Simple create/edit forms use `showModalBottomSheet` behind a static `show()`; full routes are for complex views.
- **UI guidelines.** Follow [the spec's UI guidelines](../../../specs/user-stories.md#ui-guidelines): sizes from `AppSizes`, inline add fields through `InlineSubmitField`.
- **Material 3 through the theme.** Colors from `ColorScheme.fromSeed`; component styles and typography in the central `ThemeData` (`lib/utils/app_theme.dart`, `lib/constants/material3_config.dart`); light, dark, and system modes.
- **No hard-coded values.** Constants in `lib/constants/`; user-facing strings through `easy_localization`.
- **Use configuration classes directly.** Call config classes such as `ProductCategory` (`lib/constants/product_categories.dart`) and `CollectionConfig` (`lib/constants/collection_config.dart`) at the call site instead of writing thin wrapper helpers that only delegate to them.
- **Errors** are logged with `logger` and surfaced with an informative snackbar, or an inline live-region banner when the error occurs inside a modal.
- **Encapsulation**: keep markup in the file that uses it until a second user exists; extract only verified duplication.
- **Style**: Effective Dart; `snake_case` files, `PascalCase` types, `camelCase` members, `_private`; `const` constructors and immutable widgets where possible; flat control flow (records, pattern matching, collection `if`/spread) over deep nesting.
- **Tooling** for the app is Dart in `scripts/`; agent and CI tooling under `scripts/agents/`, `scripts/github/`, and `scripts/secrets/` is Python.

## Tests

- Unit tests for models, services, and controllers; widget tests for reusable components (`flutter_test`); integration tests for end-to-end flows (`integration_test`) against the Firebase emulators.
- Prefer fakes and stubs; use `mocktail`/`mockito` only for complex external dependencies. Widget and helper tests pass fakes through constructors; view tests swap dependencies with `await getIt.reset()` in setUp and tearDown, then `registerSingleton`/`registerLazySingleton` the fakes (`unregister` to swap one); no scopes.
- Test-first work follows `tdd`.
- `./foodsavr check rules` covers Firestore rules.
