/// A shared in-memory [InventoryApi] for the tests of other domains.
///
/// It mirrors the Firestore adapter's semantics exactly: independent
/// entries by [InventoryEntryId] (#712), idempotent `applyStock` per
/// `operationId`, revert-once `revertEffect`, the partial-consumption
/// shortfall of D6, and the same [DomainEvent]s published to the same
/// optional bus, so a caller's tests run against the same behavior as
/// production without Firestore.
library;

import 'package:clock/clock.dart';

import '../../contracts/domain_event.dart';
import '../../contracts/domain_lifecycle.dart';
import '../../contracts/ids.dart';
import '../../contracts/product_snapshot.dart';
import '../../contracts/stock_command.dart';
import '../../contracts/stock_line.dart';
import '../../contracts/stock_outcome.dart';
import '../../platform/events/domain_event_bus.dart';
import 'api.dart';

/// An [InventoryApi] that keeps entries in memory and records every call.
///
/// It enforces the optional [DomainLifecycle] exactly like the Firestore
/// adapter: reads work while `inventory` is paused or disabled, and every
/// mutating method throws a [DomainPausedException] first.
class FakeInventoryApi implements InventoryApi, InventoryEntryApi {
  FakeInventoryApi({DomainEventBus? eventBus, DomainLifecycle? lifecycle})
    : _bus = eventBus,
      _lifecycle = lifecycle;

  final DomainEventBus? _bus;
  final DomainLifecycle? _lifecycle;

  final Map<String, _FakeEntry> _entries = {};
  final Map<(String, String), _FakeEffect> _effects = {};
  var _nextEntryId = 0;

  /// Every command this fake applied, in call order.
  final List<StockCommand> appliedCommands = [];

  /// Every revert this fake was asked to perform, in call order.
  final List<(OwnerId, OperationId)> revertCalls = [];

  /// Every event this fake published, in order, bus or not.
  final List<DomainEvent> publishedEvents = [];

  /// Every owner whose legacy data this fake was asked to migrate, in call
  /// order; a fake holds no legacy documents, so each run writes none.
  final List<OwnerId> migratedOwners = [];

  @override
  Future<int> migrateLegacyOwner(OwnerId ownerId) async {
    migratedOwners.add(ownerId);
    return 0;
  }

  /// The quantity of [productId] currently in stock.
  num stockOf(ProductId productId) => _entries.values
      .where((entry) => entry.product.productId == productId)
      .fold<int>(0, (total, entry) => total + entry.quantity);

  /// The entry [entryId] holds, or null when the fake has none.
  InventoryEntry? entryById(String entryId) =>
      _entries[entryId]?.asInventoryEntry();

  /// Whether [operationId] for [ownerId] was applied and not reverted since.
  bool hasEffect(OwnerId ownerId, OperationId operationId) =>
      _effects[(ownerId.value, operationId.value)]?.reverted == false;

  @override
  Future<StockOutcome> applyStock(StockCommand command) {
    _lifecycle?.requireActive('inventory');
    return _applyStock(command);
  }

  Future<StockOutcome> _applyStock(StockCommand command) async {
    final quantities = [
      for (final line in command.lines) _requireWholePositive(line.quantity),
    ];

    final key = (command.ownerId.value, command.operationId.value);
    final existing = _effects[key];
    if (existing != null) {
      return StockOutcome(
        operationId: command.operationId,
        ownerId: command.ownerId,
        entries: [
          for (final line in command.lines)
            StockEntry(
              product: line.product,
              quantity: stockOf(line.product.productId).toDouble(),
            ),
        ],
        duplicate: true,
      );
    }

    appliedCommands.add(command);
    final lines = <(String?, String, String, int)>[];
    final entries = <StockEntry>[];
    for (var i = 0; i < command.lines.length; i++) {
      final line = command.lines[i];
      if (command is AddStockCommand) {
        _add(command.ownerId, line.product, quantities[i], lines);
      } else {
        _remove(command.ownerId, line.product, quantities[i], lines);
      }
      entries.add(
        StockEntry(
          product: line.product,
          quantity: stockOf(line.product.productId).toDouble(),
        ),
      );
    }
    _effects[key] = _FakeEffect(
      ownerId: command.ownerId.value,
      kind: command.type,
      lines: lines,
    );
    await _publishStockEvent(command, lines);
    return StockOutcome(
      operationId: command.operationId,
      ownerId: command.ownerId,
      entries: entries,
      duplicate: false,
    );
  }

