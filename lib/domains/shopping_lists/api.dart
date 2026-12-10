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
import '../../contracts/src/list_equality.dart';
import '../../contracts/stock_command.dart';
import '../../contracts/stock_line.dart';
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

/// One buy queued in the paused-inventory outbox (D8, ADR 0013).
///
/// While `inventory` is paused, a checked-off entry does not hand its units
/// over yet: the buy waits at `owners/{ownerId}/pending/{operationId}` as one
/// create-only operation and applies once when inventory resumes — or is
/// cancelled by unchecking the entry before that.
final class PendingBuyOperation {
  const PendingBuyOperation({
    required this.operationId,
    required this.ownerId,
    required this.listEntryId,
    required this.lines,
    this.createdAt,
  });

  /// The operation the queued buy runs under; the same id applies the stock
  /// exactly once when inventory resumes.
  final OperationId operationId;
  final OwnerId ownerId;

  /// The checked-off shopping entry the queued buy belongs to.
  final ListEntryId listEntryId;

  /// The products and quantities the buy will add.
  final List<StockLine> lines;

  /// When the operation was queued, when known.
  final DateTime? createdAt;

  @override
  bool operator ==(Object other) =>
      other is PendingBuyOperation &&
      other.operationId == operationId &&
      other.ownerId == ownerId &&
      other.listEntryId == listEntryId &&
      other.createdAt?.toUtc() == createdAt?.toUtc() &&
      sameList(other.lines, lines);

  @override
  int get hashCode => Object.hash(
    runtimeType,
    operationId,
    ownerId,
    listEntryId,
    createdAt?.toUtc(),
  );

  @override
  String toString() =>
      'PendingBuyOperation($operationId, $ownerId, $listEntryId, $lines)';
}

/// What buying one entry produced.
final class BuyEntryOutcome {
  const BuyEntryOutcome({
    required this.entry,
    required this.stockOutcome,
    required this.duplicate,
    this.queued = false,
  });

  /// The entry after the buy; checked, once the buy succeeded or was queued.
  final ShoppingListEntry entry;

  /// What the inventory domain answered to the stock command. Null when the
  /// buy was queued instead ([queued]): inventory was paused and answered
  /// nothing yet.
  final StockOutcome? stockOutcome;

  /// True when the buy's operation had already been applied: nothing
  /// changed, no second inventory entry exists, and no event fired.
  final bool duplicate;

  /// True when the buy was queued in the paused-inventory outbox instead of
  /// being applied: it applies once inventory resumes, or is cancelled by
  /// unchecking the entry before that (D8).
  final bool queued;

  @override
  String toString() =>
      'BuyEntryOutcome($entry, duplicate: $duplicate, queued: $queued, '
      '${stockOutcome?.operationId})';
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
  ///
  /// A buy that is still queued in the paused-inventory outbox is cancelled
  /// instead: its pending operation is deleted and no stock effect is
  /// reverted, because none was applied yet.
  Future<RevertOutcome> revertBuy(OwnerId ownerId, ListEntryId entryId);

  /// Migrates the owner's legacy shopping lists to independent entries
  /// (#712, D14) and returns how many entries the run wrote.
  ///
  /// The migration is idempotent — deterministic entry ids make a second
  /// run write nothing — so a caller may run it at every sign-in.
  Future<int> migrateLegacyOwner(OwnerId ownerId);
}

/// The paused-inventory outbox of `owners/{ownerId}/pending` (D8, ADR 0013).
///
/// This lives beside [ShoppingListsApi] and not inside it because Dart's
/// `implements` is nominal, exactly as [InventoryEntryApi] sits beside the
/// inventory's command API: an adapter that owns the outbox — the Firestore
/// one and the shared fake — implements both interfaces on the same object,
/// while a caller that holds one object can do both.
abstract class PendingOutboxApi {
  /// The owner's queued buys, oldest first.
  Future<List<PendingBuyOperation>> listPending(OwnerId ownerId);

  /// Applies each queued buy once through `InventoryApi.applyStock`, deletes
  /// its pending document after it applied (a duplicate applies nothing but
  /// is still consumed), and publishes `ItemBought` for each newly applied
  /// operation.
  ///
  /// Stops cleanly without throwing while `inventory` is still paused, and
  /// returns the number of operations replayed so far.
  Future<int> replayPending(OwnerId ownerId);
}
