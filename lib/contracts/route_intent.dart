/// Typed navigation intents.
///
/// A screen hands a `RouteIntent` to the composition shell instead of pushing
/// a route itself. The shell maps each intent to a route, so no screen knows
/// another screen's route and a domain owns no navigation code.
library;

import 'ids.dart';

sealed class RouteIntent {
  const RouteIntent();

  @override
  String toString() => runtimeType.toString();
}

/// Opens the owner's current stock.
final class InventoryIntent extends RouteIntent {
  const InventoryIntent();
}

/// Opens the stock that expires soon.
final class ExpiringSoonIntent extends RouteIntent {
  const ExpiringSoonIntent();
}

/// Opens the stock that has expired.
final class ExpiredItemsIntent extends RouteIntent {
  const ExpiredItemsIntent();
}

/// Opens one inventory entry.
final class InventoryEntryIntent extends RouteIntent {
  const InventoryEntryIntent(this.entryId);

  final InventoryEntryId entryId;

  @override
  bool operator ==(Object other) =>
      other is InventoryEntryIntent && other.entryId == entryId;

  @override
  int get hashCode => Object.hash(runtimeType, entryId);

  @override
  String toString() => 'InventoryEntryIntent($entryId)';
}

/// Starts adding a product to the inventory.
final class AddProductIntent extends RouteIntent {
  const AddProductIntent();
}

/// Opens the owner's shopping lists.
final class ShoppingListsIntent extends RouteIntent {
  const ShoppingListsIntent();
}

/// Opens one shopping list.
final class ShoppingListIntent extends RouteIntent {
  const ShoppingListIntent(this.listId);

  final String listId;

  @override
  bool operator ==(Object other) =>
      other is ShoppingListIntent && other.listId == listId;

  @override
  int get hashCode => Object.hash(runtimeType, listId);

  @override
  String toString() => 'ShoppingListIntent($listId)';
}

/// Starts scanning: a barcode or a receipt.
final class ScanIntent extends RouteIntent {
  const ScanIntent();
}

/// Opens the review of items that came in and are not yet accepted.
final class ReviewIntakeIntent extends RouteIntent {
  const ReviewIntakeIntent();
}

/// Opens the activity feed.
final class ActivityIntent extends RouteIntent {
  const ActivityIntent();
}

/// Opens the waste and spend insights.
final class InsightsIntent extends RouteIntent {
  const InsightsIntent();
}

/// Opens the settings.
final class SettingsIntent extends RouteIntent {
  const SettingsIntent();
}