  @override
  Future<RevertOutcome> revertEffect(OwnerId ownerId, OperationId operationId) {
    _lifecycle?.requireActive('inventory');
    return _revertEffect(ownerId, operationId);
  }

  Future<RevertOutcome> _revertEffect(
    OwnerId ownerId,
    OperationId operationId,
  ) async {
    revertCalls.add((ownerId, operationId));
    final effect = _effects[(ownerId.value, operationId.value)];
    if (effect == null || effect.reverted) {
      return RevertOutcome(
        operationId: operationId,
        ownerId: ownerId,
        reverted: false,
      );
    }

    var shortfall = 0;
    for (final (entryId, productId, name, quantity) in effect.lines) {
      if (effect.kind == 'add') {
        if (entryId == null) {
          final removed = _remove(
            ownerId,
            ProductSnapshot(productId: ProductId(productId), name: name),
            quantity,
            null,
          );
          shortfall += quantity - removed;
        } else {
          final entry = _entries[entryId];
          if (entry == null) {
            shortfall += quantity;
          } else {
            final taken = entry.quantity < quantity ? entry.quantity : quantity;
            entry.quantity -= taken;
            shortfall += quantity - taken;
          }
        }
      } else {
        if (entryId == null) {
          _add(
            ownerId,
            ProductSnapshot(productId: ProductId(productId), name: name),
            quantity,
            null,
          );
        } else {
          final entry = _entries[entryId];
          if (entry == null) {
            shortfall += quantity;
          } else {
            entry.quantity += quantity;
          }
        }
      }
    }
    effect.reverted = true;
    await _publish(
      () => StockEffectReverted(
        eventId: 'revert-${operationId.value}',
        ownerId: ownerId,
        occurredAt: clock.now(),
        operationId: operationId,
        effect: StockEffectKind.values.byName(effect.kind),
        shortfall: shortfall,
      ),
    );
    return RevertOutcome(
      operationId: operationId,
      ownerId: ownerId,
      reverted: true,
      shortfall: shortfall,
    );
  }

  @override
  Future<List<InventoryEntry>> listEntries(OwnerId ownerId) async {
    final entries =
        [
          for (final entry in _entries.values.where(
            (e) => e.ownerId == ownerId,
          ))
            entry.asInventoryEntry(),
        ]..sort((a, b) {
          final byName = a.product.name.compareTo(b.product.name);
          return byName != 0 ? byName : a.id.value.compareTo(b.id.value);
        });
    return entries;
  }

  @override
  Future<InventoryEntry?> getEntry(
    OwnerId ownerId,
    InventoryEntryId entryId,
  ) async => _entries[entryId.value]?.asInventoryEntry();

