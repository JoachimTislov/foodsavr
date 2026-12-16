/// The inventory domain's public boundary (ADR 0013, #771, #712).
///
/// Everything behind this interface is the domain's own: the caller names a
/// change with a [StockCommand] and learns its result through
/// [StockOutcome] and [RevertOutcome], without knowing where or how the
/// stock is kept. A backend swap inside `src/` changes neither a contract
/// nor a caller.
///
/// Since #712 the domain keeps one independent [InventoryEntry] per owned
/// batch: several entries of the same product (for example, with different
/// expiry dates) coexist, and a change to one entry never touches another.
/// The entry-scoped operations live on [InventoryEntryApi]: an adapter that
/// only forwards stock commands — such as `intake`'s test double — keeps
/// implementing [InventoryApi] alone and compiling unchanged, while every
/// real inventory adapter (the Firestore one and the shared fake)
/// implements both interfaces on the same object.
library;

import '../../contracts/ids.dart';
import '../../contracts/product_snapshot.dart';
import '../../contracts/src/list_equality.dart';
import '../../contracts/stock_command.dart';
import '../../contracts/stock_outcome.dart';

/// The civil day of [date] as UTC midnight.
///
/// An expiry is a calendar day. [DateTime.toUtc] on a local midnight lands
/// on the previous day in time zones ahead of UTC, so storage keeps the
/// year, month and day of [date] itself.
DateTime utcCalendarDay(DateTime date) =>
    DateTime.utc(date.year, date.month, date.day);

/// One owned batch of one product: quantity, expiry, and its own identity.
///
/// An entry embeds the [ProductSnapshot] it was created with, so it stays
/// readable and operable after the product leaves the catalogue (#712 AC 2).
/// The same product can have several entries, each with a distinct
/// [InventoryEntryId] (#712 AC 1).
final class InventoryEntry {
  const InventoryEntry({
    required this.id,
    required this.ownerId,
    required this.product,
    required this.quantity,
    this.expiryDate,
    this.estimated = false,
    this.estimatedFromHistory,
    this.registeredAt,
    this.locationId,
    this.notes,
    this.tags = const [],
    this.legacyProductId,
    this.createdAt,
    this.updatedAt,
  });

  /// The entry's own identity, unique within the owner's inventory.
  final InventoryEntryId id;
  final OwnerId ownerId;

  /// The product facts the entry was created with; never re-read.
  final ProductSnapshot product;

  /// How many units the entry holds; never negative.
  final int quantity;

  /// When this batch expires, when it is dated.
  final DateTime? expiryDate;

  /// True when [expiryDate] was estimated rather than read from the pack.
  /// A document written before the field exists reads as false.
  final bool estimated;

  /// Set when [estimated] came from the owner's earlier confirmed shelf
  /// life rather than a typical value. Null when [estimated] is false.
  final bool? estimatedFromHistory;

  /// When this batch was registered: the scan or entry time a confirmed
  /// expiry samples the owner's observed shelf life from. Older documents
  /// omit it.
  final DateTime? registeredAt;

  /// Where the entry is kept, for example a storage location id.
  final String? locationId;
  final String? notes;
  final List<String> tags;

  /// The legacy `products` document this entry was migrated from (#712):
  /// the id outlives the document.
  final String? legacyProductId;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  @override
  bool operator ==(Object other) =>
      other is InventoryEntry &&
      other.id == id &&
      other.ownerId == ownerId &&
      other.product == product &&
      other.quantity == quantity &&
      other.expiryDate == expiryDate &&
      other.estimated == estimated &&
      other.estimatedFromHistory == estimatedFromHistory &&
      other.registeredAt?.toUtc() == registeredAt?.toUtc() &&
      other.locationId == locationId &&
      other.notes == notes &&
      other.legacyProductId == legacyProductId &&
      sameList(other.tags, tags);

  @override
  int get hashCode => Object.hash(
    runtimeType,
    id,
    ownerId,
    product,
    quantity,
    expiryDate,
    estimated,
    estimatedFromHistory,
    registeredAt?.toUtc(),
    locationId,
    notes,
    legacyProductId,
  );

  @override
  String toString() =>
      'InventoryEntry($id, $product, $quantity, expiry: $expiryDate)';
}

/// Applies and reverts stock effects for an owner.
abstract class InventoryApi {
  /// Applies [command] under its [StockCommand.operationId].
  ///
  /// Applying the same `operationId` twice is a no-op the second time: the
  /// outcome reports `duplicate: true` and the state that operation left
  /// behind, and stock is not mutated again. A revert of the effect is also
  /// a later [revertEffect] call away.
  Future<StockOutcome> applyStock(StockCommand command);

