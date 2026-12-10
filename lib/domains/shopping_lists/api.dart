/// The shopping-lists domain's public boundary (ADR 0013, #712).
///
/// The domain owns the owner's active shopping-list entries and the
/// check-off and buying workflow. Buying hands stock to `inventory` through
/// an [AddStockCommand] named by an [OperationId] — the command, not this
/// domain, moves stock — and every entry embeds its [ProductSnapshot], so
/// an entry stays readable and operable after its product leaves the
/// catalogue (#712 AC 2).
library;

import '../../contracts/ids.dart';
import '../../contracts/product_snapshot.dart';
import '../../contracts/stock_command.dart';
import '../../contracts/stock_outcome.dart';

/// One entry on one of the owner's shopping lists.
///
/// A free-text entry ([ShoppingListsApi.addFreeTextEntry]) has no catalogue
/// provenance: its [product] is synthetic, carrying the typed name and an
/// id derived from the entry itself, and its [legacyTextItemId] names the
/// legacy free-text item it was migrated from (#712).
final class ShoppingListEntry {
  const ShoppingListEntry({
    required this.id,
    required this.ownerId,
    required this.listId,
    required this.product,
    required this.quantity,
    required this.checked,
    this.notes,
    this.pendingOperationId,
    this.boughtAt,
    this.legacyProductId,
    this.legacyTextItemId,
    this.createdAt,
    this.updatedAt,
  });

  /// The entry's own identity, unique within the owner's lists.
  final ListEntryId id;
  final OwnerId ownerId;

  /// The list the entry belongs to.
  final String listId;

  /// The product facts the entry embeds; for a free-text entry these are
  /// synthetic. Never re-read.
  final ProductSnapshot product;

  /// How many units to buy; at least one.
  final int quantity;

  /// Whether the entry was bought and already handed to `inventory`.
  final bool checked;
  final String? notes;

  /// The operation the pending or completed buy runs under, once one was
  /// chosen (D8): persisted before the stock command is applied, so a
  /// retry after a crash reuses it and creates exactly one inventory
  /// entry (#712).
  final OperationId? pendingOperationId;

  /// When the entry was bought, once it was.
  final DateTime? boughtAt;

  /// The legacy `products` document the entry references, when it was
  /// migrated (#712).
  final String? legacyProductId;

  /// The legacy free-text item the entry was migrated from (#712).
  final String? legacyTextItemId;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  @override
  bool operator ==(Object other) =>
      other is ShoppingListEntry &&
      other.id == id &&
      other.ownerId == ownerId &&
      other.listId == listId &&
      other.product == product &&
      other.quantity == quantity &&
      other.checked == checked &&
      other.notes == notes &&
      other.pendingOperationId == pendingOperationId &&
      other.boughtAt?.toUtc() == boughtAt?.toUtc() &&
      other.legacyProductId == legacyProductId &&
      other.legacyTextItemId == legacyTextItemId;

  @override
  int get hashCode => Object.hash(
    runtimeType,
    id,
    ownerId,
    listId,
    product,
    quantity,
    checked,
    notes,
    pendingOperationId,
    boughtAt?.toUtc(),
    legacyProductId,
    legacyTextItemId,
  );

  @override
  String toString() =>
      'ShoppingListEntry($id, list: $listId, $product, $quantity, '
      'checked: $checked)';
}

/// What buying one entry produced.
final class BuyEntryOutcome {
  const BuyEntryOutcome({
    required this.entry,
    required this.stockOutcome,
    required this.duplicate,
  });

  /// The entry after the buy; checked, once the buy succeeded.
  final ShoppingListEntry entry;

  /// What the inventory domain answered to the stock command.
  final StockOutcome stockOutcome;

  /// True when the buy's operation had already been applied: nothing
  /// changed, no second inventory entry exists, and no event fired.
  final bool duplicate;

  @override
  String toString() =>
      'BuyEntryOutcome($entry, duplicate: $duplicate, '
      '${stockOutcome.operationId})';
}

/// Reads and writes the owner's shopping-list entries.
abstract class ShoppingListsApi {
  /// The owner's entries, every list or only [listId]'s.
  Future<List<ShoppingListEntry>> listEntries(
    OwnerId ownerId, {
    String? listId,
  });

  /// The owner's entry [entryId], or null when no such entry exists.
  Future<ShoppingListEntry?> getEntry(OwnerId ownerId, ListEntryId entryId);

  /// Adds a product-backed entry to [listId].
  Future<ShoppingListEntry> addEntry(
    OwnerId ownerId, {
    required String listId,
    required ProductSnapshot product,
    int quantity = 1,
    String? notes,
  });

  /// Adds a free-text entry to [listId]: a typed name with no catalogue
  /// provenance (#712).
  Future<ShoppingListEntry> addFreeTextEntry(
    OwnerId ownerId, {
    required String listId,
    required String name,
    int quantity = 1,
    String? notes,
  });

  /// Stores [entry] as it is; its id, owner, and list never move.
  Future<ShoppingListEntry> updateEntry(ShoppingListEntry entry);

  /// Removes the entry [entryId] from its list.
  Future<void> removeEntry(OwnerId ownerId, ListEntryId entryId);

  /// Marks the entry [entryId] bought and hands its units to `inventory`.
  ///
  /// The buy runs under [operationId], or the entry's persisted
  /// [ShoppingListEntry.pendingOperationId], or the deterministic
  /// `buy:<entryId>`, so marking the same entry bought again reports
  /// [BuyEntryOutcome.duplicate] and creates no second inventory entry
  /// (#712).
  Future<BuyEntryOutcome> markBought(
    OwnerId ownerId,
    ListEntryId entryId, {
    OperationId? operationId,
  });

  /// Undoes the entry's buy: the stock effect is reverted and the entry
  /// returns to its list unchecked. A later buy starts a fresh operation.
  Future<RevertOutcome> revertBuy(OwnerId ownerId, ListEntryId entryId);
}