  @override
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
  }) {
    _lifecycle?.requireActive('inventory');
    return _addEntry(
      ownerId,
      product: product,
      quantity: quantity,
      operationId: operationId,
      expiryDate: expiryDate,
      estimated: estimated,
      estimatedFromHistory: estimatedFromHistory,
      registeredAt: registeredAt,
      locationId: locationId,
      notes: notes,
      tags: tags,
    );
  }

  Future<InventoryEntry> _addEntry(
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
  }) async {
    _requirePositive(quantity);
    final key = (ownerId.value, operationId.value);
    final existing = _effects[key];
    if (existing != null) {
      final entryId = existing.lines.first.$1;
      final entry = entryId == null ? null : _entries[entryId];
      return entry?.asInventoryEntry() ??
          InventoryEntry(
            id: InventoryEntryId(entryId ?? 'unknown'),
            ownerId: ownerId,
            product: product,
            quantity: 0,
          );
    }
    final entry = _FakeEntry(
      id: 'e${_nextEntryId++}',
      ownerId: ownerId,
      product: product,
      quantity: quantity,
      expiryDate: expiryDate == null ? null : utcCalendarDay(expiryDate),
      estimated: estimated && expiryDate != null,
      estimatedFromHistory: estimated && estimatedFromHistory == true
          ? true
          : null,
      registeredAt: registeredAt?.toUtc(),
      locationId: locationId,
      notes: notes,
      tags: List<String>.of(tags),
    );
    _entries[entry.id] = entry;
    _effects[key] = _FakeEffect(
      ownerId: ownerId.value,
      kind: 'add',
      lines: [(entry.id, product.productId.value, product.name, quantity)],
    );
    await _publish(
      () => StockAdded(
        eventId: operationId.value,
        ownerId: ownerId,
        occurredAt: clock.now(),
        operationId: operationId,
        lines: [StockLine(product: product, quantity: quantity.toDouble())],
      ),
    );
    return entry.asInventoryEntry();
  }

  @override
  Future<StockOutcome> consumeEntry(
    OwnerId ownerId,
    InventoryEntryId entryId, {
    required int quantity,
    required OperationId operationId,
  }) {
    _lifecycle?.requireActive('inventory');
    return _changeEntry(
      ownerId,
      entryId,
      quantity: quantity,
      operationId: operationId,
      discard: false,
    );
  }

  @override
  Future<StockOutcome> discardEntry(
    OwnerId ownerId,
    InventoryEntryId entryId, {
    required int quantity,
    required OperationId operationId,
  }) {
    _lifecycle?.requireActive('inventory');
    return _changeEntry(
      ownerId,
      entryId,
      quantity: quantity,
      operationId: operationId,
      discard: true,
    );
  }

  Future<StockOutcome> _changeEntry(
    OwnerId ownerId,
    InventoryEntryId entryId, {
    required int quantity,
    required OperationId operationId,
    required bool discard,
  }) async {
    _requirePositive(quantity);
    final key = (ownerId.value, operationId.value);
    if (_effects.containsKey(key)) {
      final entry = _entries[entryId.value];
      return StockOutcome(
        operationId: operationId,
        ownerId: ownerId,
        entries: [
          StockEntry(
            product:
                entry?.product ??
                const ProductSnapshot(
                  productId: ProductId('unknown'),
                  name: '',
                ),
            quantity: (entry?.quantity ?? 0).toDouble(),
            entryId: entryId,
          ),
        ],
        duplicate: true,
      );
    }
    final entry = _entries[entryId.value];
    if (entry == null) {
      throw StateError(
        'No inventory entry ${entryId.value} for ${ownerId.value}',
      );
    }
    final taken = entry.quantity < quantity ? entry.quantity : quantity;
    entry.quantity -= taken;
    _effects[key] = _FakeEffect(
      ownerId: ownerId.value,
      kind: discard ? 'discard' : 'consume',
      lines: [
        (
          entryId.value,
          entry.product.productId.value,
          entry.product.name,
          taken,
        ),
      ],
    );
    final line = StockLine(product: entry.product, quantity: taken.toDouble());
    await _publish(
      () => discard
          ? StockDiscarded(
              eventId: operationId.value,
              ownerId: ownerId,
              occurredAt: clock.now(),
              operationId: operationId,
              lines: [line],
            )
          : StockConsumed(
              eventId: operationId.value,
              ownerId: ownerId,
              occurredAt: clock.now(),
              operationId: operationId,
              lines: [line],
            ),
    );
    return StockOutcome(
      operationId: operationId,
      ownerId: ownerId,
      entries: [
        StockEntry(
          product: entry.product,
          quantity: entry.quantity.toDouble(),
          entryId: entryId,
        ),
      ],
      duplicate: false,
    );
  }

  @override
  Future<void> deleteEntry(OwnerId ownerId, InventoryEntryId entryId) {
    _lifecycle?.requireActive('inventory');
    return _deleteEntry(ownerId, entryId);
  }

  Future<void> _deleteEntry(OwnerId ownerId, InventoryEntryId entryId) async {
    _entries.remove(entryId.value);
  }

  @override
  Future<InventoryEntry> restoreEntry(InventoryEntry entry) async {
    _lifecycle?.requireActive('inventory');
    if (entry.quantity < 0) {
      throw ArgumentError.value(
        entry.quantity,
        'quantity',
        'Stock quantities must not be negative',
      );
    }
    final expiry = entry.expiryDate == null
        ? null
        : utcCalendarDay(entry.expiryDate!);
    final stored = _FakeEntry(
      id: entry.id.value,
      ownerId: entry.ownerId,
      product: entry.product,
      quantity: entry.quantity,
      expiryDate: expiry,
      estimated: entry.estimated && expiry != null,
      estimatedFromHistory:
          entry.estimated &&
              entry.estimatedFromHistory == true &&
              expiry != null
          ? true
          : null,
      registeredAt: entry.registeredAt?.toUtc(),
      locationId: entry.locationId,
      notes: entry.notes,
      tags: List<String>.of(entry.tags),
      legacyProductId: entry.legacyProductId,
    );
    _entries[stored.id] = stored;
    return stored.asInventoryEntry();
  }

  @override
  Future<InventoryEntry> setEntryExpiry(
    OwnerId ownerId,
    InventoryEntryId entryId, {
    required DateTime? expiryDate,
    required bool estimated,
    bool? estimatedFromHistory,
    DateTime? registeredAt,
  }) async {
    _lifecycle?.requireActive('inventory');
    final entry = _entries[entryId.value];
    if (entry == null) {
      throw StateError(
        'No inventory entry ${entryId.value} for ${ownerId.value}',
      );
    }
    entry
      ..expiryDate = expiryDate == null ? null : utcCalendarDay(expiryDate)
      ..estimated = estimated && expiryDate != null
      ..estimatedFromHistory = estimated && estimatedFromHistory == true
          ? true
          : null;
    if (registeredAt != null) entry.registeredAt = registeredAt.toUtc();
    return entry.asInventoryEntry();
  }

  @override
  Future<InventoryEntry> moveEntry(
    OwnerId ownerId,
    InventoryEntryId entryId, {
    required String? locationId,
  }) async {
    _lifecycle?.requireActive('inventory');
    final entry = _entries[entryId.value];
    if (entry == null) {
      throw StateError(
        'No inventory entry ${entryId.value} for ${ownerId.value}',
      );
    }
    entry.locationId = locationId;
    return entry.asInventoryEntry();
  }

  /// Puts [units] of [product] into its undated entry, creating the entry
  /// with the same deterministic id the Firestore adapter uses, and
  /// records each touched entry in [ledger], when it is not null.
  int _add(
    OwnerId ownerId,
    ProductSnapshot product,
    int units,
    List<(String?, String, String, int)>? ledger,
  ) {
    var undated = _entriesOf(
      ownerId,
      product.productId,
    ).where((entry) => entry.expiryDate == null).firstOrNull;
    if (undated == null) {
      undated = _FakeEntry(
        id: 'p_${product.productId.value}',
        ownerId: ownerId,
        product: product,
        quantity: 0,
      );
      _entries[undated.id] = undated;
    }
    undated.quantity += units;
    ledger?.add((undated.id, product.productId.value, product.name, units));
    return units;
  }

  /// Takes up to [units] of [product] out, soonest-expiring entries first and
  /// then the undated pool, and records each touched entry in [ledger],
  /// when it is not null. Returns how much was taken.
  int _remove(
    OwnerId ownerId,
    ProductSnapshot product,
    int units,
    List<(String?, String, String, int)>? ledger,
  ) {
    final available = _entriesOf(ownerId, product.productId).toList();
    var remaining = units;
    var taken = 0;
    final ordered = [...available]
      ..sort((a, b) {
        if (a.expiryDate == null && b.expiryDate == null) return 0;
        if (a.expiryDate == null) return 1;
        if (b.expiryDate == null) return -1;
        return a.expiryDate!.compareTo(b.expiryDate!);
      });
    for (final entry in ordered) {
      if (remaining <= 0) break;
      final take = entry.quantity < remaining ? entry.quantity : remaining;
      entry.quantity -= take;
      remaining -= take;
      taken += take;
      if (take > 0) {
        ledger?.add((entry.id, product.productId.value, product.name, take));
      }
    }
    return taken;
  }

  List<_FakeEntry> _entriesOf(OwnerId ownerId, ProductId productId) => [
    for (final entry in _entries.values)
      if (entry.ownerId == ownerId && entry.product.productId == productId)
        entry,
  ];

  Future<void> _publishStockEvent(
    StockCommand command,
    List<(String?, String, String, int)> lines,
  ) async {
    final stockLines = <StockLine>[];
    for (final line in command.lines) {
      final applied = lines
          .where((l) => l.$2 == line.product.productId.value)
          .fold<int>(0, (total, l) => total + l.$4);
      stockLines.add(
        StockLine(product: line.product, quantity: applied.toDouble()),
      );
    }
    await _publish(
      () => switch (command) {
        AddStockCommand() => StockAdded(
          eventId: command.operationId.value,
          ownerId: command.ownerId,
          occurredAt: command.occurredAt,
          operationId: command.operationId,
          lines: stockLines,
        ),
        ConsumeStockCommand() => StockConsumed(
          eventId: command.operationId.value,
          ownerId: command.ownerId,
          occurredAt: command.occurredAt,
          operationId: command.operationId,
          lines: stockLines,
        ),
        DiscardStockCommand() => StockDiscarded(
          eventId: command.operationId.value,
          ownerId: command.ownerId,
          occurredAt: command.occurredAt,
          operationId: command.operationId,
          lines: stockLines,
        ),
      },
    );
  }

  Future<void> _publish(DomainEvent Function() event) async {
    final published = event();
    publishedEvents.add(published);
    final bus = _bus;
    if (bus != null) await bus.publish(published);
  }
}

