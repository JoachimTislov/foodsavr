/// The DI binding of the shopping-lists domain's outbox interface (D8).
///
/// One adapter, two nominal interfaces: the object registered as
/// [ShoppingListsApi] also implements [PendingOutboxApi], so the offline
/// replay and future callers resolve the same instance under the interface
/// they need, exactly as the inventory's `InventoryEntryApi` sits beside its
/// command API.
library;

import 'package:injectable/injectable.dart';

import '../api.dart';

@module
abstract class PendingOutboxModule {
  @lazySingleton
  PendingOutboxApi pendingOutboxApi(ShoppingListsApi api) =>
      api as PendingOutboxApi;
}
