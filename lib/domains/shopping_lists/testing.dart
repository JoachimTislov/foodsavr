/// A shared in-memory [ShoppingListsApi] for the tests of other domains.
///
/// It mirrors the Firestore adapter's semantics exactly: deterministic buy
/// operation ids persisted before the stock command runs, exactly one
/// inventory entry per bought item, `duplicate: true` on a retry, a fresh
/// operation after a reverted buy, and the same [DomainEvent]s published to
/// the same optional bus.
library;

import 'package:clock/clock.dart';

import '../../contracts/domain_event.dart';
import '../../contracts/ids.dart';
import '../../contracts/product_snapshot.dart';
import '../../contracts/stock_command.dart';
import '../../contracts/stock_line.dart';
import '../../contracts/stock_outcome.dart';
import '../../platform/events/domain_event_bus.dart';
import '../inventory/api.dart';
import 'api.dart';

/// A [ShoppingListsApi] that keeps entries in memory and records every
/// buy and event.
class FakeShoppingListsApi implements ShoppingListsApi {
  FakeShoppingListsApi({InventoryApi? inventory, DomainEventBus? eventBus})
    : _inventory = inventory,
      _bus = eventBus;

  final InventoryApi? _inventory;
  final DomainEventBus? _bus;

  final Map<String, _FakeShoppingEntry> _entries = {};
  var _nextEntryId = 0;

  /// Every event this fake published, in order, bus or not.
  final List<DomainEvent> publishedEvents = [];

  /// The free-text prefix, mirroring the Firestore adapter's synthetic
  /// product ids.
  static const String freeTextPrefix = 'text:';

  @override
  Future<List<ShoppingListEntry>> listEntries(
    OwnerId ownerId, {
    String? listId,
  }) async {
    final entries =
        [
          for (final entry
              in _entries.values
                  .where((e) => e.ownerId == ownerId)
                  .where((e) => listId == null || e.listId == listId))
            entry.asShoppingListEntry(),
        ]..sort((a, b) {
          final byList = a.listId.compareTo(b.listId);
          final byName = a.product.name.compareTo(b.product.name);
          return byList != 0
              ? byList
              : (byName != 0 ? byName : a.id.value.compareTo(b.id.value));
        });
    return entries;
  }

  @override
  Future<ShoppingListEntry?> getEntry(
    OwnerId ownerId,
    ListEntryId entryId,
  ) async => _entries[entryId.value]?.asShoppingListEntry();

  @override
  Future<ShoppingListEntry> addEntry(
    OwnerId ownerId, {
    required String listId,
    required ProductSnapshot product,
    int quantity = 1,
    String? notes,
  }) async => _create(
    ownerId,
    listId: listId,
    quantity: quantity,
    notes: notes,
    product: product,
  );

  @override
  Future<ShoppingListEntry> addFreeTextEntry(
    OwnerId ownerId, {
    required String listId,
    required String name,
    int quantity = 1,
    String? notes,
  }) async => _create(
    ownerId,
    listId: listId,
    quantity: quantity,
    notes: notes,
    name: name,
  );

  @override
  Future<ShoppingListEntry> updateEntry(ShoppingListEntry entry) async {
    final stored = _entries[entry.id.value];
    if (stored == null) {
      throw StateError(
        'No shopping entry ${entry.id.value} for ${entry.ownerId.value}',
      );
    }
    stored
      ..listId = entry.listId
      ..quantity = entry.quantity
      ..checked = entry.checked
      ..notes = entry.notes
      ..pendingOperationId = entry.pendingOperationId
      ..boughtAt = entry.boughtAt
      ..updatedAt = clock.now().toUtc();
    return stored.asShoppingListEntry();
  }

  @override
  Future<void> removeEntry(OwnerId ownerId, ListEntryId entryId) async {
    _entries.remove(entryId.value);
  }

