# FoodSavr Codebase Index

> Historical map. Start with the [source-of-truth index](specs/INDEX.md); where this file differs, `specs/` wins.

This document maps the core files and folders of the codebase. Use it as a directory guide after you have read `specs/`.

## Layers Summary
- **Domains (`lib/domains/`)**: `intake`, `catalog`, `inventory`, `shopping_lists`, `history`, `suggestions`, and `insights`.
- **Contracts (`lib/contracts/`)**: Pure-Dart IDs, snapshots, commands, outcomes, events, and route intents.
- **Platform (`lib/platform/`)**: Authentication, owner resolution, feature modules, event bus, storage, export, and erasure.
- **Design system (`lib/ui/`)**: Material 3 configuration, theme, and adaptive layout.
- **Composition shell (`lib/app/`)**: Router, dashboard, navigation, and settings.
- **Shared core (`packages/core/`)**: Pure-Dart LineItem, matching, and shelf-life algorithms.
- Legacy screens, widgets, services, and models still live in `lib/views/`, `lib/widgets/`, `lib/services/`, and `lib/models/`.

## Core Entities & Structure

The legacy core trio below still exists; the full data model lives in `lib/models/` (14 models, e.g. `stocked_product`, `inventory_command`, `activity_entry`, `receipt_record`, `user_preferences_model`) and the domain layer in `lib/domains/`. The legacy product model is catalog identity only — quantity and expiry live on inventory entries (see `specs/status.md`).

| Feature | Model | Interface | Implementation |
| :--- | :--- | :--- | :--- |
| Auth | N/A | `i_auth_service` | `auth_service` |
| Product (catalog identity) | `product_model` | `i_product_repository` | `product_repository` |
| Collection | `collection_model` | `i_collection_repository` | `collection_repository` |

**Firestore Collections**: owner-scoped data lives under `owners/{ownerId}/` — `inventory` (with quantity and expiry), `shopping`, `history`, `pending`. The legacy `products` collection is catalog identity only (see `specs/status.md`).

## Directory Tree

```text
/
├── lib/                      # Application Source Code
│   ├── app/                  # App-level shell and bootstrap widgets
│   ├── constants/            # Configuration, layout tokens, enums
│   ├── contracts/            # Pure Dart contracts (no Flutter imports)
│   ├── controllers/          # Feature controllers (state orchestration)
│   ├── di/                   # Dependency injection third-party modules
│   ├── domains/              # Seven business domains (intake, catalog, inventory, shopping_lists, history, suggestions, insights)
│   ├── features/             # Feature packages (views, widgets, services per feature)
│   ├── interfaces/           # Base contracts and APIs
│   ├── mock_data/            # Static instances of models for testing
│   ├── models/               # Domain data structures
│   ├── platform/             # Platform channels and device integrations
│   ├── repositories/         # Data layer implementations (Firestore)
│   ├── routes/               # Route helpers and deep links
│   ├── services/             # Business logic layer
│   ├── ui/                   # Shared design-system UI
│   ├── utils/                # Utility classes, helpers, theme config
│   ├── validation/           # Validation rules
│   ├── views/                # Full-screen routed widgets
│   ├── widgets/              # Reusable UI components
│   ├── injection.dart        # GetIt configuration script
│   ├── main.dart             # Application entry point
│   └── service_locator.dart  # Dependency injection registry
├── packages/                 # Local packages (core shared models/logic)
├── test/                     # Unit, Widget, and Domain Tests
│   ├── contracts/            # Pure Dart contract tests
│   ├── controllers/          # Controller tests
│   ├── domains/              # Domain logic tests
│   ├── features/             # Feature-level tests
│   ├── models/               # Domain model unit tests
│   ├── repositories/         # Data layer tests
│   ├── services/             # Business logic unit tests
│   ├── utils/                # Utility unit tests
│   ├── validation/           # Validation rule tests
│   ├── views/                # Widget tests for UI screens
│   ├── widgets/              # Reusable component tests
│   ├── e2e/                  # Emulator-backed end-to-end tests
│   └── fixtures/             # Test fixtures
├── integration_test/         # End-to-End Tests running on emulators
└── specs/                    # Source-of-truth specs (see specs/INDEX.md)
```

## Context Guide

Read the specific files and folders below to gather the appropriate context for your task.

### App Configuration & State
* **`lib/main.dart`**: Read this for application initialization, global error handling, and provider setups.
* **`lib/router.dart`**: Read this for GoRouter route definitions, path parameters, and authentication redirects.
* **`lib/service_locator.dart`**: Read this to understand how services, repositories, and third-party classes are injected.

### Data & Domain Rules
* **`lib/models/`**: Read these files to understand data structures (`product_model.dart`, `collection_model.dart`), their JSON serialization, and computed domain properties.
* **`lib/interfaces/`**: Read these abstract classes for the API definitions of repositories and services (e.g., `i_product_repository.dart`).
* **`lib/repositories/`**: Read these for the Firestore database interactions, document mapping, and query logic.

### Business Logic
* **`lib/services/`**: Read these for the core business logic, validation, domain rules, and orchestrations (e.g., `auth_service.dart`, `product_service.dart`, `barcode_scanner_service.dart`).
* **`test/services/`**: Read the corresponding test files to understand the expected behavior and edge cases of the business logic.

### User Interface (UI)
* **`lib/views/`**: Read these to understand full-screen layout, high-level screen interactions, and page structure.
* **`lib/widgets/`**: Read these files (organized by feature like `auth/`, `product/`) to understand specific, reusable UI components, local state, and design token usage.
* **`lib/utils/app_theme.dart`**: Read this for application-wide theme, colors, typography, and visual rules.
* **`lib/constants/`**: Read these for predefined categories, spacing tokens, and shared constants.

### Testing & Validation
* **`test/views/`**: Read these widget tests to understand how UI interactions are verified.
* **`integration_test/`**: Read E2E tests (`auth_test.dart`) to understand full user-journey flows and emulator interactions.

## Implementation Pattern (New Features)

When adding new features, follow this file creation and implementation sequence:

1. **Model**: `lib/models/` (JSON logic + computed properties).
2. **Interface**: `lib/interfaces/i_your_repository.dart`.
3. **Repository**: `lib/repositories/your_repository.dart` (Firestore impl).
4. **Service**: `lib/services/your_service.dart` (DI via constructor).
5. **DI**: Register the service/repository in `lib/service_locator.dart`.
6. **UI**: `lib/views/` & `lib/widgets/` (inject service via `getIt`).
7. **Test**: Create corresponding tests in `test/` using Firebase emulators.