  /// Reverts the effect [operationId] applied for [ownerId], once.
  ///
  /// A partially consumed effect is reverted as far as it can be: only the
  /// remaining units are removed, stock never goes negative, and the outcome
  /// reports the unrestorable units in [RevertOutcome.shortfall] (D6).
  /// Reverting a missing or already-reverted operation reports
  /// `reverted: false` and changes nothing.
  Future<RevertOutcome> revertEffect(OwnerId ownerId, OperationId operationId);

  /// Migrates the owner's legacy personal products to independent entries
  /// (#712, D14) and returns how many entries the run wrote.
  ///
  /// The migration is idempotent — deterministic entry ids make a second run
  /// write nothing — so a caller may run it at every sign-in. Unlike the
  /// entry operations above, this belongs to the domain's own boundary: a
  /// data-owning adapter migrates, while a command-forwarding double keeps
  /// the shape with `0`.
  Future<int> migrateLegacyOwner(OwnerId ownerId);
}

/// The entry-scoped operations of the inventory domain (#712).
///
/// An implementation of [InventoryApi] that owns the stock itself — the
/// Firestore adapter and the shared fake — implements this beside it on the
/// same object, so a caller that holds one object can do both. The members
/// live here and not on [InventoryApi] because Dart's `implements` is
/// nominal: extending [InventoryApi] would force every existing
/// implementer, including command-forwarding doubles owned by other
/// domains, to grow entry methods it has no use for.
abstract class InventoryEntryApi {
  /// Every entry the owner holds, name first.
  Future<List<InventoryEntry>> listEntries(OwnerId ownerId);

  /// The owner's entry [entryId], or null when no such entry exists.
  Future<InventoryEntry?> getEntry(OwnerId ownerId, InventoryEntryId entryId);

  /// Adds one new independent entry under [operationId] (#712).
  ///
  /// The [operationId] makes the add idempotent: calling again with the same
  /// id reports the entry the first call created and writes nothing. An
  /// entry of the same product may already exist; the new entry coexists
  /// with it (#712 AC 1). [estimated] marks [expiryDate] as an estimate,
  /// [estimatedFromHistory] records that the estimate came from the owner's
  /// earlier confirmed shelf life, and [registeredAt] keeps when the batch
  /// was registered.
  Future<InventoryEntry> addEntry(
    OwnerId ownerId, {
    required ProductSnapshot product,
    required int quantity,
    required OperationId operationId,
    DateTime? expiryDate,
    bool estimated = false,
    bool? estimatedFromHistory,
    DateTime? registeredAt,
    String? locationId,
    String? notes,
    List<String> tags = const [],
  });

  /// Consumes up to [quantity] units of the one entry [entryId].
  ///
  /// Only that entry changes: every other entry of the same product keeps
  /// its units (#712 AC 1).
  Future<StockOutcome> consumeEntry(
    OwnerId ownerId,
    InventoryEntryId entryId, {
    required int quantity,
    required OperationId operationId,
  });

  /// Discards up to [quantity] units of the one entry [entryId].
  Future<StockOutcome> discardEntry(
    OwnerId ownerId,
    InventoryEntryId entryId, {
    required int quantity,
    required OperationId operationId,
  });

  /// Deletes the entry [entryId] outright; its units stop counting.
  Future<void> deleteEntry(OwnerId ownerId, InventoryEntryId entryId);

  /// Restores a previously deleted [entry] with its exact identity, quantity
  /// (including zero), expiry metadata, and location without publishing a new
  /// stock-added event.
  Future<InventoryEntry> restoreEntry(InventoryEntry entry);

  /// Sets the one entry's expiry state: its date, whether the date is an
  /// estimate, and — optionally — when the batch was registered.
  ///
  /// Confirming an estimate passes the confirmed [expiryDate] with
  /// [estimated] false and [estimatedFromHistory] null, keeping the stored
  /// [registeredAt]; a date the pack prints replaces an estimate the same
  /// way. Passing `null` as [expiryDate] clears the date and makes the batch
  /// undated. A [registeredAt] that is absent keeps the stored one. Only
  /// this entry changes: every other entry of the same product keeps its
  /// own expiry state (#712 AC 1).
  Future<InventoryEntry> setEntryExpiry(
    OwnerId ownerId,
    InventoryEntryId entryId, {
    required DateTime? expiryDate,
    required bool estimated,
    bool? estimatedFromHistory,
    DateTime? registeredAt,
  });

  /// Moves the entry to [locationId], or out of every location when null.
  /// Only this entry changes.
  Future<InventoryEntry> moveEntry(
    OwnerId ownerId,
    InventoryEntryId entryId, {
    required String? locationId,
  });
}
