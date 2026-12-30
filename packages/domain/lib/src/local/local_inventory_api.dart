/// Local pure-Dart [InventoryApi] and [InventoryEntryApi] adapter.
///
/// Mirrors the Firestore adapter's domain invariants:
/// - Independent batches keyed by [InventoryEntryId] (#712)
/// - Idempotent stock commands and entry mutations keyed by [OperationId]
/// - Revert-once `revertEffect` with partial-consumption shortfall (D6)
/// - [DomainLifecycle] pause guard on mutations (reads stay legal while paused)
/// - Awaitable [DomainEventBus] publication after each applied effect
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
import 'local_workspace_snapshot.dart';

/// Pure-Dart local inventory adapter suitable for offline CLI and tests.
class LocalInventoryApi
    implements
        InventoryApi,
        InventoryEntryApi,
        ExportContributor,
        ErasureHandler {
  LocalInventoryApi({
    DomainEventBus? eventBus,
    DomainLifecycle? lifecycle,
    Clock? clock,
    Iterable<InventoryEntry> initialEntries = const [],
    Iterable<LocalStockEffect> initialEffects = const [],
    int nextSeq = 1,
    Future<void> Function()? onChanged,
  }) : _bus = eventBus,
       _lifecycle = lifecycle,
       _clock = clock ?? const Clock(),
       _nextSeq = nextSeq < 1 ? 1 : nextSeq,
       _onChanged = onChanged {
    for (final entry in initialEntries) {
      _entries[entry.id.value] = _MutableEntry.fromEntry(entry);
    }
    for (final effect in initialEffects) {
      _effects[(effect.ownerId, effect.operationId)] = _MutableEffect(
        ownerId: effect.ownerId,
        operationId: effect.operationId,
        kind: effect.kind,
        lines: List.of(effect.lines),
        reverted: effect.reverted,
      );
    }
  }

  final DomainEventBus? _bus;
  final DomainLifecycle? _lifecycle;
  final Clock _clock;
  final Future<void> Function()? _onChanged;

  final Map<String, _MutableEntry> _entries = {};
  final Map<(String, String), _MutableEffect> _effects = {};
  int _nextSeq;

  int get nextSeq => _nextSeq;

  List<InventoryEntry> exportEntries() => [
    for (final entry in _entries.values) entry.toEntry(),
  ];

  List<LocalStockEffect> exportEffects() => [
    for (final effect in _effects.values) effect.toSnapshot(),
  ];

  void clear() {
    _entries.clear();
    _effects.clear();
    _nextSeq = 1;
  }

  @override
  Future<ExportSection> export(OwnerId ownerId) async {
    final entries = await listEntries(ownerId);
    final effects = [
      for (final effect in _effects.values)
        if (effect.ownerId == ownerId.value) effect.toSnapshot().toJson(),
    ];
    return ExportSection(
      domain: 'inventory',
      data: {
        'inventory': [for (final e in entries) inventoryEntryToJson(e)],
        'effects': effects,
      },
    );
  }

  @override
  Future<void> erase(OwnerId ownerId) async {
    final prevEntries = _entries.length;
    final prevEffects = _effects.length;
    _entries.removeWhere((_, entry) => entry.ownerId == ownerId);
    _effects.removeWhere((key, _) => key.$1 == ownerId.value);
    if (_entries.length != prevEntries || _effects.length != prevEffects) {
      await _onChanged?.call();
    }
  }

  /// Total quantity of [productId] across all entries of [ownerId].
  int stockOf(OwnerId ownerId, ProductId productId) => _entriesOf(
    ownerId,
    productId,
  ).fold<int>(0, (total, entry) => total + entry.quantity);

  @override
  Future<int> migrateLegacyOwner(OwnerId ownerId) async => 0;

  @override
  Future<StockOutcome> applyStock(StockCommand command) async {
    _lifecycle?.requireActive('inventory');
    final quantities = [
      for (final line in command.lines) _requireWholePositive(line.quantity),
    ];

    final key = (command.ownerId.value, command.operationId.value);
    if (_effects.containsKey(key)) {
      return StockOutcome(
        operationId: command.operationId,
        ownerId: command.ownerId,
        entries: [
          for (final line in command.lines)
            StockEntry(
              product: line.product,
              quantity: stockOf(
                command.ownerId,
                line.product.productId,
              ).toDouble(),
            ),
        ],
        duplicate: true,
      );
    }

    final ledger = <LocalStockEffectLine>[];
    final entries = <StockEntry>[];
    for (var i = 0; i < command.lines.length; i++) {
      final line = command.lines[i];
      if (command is AddStockCommand) {
        _addUndated(command.ownerId, line.product, quantities[i], ledger);
      } else {
        _removeSoonestFirst(
          command.ownerId,
          line.product,
          quantities[i],
          ledger,
        );
      }
      entries.add(
        StockEntry(
          product: line.product,
          quantity: stockOf(command.ownerId, line.product.productId).toDouble(),
        ),
      );
    }

    _effects[key] = _MutableEffect(
      ownerId: command.ownerId.value,
      operationId: command.operationId.value,
      kind: command.type,
      lines: ledger,
    );

    await _publishStockCommandEvent(command, ledger);
    await _onChanged?.call();

    return StockOutcome(
      operationId: command.operationId,
      ownerId: command.ownerId,
      entries: entries,
      duplicate: false,
    );
  }

  @override
  Future<RevertOutcome> revertEffect(
    OwnerId ownerId,
    OperationId operationId,
  ) async {
    _lifecycle?.requireActive('inventory');
    final effect = _effects[(ownerId.value, operationId.value)];
    if (effect == null || effect.reverted) {
      return RevertOutcome(
        operationId: operationId,
        ownerId: ownerId,
        reverted: false,
      );
    }

    var shortfall = 0;
    final now = _clock.now().toUtc();
    for (final line in effect.lines) {
      if (effect.kind == 'add') {
        if (line.entryId == null) {
          final removed = _removeSoonestFirst(
            ownerId,
            ProductSnapshot(
              productId: ProductId(line.productId),
              name: line.productName,
            ),
            line.quantity,
            null,
          );
          shortfall += line.quantity - removed;
        } else {
          final entry = _entries[line.entryId!];
          if (entry == null || entry.ownerId != ownerId) {
            shortfall += line.quantity;
          } else {
            final taken = entry.quantity < line.quantity
                ? entry.quantity
                : line.quantity;
            entry
              ..quantity -= taken
              ..updatedAt = now;
            shortfall += line.quantity - taken;
          }
        }
      } else {
        if (line.entryId == null) {
          _addUndated(
            ownerId,
            ProductSnapshot(
              productId: ProductId(line.productId),
              name: line.productName,
            ),
            line.quantity,
            null,
          );
        } else {
          final entry = _entries[line.entryId!];
          if (entry == null || entry.ownerId != ownerId) {
            shortfall += line.quantity;
          } else {
            entry
              ..quantity += line.quantity
              ..updatedAt = now;
          }
        }
      }
    }

    effect.reverted = true;
    await _publish(
      StockEffectReverted(
        eventId: 'revert-${operationId.value}',
        ownerId: ownerId,
        occurredAt: _clock.now().toUtc(),
        operationId: operationId,
        effect: StockEffectKind.values.byName(effect.kind),
        shortfall: shortfall,
      ),
    );
    await _onChanged?.call();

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
          for (final entry in _entries.values)
            if (entry.ownerId == ownerId) entry.toEntry(),
        ]..sort((a, b) {
          final byName = a.product.name.toLowerCase().compareTo(
            b.product.name.toLowerCase(),
          );
          return byName != 0 ? byName : a.id.value.compareTo(b.id.value);
        });
    return entries;
  }

  @override
  Future<InventoryEntry?> getEntry(
    OwnerId ownerId,
    InventoryEntryId entryId,
  ) async {
    final entry = _entries[entryId.value];
    if (entry == null || entry.ownerId != ownerId) return null;
    return entry.toEntry();
  }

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
  }) async {
    _lifecycle?.requireActive('inventory');
    _requirePositive(quantity);

    final key = (ownerId.value, operationId.value);
    final existing = _effects[key];
    if (existing != null) {
      final entryId = existing.lines.firstOrNull?.entryId;
      final entry = entryId == null ? null : _entries[entryId];
      if (entry != null) return entry.toEntry();
      return InventoryEntry(
        id: InventoryEntryId(entryId ?? 'unknown'),
        ownerId: ownerId,
        product: product,
        quantity: 0,
      );
    }

    final now = _clock.now().toUtc();
    final id = _allocateEntryId();
    final normalizedExpiry = expiryDate == null
        ? null
        : utcCalendarDay(expiryDate);
    final entry = _MutableEntry(
      id: id,
      ownerId: ownerId,
      product: product,
      quantity: quantity,
      expiryDate: normalizedExpiry,
      estimated: estimated && normalizedExpiry != null,
      estimatedFromHistory:
          estimated && estimatedFromHistory == true && normalizedExpiry != null
          ? true
          : null,
      registeredAt: (registeredAt ?? now).toUtc(),
      locationId: locationId,
      notes: notes,
      tags: List<String>.of(tags),
      createdAt: now,
      updatedAt: now,
    );
    _entries[id] = entry;
    _effects[key] = _MutableEffect(
      ownerId: ownerId.value,
      operationId: operationId.value,
      kind: 'add',
      lines: [
        LocalStockEffectLine(
          entryId: id,
          productId: product.productId.value,
          productName: product.name,
          quantity: quantity,
        ),
      ],
    );

    await _publish(
      StockAdded(
        eventId: operationId.value,
        ownerId: ownerId,
        occurredAt: (registeredAt ?? now).toUtc(),
        operationId: operationId,
        lines: [StockLine(product: product, quantity: quantity.toDouble())],
      ),
    );
    await _onChanged?.call();
    return entry.toEntry();
  }

  @override
  Future<StockOutcome> consumeEntry(
    OwnerId ownerId,
    InventoryEntryId entryId, {
    required int quantity,
    required OperationId operationId,
  }) => _changeEntry(
    ownerId,
    entryId,
    quantity: quantity,
    operationId: operationId,
    discard: false,
  );

  @override
  Future<StockOutcome> discardEntry(
    OwnerId ownerId,
    InventoryEntryId entryId, {
    required int quantity,
    required OperationId operationId,
  }) => _changeEntry(
    ownerId,
    entryId,
    quantity: quantity,
    operationId: operationId,
    discard: true,
  );

  Future<StockOutcome> _changeEntry(
    OwnerId ownerId,
    InventoryEntryId entryId, {
    required int quantity,
    required OperationId operationId,
    required bool discard,
  }) async {
    _lifecycle?.requireActive('inventory');
    _requirePositive(quantity);

    final key = (ownerId.value, operationId.value);
    if (_effects.containsKey(key)) {
      final existing = _entries[entryId.value];
      return StockOutcome(
        operationId: operationId,
        ownerId: ownerId,
        entries: [
          StockEntry(
            product:
                existing?.product ??
                const ProductSnapshot(
                  productId: ProductId('unknown'),
                  name: '',
                ),
            quantity: (existing?.quantity ?? 0).toDouble(),
            entryId: entryId,
          ),
        ],
        duplicate: true,
      );
    }

    final entry = _entries[entryId.value];
    if (entry == null || entry.ownerId != ownerId) {
      throw StateError(
        'No inventory entry ${entryId.value} for ${ownerId.value}',
      );
    }

    final taken = entry.quantity < quantity ? entry.quantity : quantity;
    final now = _clock.now().toUtc();
    entry
      ..quantity -= taken
      ..updatedAt = now;

    _effects[key] = _MutableEffect(
      ownerId: ownerId.value,
      operationId: operationId.value,
      kind: discard ? 'discard' : 'consume',
      lines: [
        LocalStockEffectLine(
          entryId: entryId.value,
          productId: entry.product.productId.value,
          productName: entry.product.name,
          quantity: taken,
        ),
      ],
    );

    final stockLine = StockLine(
      product: entry.product,
      quantity: taken.toDouble(),
    );
    await _publish(
      discard
          ? StockDiscarded(
              eventId: operationId.value,
              ownerId: ownerId,
              occurredAt: now,
              operationId: operationId,
              lines: [stockLine],
            )
          : StockConsumed(
              eventId: operationId.value,
              ownerId: ownerId,
              occurredAt: now,
              operationId: operationId,
              lines: [stockLine],
            ),
    );
    await _onChanged?.call();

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
  Future<void> deleteEntry(OwnerId ownerId, InventoryEntryId entryId) async {
    _lifecycle?.requireActive('inventory');
    final entry = _entries[entryId.value];
    if (entry != null && entry.ownerId == ownerId) {
      _entries.remove(entryId.value);
      await _onChanged?.call();
    }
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
    final normalized = _MutableEntry.fromEntry(entry);
    _entries[normalized.id] = normalized;
    await _onChanged?.call();
    return normalized.toEntry();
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
    if (entry == null || entry.ownerId != ownerId) {
      throw StateError(
        'No inventory entry ${entryId.value} for ${ownerId.value}',
      );
    }
    final normalized = expiryDate == null ? null : utcCalendarDay(expiryDate);
    entry
      ..expiryDate = normalized
      ..estimated = estimated && normalized != null
      ..estimatedFromHistory =
          estimated && estimatedFromHistory == true && normalized != null
          ? true
          : null
      ..updatedAt = _clock.now().toUtc();
    if (registeredAt != null) {
      entry.registeredAt = registeredAt.toUtc();
    }
    await _onChanged?.call();
    return entry.toEntry();
  }

  @override
  Future<InventoryEntry> moveEntry(
    OwnerId ownerId,
    InventoryEntryId entryId, {
    required String? locationId,
  }) async {
    _lifecycle?.requireActive('inventory');
    final entry = _entries[entryId.value];
    if (entry == null || entry.ownerId != ownerId) {
      throw StateError(
        'No inventory entry ${entryId.value} for ${ownerId.value}',
      );
    }
    entry
      ..locationId = locationId
      ..updatedAt = _clock.now().toUtc();
    await _onChanged?.call();
    return entry.toEntry();
  }

  String _allocateEntryId() {
    while (_entries.containsKey('inv-$_nextSeq')) {
      _nextSeq++;
    }
    return 'inv-${_nextSeq++}';
  }

  int _addUndated(
    OwnerId ownerId,
    ProductSnapshot product,
    int units,
    List<LocalStockEffectLine>? ledger,
  ) {
    final now = _clock.now().toUtc();
    var undated = _entriesOf(
      ownerId,
      product.productId,
    ).where((entry) => entry.expiryDate == null).firstOrNull;
    if (undated == null) {
      final id = 'p_${product.productId.value}';
      undated = _MutableEntry(
        id: _entries.containsKey(id) ? _allocateEntryId() : id,
        ownerId: ownerId,
        product: product,
        quantity: 0,
        registeredAt: now,
        createdAt: now,
        updatedAt: now,
      );
      _entries[undated.id] = undated;
    }
    undated
      ..quantity += units
      ..updatedAt = now;
    ledger?.add(
      LocalStockEffectLine(
        entryId: undated.id,
        productId: product.productId.value,
        productName: product.name,
        quantity: units,
      ),
    );
    return units;
  }

  int _removeSoonestFirst(
    OwnerId ownerId,
    ProductSnapshot product,
    int units,
    List<LocalStockEffectLine>? ledger,
  ) {
    final now = _clock.now().toUtc();
    final ordered = _entriesOf(ownerId, product.productId).toList()
      ..sort((a, b) {
        if (a.expiryDate == null && b.expiryDate == null) return 0;
        if (a.expiryDate == null) return 1;
        if (b.expiryDate == null) return -1;
        return a.expiryDate!.compareTo(b.expiryDate!);
      });

    var remaining = units;
    var taken = 0;
    for (final entry in ordered) {
      if (remaining <= 0) break;
      final take = entry.quantity < remaining ? entry.quantity : remaining;
      if (take > 0) {
        entry
          ..quantity -= take
          ..updatedAt = now;
        remaining -= take;
        taken += take;
        ledger?.add(
          LocalStockEffectLine(
            entryId: entry.id,
            productId: product.productId.value,
            productName: product.name,
            quantity: take,
          ),
        );
      }
    }
    return taken;
  }

  Iterable<_MutableEntry> _entriesOf(OwnerId ownerId, ProductId productId) =>
      _entries.values.where(
        (entry) =>
            entry.ownerId == ownerId && entry.product.productId == productId,
      );

  Future<void> _publishStockCommandEvent(
    StockCommand command,
    List<LocalStockEffectLine> ledger,
  ) async {
    final stockLines = <StockLine>[];
    for (final line in command.lines) {
      final applied = ledger
          .where((l) => l.productId == line.product.productId.value)
          .fold<int>(0, (total, l) => total + l.quantity);
      stockLines.add(
        StockLine(product: line.product, quantity: applied.toDouble()),
      );
    }
    final event = switch (command) {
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
    };
    await _publish(event);
  }

  Future<void> _publish(DomainEvent event) async {
    final bus = _bus;
    if (bus != null) {
      await bus.publish(event);
    }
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

class _MutableEntry {
  _MutableEntry({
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

  factory _MutableEntry.fromEntry(InventoryEntry entry) {
    final expiry = entry.expiryDate == null
        ? null
        : utcCalendarDay(entry.expiryDate!);
    return _MutableEntry(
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
      createdAt: entry.createdAt?.toUtc(),
      updatedAt: entry.updatedAt?.toUtc(),
    );
  }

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
  final DateTime? createdAt;
  DateTime? updatedAt;

  InventoryEntry toEntry() => InventoryEntry(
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
    tags: List.unmodifiable(tags),
    legacyProductId: legacyProductId,
    createdAt: createdAt,
    updatedAt: updatedAt,
  );
}

class _MutableEffect {
  _MutableEffect({
    required this.ownerId,
    required this.operationId,
    required this.kind,
    required this.lines,
    this.reverted = false,
  });

  final String ownerId;
  final String operationId;
  final String kind;
  final List<LocalStockEffectLine> lines;
  bool reverted;

  LocalStockEffect toSnapshot() => LocalStockEffect(
    ownerId: ownerId,
    operationId: operationId,
    kind: kind,
    lines: List.unmodifiable(lines),
    reverted: reverted,
  );
}
