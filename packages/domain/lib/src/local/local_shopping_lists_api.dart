/// Local pure-Dart [ShoppingListsApi], [ShoppingBuyApi], and [PendingOutboxApi]
/// adapter.
///
/// Mirrors the production domain invariants (ADR 0013, #712, D8):
/// - Independent shopping entries with embedded [ProductSnapshot]
/// - Free-text entries with synthetic `text:<id>` product IDs
/// - Idempotent buying via [AddStockCommand] on [InventoryApi]
/// - Paused-inventory outbox queuing and apply-once replay
/// - Revert-buy canceling queued operations or reverting applied stock effects
library;

import 'package:clock/clock.dart';
import 'package:contracts/domain_event.dart';
import 'package:contracts/domain_lifecycle.dart';
import 'package:contracts/ids.dart';
import 'package:contracts/portability.dart';
import 'package:contracts/product_snapshot.dart';
import 'package:contracts/stock_command.dart';
import 'package:contracts/stock_line.dart';
import 'package:contracts/stock_outcome.dart';

import '../../events.dart';
import '../../inventory.dart';
import '../../shopping_lists.dart';
import 'local_workspace_snapshot.dart';

/// Pure-Dart local shopping-lists adapter for offline CLI and tests.
class LocalShoppingListsApi
    implements
        ShoppingListsApi,
        ShoppingBuyApi,
        PendingOutboxApi,
        ExportContributor,
        ErasureHandler {
  LocalShoppingListsApi({
    required InventoryApi inventory,
    DomainEventBus? eventBus,
    DomainLifecycle? lifecycle,
    Clock? clock,
    Iterable<ShoppingListEntry> initialEntries = const [],
    Iterable<PendingBuyOperation> initialPending = const [],
    int nextSeq = 1,
    Future<void> Function()? onChanged,
  }) : _inventory = inventory,
       _bus = eventBus,
       _lifecycle = lifecycle,
       _clock = clock ?? const Clock(),
       _nextSeq = nextSeq < 1 ? 1 : nextSeq,
       _onChanged = onChanged {
    for (final entry in initialEntries) {
      _entries[entry.id.value] = _MutableShoppingEntry.fromEntry(entry);
    }
    for (final op in initialPending) {
      _pending.putIfAbsent(op.ownerId.value, () => {})[op.operationId.value] =
          op;
    }
  }

  /// Synthetic product-id prefix for free-text shopping entries (#712).
  static const String freeTextPrefix = 'text:';

  final InventoryApi _inventory;
  final DomainEventBus? _bus;
  final DomainLifecycle? _lifecycle;
  final Clock _clock;
  final Future<void> Function()? _onChanged;

  final Map<String, _MutableShoppingEntry> _entries = {};
  final Map<String, Map<String, PendingBuyOperation>> _pending = {};
  int _nextSeq;

  int get nextSeq => _nextSeq;

  List<ShoppingListEntry> exportEntries() => [
    for (final entry in _entries.values) entry.toEntry(),
  ];

  List<PendingBuyOperation> exportPending() => [
    for (final ownerOps in _pending.values) ...ownerOps.values,
  ];

  void clear() {
    _entries.clear();
    _pending.clear();
    _nextSeq = 1;
  }

  @override
  Future<ExportSection> export(OwnerId ownerId) async {
    final shopping = await listEntries(ownerId);
    final pending = await listPending(ownerId);
    return ExportSection(
      domain: 'shopping_lists',
      data: {
        'shopping': [for (final e in shopping) shoppingEntryToJson(e)],
        'pending': [for (final p in pending) pendingBuyToJson(p)],
      },
    );
  }

  @override
  Future<void> erase(OwnerId ownerId) async {
    final prevEntries = _entries.length;
    _entries.removeWhere((_, entry) => entry.ownerId == ownerId);
    final removedPending = _pending.remove(ownerId.value);
    if (_entries.length != prevEntries || removedPending != null) {
      await _onChanged?.call();
    }
  }

  @override
  Future<int> migrateLegacyOwner(OwnerId ownerId) async => 0;

  @override
  Future<List<ShoppingListEntry>> listEntries(
    OwnerId ownerId, {
    String? listId,
  }) async {
    final entries =
        [
          for (final entry in _entries.values)
            if (entry.ownerId == ownerId &&
                (listId == null || entry.listId == listId))
              entry.toEntry(),
        ]..sort((a, b) {
          final byList = a.listId.compareTo(b.listId);
          if (byList != 0) return byList;
          final byName = a.product.name.toLowerCase().compareTo(
            b.product.name.toLowerCase(),
          );
          return byName != 0 ? byName : a.id.value.compareTo(b.id.value);
        });
    return entries;
  }

  @override
  Future<ShoppingListEntry?> getEntry(
    OwnerId ownerId,
    ListEntryId entryId,
  ) async {
    final entry = _entries[entryId.value];
    if (entry == null || entry.ownerId != ownerId) return null;
    return entry.toEntry();
  }

  @override
  Future<ShoppingListEntry> addEntry(
    OwnerId ownerId, {
    required String listId,
    required ProductSnapshot product,
    int quantity = 1,
    String? notes,
  }) async {
    _requireListId(listId);
    _requirePositive(quantity);
    return _create(
      ownerId,
      listId: listId.trim(),
      quantity: quantity,
      notes: notes,
      product: product,
    );
  }

  @override
  Future<ShoppingListEntry> addFreeTextEntry(
    OwnerId ownerId, {
    required String listId,
    required String name,
    int quantity = 1,
    String? notes,
  }) async {
    _requireListId(listId);
    _requirePositive(quantity);
    final trimmed = name.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError.value(name, 'name', 'Item name must not be blank');
    }
    return _create(
      ownerId,
      listId: listId.trim(),
      quantity: quantity,
      notes: notes,
      name: trimmed,
    );
  }

  @override
  Future<ShoppingListEntry> updateEntry(ShoppingListEntry entry) async {
    final stored = _entries[entry.id.value];
    if (stored == null || stored.ownerId != entry.ownerId) {
      throw StateError(
        'No shopping entry ${entry.id.value} for ${entry.ownerId.value}',
      );
    }
    _requirePositive(entry.quantity);
    stored
      ..listId = entry.listId
      ..quantity = entry.quantity
      ..checked = entry.checked
      ..notes = entry.notes
      ..pendingOperationId = entry.pendingOperationId
      ..boughtAt = entry.boughtAt?.toUtc()
      ..updatedAt = _clock.now().toUtc();
    await _onChanged?.call();
    return stored.toEntry();
  }

  @override
  Future<void> removeEntry(OwnerId ownerId, ListEntryId entryId) async {
    final stored = _entries[entryId.value];
    if (stored != null && stored.ownerId == ownerId) {
      _entries.remove(entryId.value);
      await _onChanged?.call();
    }
  }

  @override
  Future<BuyEntryOutcome> markBought(
    OwnerId ownerId,
    ListEntryId entryId, {
    OperationId? operationId,
  }) async {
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
    entry
      ..pendingOperationId = operation
      ..updatedAt = _clock.now().toUtc();

    final lines = [
      StockLine(product: entry.product, quantity: entry.quantity.toDouble()),
    ];

    if (_lifecycle?.isPaused('inventory') ?? false) {
      return _queuePausedBuy(ownerId, entryId, entry, operation, lines);
    }

    final StockOutcome outcome;
    try {
      outcome = await _inventory.applyStock(
        AddStockCommand(
          operationId: operation,
          ownerId: ownerId,
          lines: lines,
          occurredAt: _clock.now().toUtc(),
        ),
      );
    } on DomainPausedException {
      return _queuePausedBuy(ownerId, entryId, entry, operation, lines);
    } on Object {
      await _publish(
        ItemBuyRejected(
          eventId: '${operation.value}:rejected',
          ownerId: ownerId,
          occurredAt: _clock.now().toUtc(),
          listEntryId: entryId,
          line: lines.single,
        ),
      );
      await _onChanged?.call();
      rethrow;
    }

    final now = _clock.now().toUtc();
    if (!completed || !outcome.duplicate) {
      entry
        ..checked = true
        ..boughtAt = now
        ..updatedAt = now;
    }
    if (!outcome.duplicate) {
      await _publish(
        ItemBought(
          eventId: operation.value,
          ownerId: ownerId,
          occurredAt: now,
          listEntryId: entryId,
          line: lines.single,
        ),
      );
    }
    await _onChanged?.call();
    return BuyEntryOutcome(
      entry: entry.toEntry(),
      stockOutcome: outcome,
      duplicate: outcome.duplicate,
    );
  }

  @override
  Future<RevertOutcome> revertBuy(OwnerId ownerId, ListEntryId entryId) async {
    final entry = _entries[entryId.value];
    if (entry == null || entry.ownerId != ownerId) {
      throw StateError(
        'No shopping entry ${entryId.value} for ${ownerId.value}',
      );
    }

    final operation =
        entry.pendingOperationId ?? OperationId('buy:${entryId.value}');
    final queued = _pending[ownerId.value]?.remove(operation.value);
    if (queued != null) {
      entry
        ..checked = false
        ..boughtAt = null
        ..pendingOperationId = _nextOperationId(operation)
        ..updatedAt = _clock.now().toUtc();
      await _onChanged?.call();
      return RevertOutcome(
        operationId: operation,
        ownerId: ownerId,
        reverted: true,
      );
    }

    final outcome = await _inventory.revertEffect(ownerId, operation);
    if (entry.checked || outcome.reverted) {
      entry
        ..checked = false
        ..boughtAt = null
        ..pendingOperationId = _nextOperationId(operation)
        ..updatedAt = _clock.now().toUtc();
    }
    await _onChanged?.call();
    return outcome;
  }

  @override
  Future<List<PendingBuyOperation>> listPending(OwnerId ownerId) async {
    final ops =
        <PendingBuyOperation>[
          ...(_pending[ownerId.value]?.values ?? const <PendingBuyOperation>[]),
        ]..sort((a, b) {
          final aTime = a.createdAt?.toUtc() ?? DateTime.utc(0);
          final bTime = b.createdAt?.toUtc() ?? DateTime.utc(0);
          final byTime = aTime.compareTo(bTime);
          return byTime != 0
              ? byTime
              : a.operationId.value.compareTo(b.operationId.value);
        });
    return ops;
  }

  @override
  Future<int> replayPending(OwnerId ownerId) async {
    if (_lifecycle?.isPaused('inventory') ?? false) return 0;
    var replayed = 0;
    for (final operation in await listPending(ownerId)) {
      final StockOutcome outcome;
      try {
        outcome = await _inventory.applyStock(
          AddStockCommand(
            operationId: operation.operationId,
            ownerId: ownerId,
            lines: operation.lines,
            occurredAt: _clock.now().toUtc(),
          ),
        );
      } on DomainPausedException {
        return replayed;
      }
      _pending[ownerId.value]?.remove(operation.operationId.value);
      replayed++;
      if (!outcome.duplicate) {
        final now = _clock.now().toUtc();
        final entry = _entries[operation.listEntryId.value];
        if (entry != null &&
            entry.pendingOperationId == operation.operationId) {
          entry
            ..boughtAt = now
            ..updatedAt = now;
        }
        for (var i = 0; i < operation.lines.length; i++) {
          await _publish(
            ItemBought(
              eventId: i == 0
                  ? operation.operationId.value
                  : '${operation.operationId.value}:$i',
              ownerId: ownerId,
              occurredAt: now,
              listEntryId: operation.listEntryId,
              line: operation.lines[i],
            ),
          );
        }
      }
    }
    if (replayed > 0) {
      await _onChanged?.call();
    }
    return replayed;
  }

  Future<BuyEntryOutcome> _queuePausedBuy(
    OwnerId ownerId,
    ListEntryId entryId,
    _MutableShoppingEntry entry,
    OperationId operation,
    List<StockLine> lines,
  ) async {
    final ownerPending = _pending.putIfAbsent(ownerId.value, () => {});
    final alreadyQueued = ownerPending.containsKey(operation.value);
    final now = _clock.now().toUtc();
    if (!alreadyQueued) {
      ownerPending[operation.value] = PendingBuyOperation(
        operationId: operation,
        ownerId: ownerId,
        listEntryId: entryId,
        lines: lines,
        createdAt: now,
      );
    }
    entry
      ..checked = true
      ..updatedAt = now;
    await _onChanged?.call();
    return BuyEntryOutcome(
      entry: entry.toEntry(),
      stockOutcome: null,
      duplicate: alreadyQueued,
      queued: true,
    );
  }

  Future<ShoppingListEntry> _create(
    OwnerId ownerId, {
    required String listId,
    required int quantity,
    String? notes,
    ProductSnapshot? product,
    String? name,
  }) async {
    while (_entries.containsKey('shop-$_nextSeq')) {
      _nextSeq++;
    }
    final id = 'shop-${_nextSeq++}';
    final now = _clock.now().toUtc();
    final entry = _MutableShoppingEntry(
      id: id,
      ownerId: ownerId,
      listId: listId,
      product:
          product ??
          ProductSnapshot(
            productId: ProductId('$freeTextPrefix$id'),
            name: name!,
          ),
      quantity: quantity,
      notes: notes,
      createdAt: now,
      updatedAt: now,
    );
    _entries[id] = entry;
    await _onChanged?.call();
    return entry.toEntry();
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

  Future<void> _publish(DomainEvent event) async {
    final bus = _bus;
    if (bus != null) {
      await bus.publish(event);
    }
  }
}