int _requireWholePositive(double quantity) {
  if (!quantity.isFinite ||
      quantity <= 0 ||
      quantity != quantity.truncateToDouble()) {
    throw ArgumentError.value(
      quantity,
      'quantity',
      'Stock quantities must be positive whole units',
    );
  }
  return quantity.toInt();
}

void _requirePositive(int quantity) {
  if (quantity <= 0) {
    throw ArgumentError.value(
      quantity,
      'quantity',
      'Stock quantities must be positive whole units',
    );
  }
}

class _FakeEntry {
  _FakeEntry({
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
  });

  final String id;
  final OwnerId ownerId;
  final ProductSnapshot product;
  int quantity;
  DateTime? expiryDate;
  bool estimated;
  bool? estimatedFromHistory;
  DateTime? registeredAt;
  String? locationId;
  final String? notes;
  final List<String> tags;
  final String? legacyProductId;

  InventoryEntry asInventoryEntry() => InventoryEntry(
    id: InventoryEntryId(id),
    ownerId: ownerId,
    product: product,
    quantity: quantity,
    expiryDate: expiryDate,
    estimated: estimated,
    estimatedFromHistory: estimatedFromHistory,
    registeredAt: registeredAt,
    locationId: locationId,
    notes: notes,
    tags: tags,
    legacyProductId: legacyProductId,
  );
}

class _FakeEffect {
  _FakeEffect({required this.ownerId, required this.kind, required this.lines});

  final String ownerId;
  final String kind;
  final List<(String?, String, String, int)> lines;
  bool reverted = false;
}
