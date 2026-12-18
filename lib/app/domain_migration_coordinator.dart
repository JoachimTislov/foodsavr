/// The sign-in coordinator of the #712 and #866 legacy migrations
/// (ADR 0013, D14).
///
/// Existing development and alpha accounts still carry the legacy
/// `products`-and-`collections` data model; the inventory and
/// shopping-lists domains each own an idempotent client migration to
/// independent entries (`migrateLegacyOwner`). After #866 the catalog
/// domain also moves `owners/{ownerId}/catalogue` → `catalog` and rewrites
/// `catalogueId` → `catalogId`. This coordinator runs those migrations once
/// per signed-in owner and remembers that it did in the owner-scoped local
/// store, so a repeat sign-in is an O(1) no-op and a failure retries on the
/// next sign-in.
library;

import 'dart:async';

import 'package:injectable/injectable.dart';
import 'package:logger/logger.dart';

import '../contracts/ids.dart';
import '../domains/catalog/api.dart';
import '../domains/inventory/api.dart';
import '../domains/shopping_lists/api.dart';
import '../injection.dart';
import '../platform/storage/domain_migration_markers.dart';
import '../platform/storage/local_key_value_store.dart';

/// Runs the legacy migrations once per signed-in owner (#712, #866).
class DomainMigrationCoordinator {
  /// Marker for the #712 inventory/shopping entry migrations.
  static const String markerKey = DomainMigrationMarkers.entries;

  /// Marker for the #866 catalogue→catalog path and field rewrite.
  static const String catalogPathMarkerKey = DomainMigrationMarkers.catalogPath;

  DomainMigrationCoordinator({
    required LocalKeyValueStore keyValueStore,
    required Logger logger,
    InventoryApi Function()? inventoryResolver,
    ShoppingListsApi Function()? shoppingResolver,
    CatalogApi Function()? catalogResolver,
  }) : _keyValueStore = keyValueStore,
       _logger = logger,
       _inventoryResolver = inventoryResolver,
       _shoppingResolver = shoppingResolver,
       _catalogResolver = catalogResolver;

  final LocalKeyValueStore _keyValueStore;
  final Logger _logger;

  /// The domain APIs resolve lazily, so building the coordinator — and with
  /// it every test that resolves the DI graph — never opens Firestore or
  /// instantiates the domain plugins; that happens only once a migration
  /// actually runs (D7).
  final InventoryApi Function()? _inventoryResolver;
  final ShoppingListsApi Function()? _shoppingResolver;
  final CatalogApi Function()? _catalogResolver;

  /// The migrations in flight, keyed by owner id, so concurrent calls for
  /// one owner share a single run.
  final Map<String, Future<void>> _inFlight = {};

  /// Migrates legacy models of [ownerId], once per marker.
  ///
  /// Markers in the owner-scoped store make later calls for the same owner
  /// a no-op. A run that fails writes no marker, so the next sign-in tries
  /// again — the migrations are idempotent, so a partial earlier run costs
  /// nothing. Errors are logged by runtime type only, never with the owner's
  /// id or the error's content.
  Future<void> migrateFor(OwnerId ownerId) {
    final inFlight = _inFlight[ownerId.value];
    if (inFlight != null) return inFlight;
    final run = _runFor(ownerId).whenComplete(() {
      _inFlight.remove(ownerId.value);
    });
    _inFlight[ownerId.value] = run;
    return run;
  }

  Future<void> _runFor(OwnerId ownerId) async {
    final scope = _keyValueStore.scopeForOwner(
      DomainMigrationMarkers.ownerScope,
      ownerId,
    );
    await _runEntriesMigration(scope, ownerId);
    await _runCatalogPathMigration(scope, ownerId);
  }

  Future<void> _runEntriesMigration(
    ScopedKeyValueStore scope,
    OwnerId ownerId,
  ) async {
    if (await scope.getBool(markerKey) == true) return;

    var complete = true;
    final inventory = _resolve(_inventoryResolver, 'inventory');
    if (inventory != null) {
      complete &= await _migrate(inventory.migrateLegacyOwner, ownerId);
    }
    final shopping = _resolve(_shoppingResolver, 'shopping_lists');
    if (shopping != null) {
      complete &= await _migrate(shopping.migrateLegacyOwner, ownerId);
    }

    if (complete) {
      await scope.setBool(markerKey, true);
    }
  }

  Future<void> _runCatalogPathMigration(
    ScopedKeyValueStore scope,
    OwnerId ownerId,
  ) async {
    if (await scope.getBool(catalogPathMarkerKey) == true) return;

    // No catalog in this graph: nothing to migrate; mark done so we do not
    // re-enter on every sign-in.
    if (_catalogResolver == null) {
      await scope.setBool(catalogPathMarkerKey, true);
      return;
    }

    final catalog = _resolve(_catalogResolver, 'catalog');
    if (catalog == null) return;
    final complete = await _migrate(
      catalog.migrateLegacyCollectionPath,
      ownerId,
    );
    if (complete) {
      await scope.setBool(catalogPathMarkerKey, true);
    }
  }

  /// Resolves [resolver], reporting a missing registration without the
  /// owner's identity: an unregistered domain simply does not migrate.
  T? _resolve<T>(T Function()? resolver, String domain) {
    if (resolver == null) return null;
    try {
      return resolver();
    } on Object catch (error) {
      _logger.w('$domain legacy migration skipped: ${error.runtimeType}');
      return null;
    }
  }

  /// Runs one migration, answering whether it completed; a failure is
  /// logged by its runtime type only and retried on the next sign-in.
  Future<bool> _migrate(
    Future<int> Function(OwnerId) migrate,
    OwnerId owner,
  ) async {
    try {
      await migrate(owner);
      return true;
    } on Object catch (error) {
      _logger.w('Legacy migration did not finish: ${error.runtimeType}');
      return false;
    }
  }
}

/// Binds the coordinator into the DI graph with lazy domain resolvers, so
/// the graph stays resolvable without a Firebase app (D7).
@module
abstract class DomainMigrationModule {
  @lazySingleton
  DomainMigrationCoordinator domainMigrationCoordinator(
    LocalKeyValueStore keyValueStore,
    Logger logger,
  ) => DomainMigrationCoordinator(
    keyValueStore: keyValueStore,
    logger: logger,
    inventoryResolver: () => getIt<InventoryApi>(),
    shoppingResolver: () => getIt<ShoppingListsApi>(),
    catalogResolver: () => getIt<CatalogApi>(),
  );
}
