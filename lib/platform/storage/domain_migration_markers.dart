import '../../contracts/ids.dart';
import 'local_key_value_store.dart';

/// Owner-scoped local keys used by the sign-in migrations.
abstract final class DomainMigrationMarkers {
  static const String ownerScope = 'app';
  static const String entries = 'domain_migration:v1';
  static const String catalogPath = 'domain_migration:catalog_path_v1';
}

/// Clears the catalog-path marker after a lagging-rules write recreated a
/// legacy `catalogue` document or `catalogueId` field, so a later sign-in
/// migrates it once the canonical rules are deployed.
Future<void> clearCatalogPathMarker(
  LocalKeyValueStore? store,
  OwnerId ownerId,
) async {
  if (store == null) return;
  try {
    await store
        .scopeForOwner(DomainMigrationMarkers.ownerScope, ownerId)
        .setBool(DomainMigrationMarkers.catalogPath, false);
  } on Object {
    // A failed local clear only postpones the idempotent cleanup.
  }
}