  @override
  Future<BuyEntryOutcome> markBought(
    OwnerId ownerId,
    ListEntryId entryId, {
    OperationId? operationId,
  }) async {
    final inventory = _requireInventory();
    final entry = _entries[entryId.value];
    if (entry == null || entry.ownerId != ownerId) {
      throw StateError(
        'No shopping entry ${entryId.value} for ${ownerId.value}',
      );
    }
    final operation =
        operationId ??
        entry.pendingOperationId ??
        OperationId('buy:${entryId.value}');
    final completed = entry.checked && entry.pendingOperationId == operation;
    entry.pendingOperationId = operation;
    entry.updatedAt = clock.now().toUtc();

    final StockOutcome outcome;
    try {
      outcome = await inventory.applyStock(
        AddStockCommand(
          operationId: operation,
          ownerId: ownerId,
          lines: [
            StockLine(
              product: entry.product,
              quantity: entry.quantity.toDouble(),
            ),
          ],
          occurredAt: clock.now(),
        ),
      );
    } on Object {
      await _publish(
        () => ItemBuyRejected(
          eventId: '${operation.value}:rejected',
          ownerId: ownerId,
          occurredAt: clock.now(),
          listEntryId: entryId,
          line: StockLine(
            product: entry.product,
            quantity: entry.quantity.toDouble(),
          ),
        ),
      );
      rethrow;
    }

    if (!completed || !outcome.duplicate) {
      entry.checked = true;
      entry.boughtAt = clock.now().toUtc();
      entry.updatedAt = clock.now().toUtc();
    }
    if (!outcome.duplicate) {
      await _publish(
        () => ItemBought(
          eventId: operation.value,
          ownerId: ownerId,
          occurredAt: clock.now(),
          listEntryId: entryId,
          line: StockLine(
            product: entry.product,
            quantity: entry.quantity.toDouble(),
          ),
        ),
      );
    }
    return BuyEntryOutcome(
      entry: entry.asShoppingListEntry(),
      stockOutcome: outcome,
      duplicate: outcome.duplicate,
    );
  }

  @override
  Future<RevertOutcome> revertBuy(OwnerId ownerId, ListEntryId entryId) async {
    final inventory = _requireInventory();
    final entry = _entries[entryId.value];
    if (entry == null || entry.ownerId != ownerId) {
      throw StateError(
        'No shopping entry ${entryId.value} for ${ownerId.value}',
      );
    }
    final operation =
        entry.pendingOperationId ?? OperationId('buy:${entryId.value}');
    final outcome = await inventory.revertEffect(ownerId, operation);
    if (entry.checked || outcome.reverted) {
      entry.checked = false;
      entry.boughtAt = null;
      entry.pendingOperationId = _nextOperationId(operation);
      entry.updatedAt = clock.now().toUtc();
    }
    return outcome;
  }

  ShoppingListEntry _create(
    OwnerId ownerId, {
    required String listId,
    required int quantity,
    String? notes,
    ProductSnapshot? product,
    String? name,
  }) {
    final id = 'e${_nextEntryId++}';
    final now = clock.now().toUtc();
    final entry = _FakeShoppingEntry(
      id: id,
      ownerId: ownerId,
      listId: listId,
      product:
          product ??
          ProductSnapshot(
            productId: ProductId('$freeTextPrefix$id'),
            name: name!,
          ),
      quantity: quantity < 1 ? 1 : quantity,
      notes: notes,
      createdAt: now,
      updatedAt: now,
    );
    _entries[id] = entry;
    return entry.asShoppingListEntry();
  }

  InventoryApi _requireInventory() {
    final inventory = _inventory;
    if (inventory == null) {
      throw StateError('This fake has no inventory to buy through');
    }
    return inventory;
  }

  OperationId _nextOperationId(OperationId operation) {
    final parts = operation.value.split(':');
    final counter = int.tryParse(parts.last);
    if (counter != null && parts.length > 1) {
      final head = parts.sublist(0, parts.length - 1).join(':');
      return OperationId('$head:${counter + 1}');
    }
    return OperationId('${operation.value}:2');
  }

  Future<void> _publish(DomainEvent Function() event) async {
    final published = event();
    publishedEvents.add(published);
    final bus = _bus;
    if (bus != null) await bus.publish(published);
  }
}

class _FakeShoppingEntry {
  _FakeShoppingEntry({
    required this.id,
    required this.ownerId,
    required this.listId,
    required this.product,
    required this.quantity,
    this.notes,
    this.createdAt,
    DateTime? updatedAt,
  }) : updatedAt = updatedAt ?? createdAt;

  final String id;
  final OwnerId ownerId;
  String listId;
  final ProductSnapshot product;
  int quantity;
  bool checked = false;
  String? notes;
  OperationId? pendingOperationId;
  DateTime? boughtAt;
  final DateTime? createdAt;
  DateTime? updatedAt;

  ShoppingListEntry asShoppingListEntry() => ShoppingListEntry(
    id: ListEntryId(id),
    ownerId: ownerId,
    listId: listId,
    product: product,
    quantity: quantity,
    checked: checked,
    notes: notes,
    pendingOperationId: pendingOperationId,
    boughtAt: boughtAt,
    createdAt: createdAt,
    updatedAt: updatedAt,
  );
}