void _requireListId(String listId) {
  if (listId.trim().isEmpty) {
    throw ArgumentError.value(listId, 'listId', 'List id must not be blank');
  }
}

void _requirePositive(int quantity) {
  if (quantity <= 0) {
    throw ArgumentError.value(
      quantity,
      'quantity',
      'Shopping quantity must be at least 1',
    );
  }
}

class _MutableShoppingEntry {
  _MutableShoppingEntry({
    required this.id,
    required this.ownerId,
    required this.listId,
    required this.product,
    required this.quantity,
    this.checked = false,
    this.notes,
    this.pendingOperationId,
    this.boughtAt,
    this.legacyProductId,
    this.legacyTextItemId,
    this.createdAt,
    this.updatedAt,
  });

  factory _MutableShoppingEntry.fromEntry(ShoppingListEntry entry) =>
      _MutableShoppingEntry(
        id: entry.id.value,
        ownerId: entry.ownerId,
        listId: entry.listId,
        product: entry.product,
        quantity: entry.quantity,
        checked: entry.checked,
        notes: entry.notes,
        pendingOperationId: entry.pendingOperationId,
        boughtAt: entry.boughtAt?.toUtc(),
        legacyProductId: entry.legacyProductId,
        legacyTextItemId: entry.legacyTextItemId,
        createdAt: entry.createdAt?.toUtc(),
        updatedAt: entry.updatedAt?.toUtc(),
      );

  final String id;
  final OwnerId ownerId;
  String listId;
  final ProductSnapshot product;
  int quantity;
  bool checked;
  String? notes;
  OperationId? pendingOperationId;
  DateTime? boughtAt;
  final String? legacyProductId;
  final String? legacyTextItemId;
  final DateTime? createdAt;
  DateTime? updatedAt;

  ShoppingListEntry toEntry() => ShoppingListEntry(
    id: ListEntryId(id),
    ownerId: ownerId,
    listId: listId,
    product: product,
    quantity: quantity,
    checked: checked,
    notes: notes,
    pendingOperationId: pendingOperationId,
    boughtAt: boughtAt,
    legacyProductId: legacyProductId,
    legacyTextItemId: legacyTextItemId,
    createdAt: createdAt,
    updatedAt: updatedAt,
  );
}
