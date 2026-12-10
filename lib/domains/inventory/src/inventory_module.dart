import 'package:injectable/injectable.dart';

import '../api.dart';

/// Exposes the singleton [InventoryApi] under its [InventoryEntryApi] surface
/// so domains that read or mutate individual entries resolve cleanly via DI.
@module
abstract class InventoryDomainModule {
  @lazySingleton
  InventoryEntryApi inventoryEntryApi(InventoryApi api) =>
      api as InventoryEntryApi;
}
