import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:injectable/injectable.dart';

import '../../../contracts/domain_event.dart';
import '../../../contracts/domain_lifecycle.dart';
import '../../../contracts/ids.dart';
import '../../../contracts/product_snapshot.dart';
import '../../../contracts/stock_command.dart';
import '../../../contracts/stock_line.dart';
import '../../../contracts/stock_outcome.dart';
import '../../../platform/events/domain_event_bus.dart';
import '../../../platform/firestore/legacy_catalog_fallback.dart';
import '../../../platform/storage/domain_migration_markers.dart';
import '../../../platform/storage/local_key_value_store.dart';
import '../api.dart';
import 'inventory_migration.dart';

/// The [InventoryApi] adapter over Firestore (#712).
///
/// Storage is this file's private concern: one document per entry in
/// `owners/{ownerId}/inventory/{entryId}` — several entries of one product
/// coexist, each with its own quantity, expiry, location, and notes — and
/// the idempotency ledger of applied effects in
/// `owners/{ownerId}/effects/{operationId}`. Both paths are declared in
/// `specs/registries/domains.yaml` and guarded by `firestore.rules`.
///
/// Every command, entry change, and revert executes inside a Firestore
/// [Transaction], and calls for one owner serialize in-process (#731).
/// This SDK's transactions read documents only, so the owner's entry ids
/// are listed just before a transaction starts and every document the
/// change touches is re-read inside it; an entry another device creates in
/// between is simply not in the change's read set. The undated entry a
/// product-level add fills has the deterministic id `p_<productId>`, which
/// is always in the read set, so concurrent adds of the same new product
/// converge on one entry instead of two.
///
/// After a change commits and before the call returns, the matching
/// [DomainEvent] is published to the optional event bus (ADR 0013 D11); a
/// duplicate application and a revert of nothing publish nothing.
/// Quantities are whole units, because `firestore.rules` requires an int.
@LazySingleton(as: InventoryApi)
class FirestoreInventoryApi implements InventoryApi, InventoryEntryApi {
  FirestoreInventoryApi(
    this._firestore, {
    DomainEventBus? eventBus,
    DomainLifecycle? lifecycle,
    Clock? clock,
    LocalKeyValueStore? store,
  }) : _bus = eventBus,
       _lifecycle = lifecycle,
       _clock = clock ?? const Clock(),
       _store = store;

  final FirebaseFirestore _firestore;
  final DomainEventBus? _bus;
  final DomainLifecycle? _lifecycle;
  final Clock _clock;
  final LocalKeyValueStore? _store;

  /// Version of the inventory entry document shape.
  static const int schemaVersion = 1;

  /// Maximum ledger lines of one effect (`firestore.rules`).
  static const int _maxEffectLines = 100;

  /// Prefix of the deterministic id of a product's undated entry.
  static const String _undatedEntryPrefix = 'p_';

  /// Tails of the running changes, keyed by owner id.
  final Map<String, Future<void>> _running = {};

  @override
  Future<StockOutcome> applyStock(StockCommand command) {
    // A paused or disabled inventory rejects writes; reads keep working
    // (ADR 0008's inventoryData).
    _lifecycle?.requireActive('inventory');
    return _serialized(command.ownerId.value, () => _apply(command));
  }

  @override
  Future<RevertOutcome> revertEffect(OwnerId ownerId, OperationId operationId) {
    _lifecycle?.requireActive('inventory');
    return _serialized(ownerId.value, () => _revert(ownerId, operationId));
  }

  /// Runs the idempotent legacy migration (#712, D14); reads stay legal
  /// under a pause, and the migration itself only writes entries this
  /// owner still lacks.
  @override
  Future<int> migrateLegacyOwner(OwnerId ownerId) async {
    final report = await InventoryLegacyMigration(
      _firestore,
      store: _store,
    ).migrateOwner(ownerId);
    return report.entriesWritten;
  }

  @override
  Future<List<InventoryEntry>> listEntries(OwnerId ownerId) async {
    final snap = await _inventoryCollection(ownerId).get();
    final entries = [for (final doc in snap.docs) _entryOf(ownerId, doc)];
    entries.sort((a, b) {
      final byName = a.product.name.compareTo(b.product.name);
      return byName != 0 ? byName : a.id.value.compareTo(b.id.value);
    });
    return entries;
  }

  @override
  Future<InventoryEntry?> getEntry(
    OwnerId ownerId,
    InventoryEntryId entryId,
  ) async {
    final snap = await _entryRef(ownerId, entryId).get();
    return snap.exists ? _entryOf(ownerId, snap) : null;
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
  }) {
    _lifecycle?.requireActive('inventory');
    return _serialized(ownerId.value, () async {
      _requirePositive(quantity);
      final effectRef = _effectRef(ownerId, operationId);
      final entryId = InventoryEntryId(_inventoryCollection(ownerId).doc().id);
      final created = await _withCatalogIdFallback(
        ownerId,
        (catalogIdKey) => _firestore.runTransaction((tx) async {
          final effectSnap = await tx.get(effectRef);
          if (effectSnap.exists) {
            final existingId = _firstEntryId(effectSnap.data()?['lines']);
            return (duplicate: true, id: existingId);
          }
          final now = _nowIso();
          final doc = <String, dynamic>{
            'id': entryId.value,
            'ownerId': ownerId.value,
            'name': product.name,
            'quantity': quantity,
            'schemaVersion': schemaVersion,
            catalogIdKey: product.productId.value,
            'barcode': ?product.barcode,
            'category': ?product.category,
            'unit': ?product.unit,
            'expiryDate': ?(expiryDate == null
                ? null
                : _dateIso(utcCalendarDay(expiryDate))),
            if (estimated && expiryDate != null) 'estimated': true,
            if (estimated && estimatedFromHistory == true && expiryDate != null)
              'estimatedFromHistory': true,
            if (registeredAt != null) 'registeredAt': _dateIso(registeredAt),
            'locationId': ?locationId,
            'notes': ?notes,
            if (tags.isNotEmpty) 'tags': List<String>.of(tags),
            'createdAt': now,
            'updatedAt': now,
          };
          tx.set(_entryRef(ownerId, entryId), doc);
          tx.set(
            effectRef,
            _effectDoc(
              ownerId: ownerId,
              operationId: operationId,
              kind: 'add',
              quantity: quantity,
              lines: [_ledgerLine(entryId.value, product, quantity)],
            ),
          );
          return (duplicate: false, id: entryId.value);
        }),
      );

      if (created.duplicate) {
        // The first application owns the entry; report what it created. If
        // the entry was deleted since, it is reported empty, not recreated.
        final id = InventoryEntryId(created.id ?? entryId.value);
        final existing = await getEntry(ownerId, id);
        return existing ??
            InventoryEntry(
              id: id,
              ownerId: ownerId,
              product: product,
              quantity: 0,
            );
      }
      await _publish(
        () => StockAdded(
          eventId: operationId.value,
          ownerId: ownerId,
          occurredAt: _clock.now(),
          operationId: operationId,
          lines: [StockLine(product: product, quantity: quantity.toDouble())],
        ),
      );
      return InventoryEntry(
        id: entryId,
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
        createdAt: _clock.now().toUtc(),
        updatedAt: _clock.now().toUtc(),
      );
    });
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

  @override
  Future<void> deleteEntry(OwnerId ownerId, InventoryEntryId entryId) {
    _lifecycle?.requireActive('inventory');
    return _serialized(
      ownerId.value,
      () => _entryRef(ownerId, entryId).delete(),
    );
  }

  @override
  Future<InventoryEntry> restoreEntry(InventoryEntry entry) {
    _lifecycle?.requireActive('inventory');
    if (entry.quantity < 0) {
      throw ArgumentError.value(
        entry.quantity,
        'quantity',
        'Stock quantities must not be negative',
      );
    }
    return _serialized(entry.ownerId.value, () async {
      final now = _nowIso();
      final expiry = entry.expiryDate == null
          ? null
          : utcCalendarDay(entry.expiryDate!);
      return _withCatalogIdFallback(entry.ownerId, (catalogIdKey) async {
        final doc = <String, dynamic>{
          'id': entry.id.value,
          'ownerId': entry.ownerId.value,
          'name': entry.product.name,
          'quantity': entry.quantity,
          'schemaVersion': schemaVersion,
          catalogIdKey: entry.product.productId.value,
          'barcode': ?entry.product.barcode,
          'category': ?entry.product.category,
          'unit': ?entry.product.unit,
          'expiryDate': ?(expiry == null ? null : _dateIso(expiry)),
          if (entry.estimated && expiry != null) 'estimated': true,
          if (entry.estimated &&
              entry.estimatedFromHistory == true &&
              expiry != null)
            'estimatedFromHistory': true,
          if (entry.registeredAt != null)
            'registeredAt': _dateIso(entry.registeredAt!),
          'locationId': ?entry.locationId,
          'notes': ?entry.notes,
          if (entry.tags.isNotEmpty) 'tags': List<String>.of(entry.tags),
          'legacyProductId': ?entry.legacyProductId,
          'createdAt': entry.createdAt == null
              ? now
              : _dateIso(entry.createdAt!),
          'updatedAt': now,
        };
        await _entryRef(entry.ownerId, entry.id).set(doc);
        return _entryOfDoc(entry.ownerId, entry.id.value, doc);
      });
    });
  }

  @override
  Future<InventoryEntry> setEntryExpiry(
    OwnerId ownerId,
    InventoryEntryId entryId, {
    required DateTime? expiryDate,
    required bool estimated,
    bool? estimatedFromHistory,
    DateTime? registeredAt,
  }) {
    _lifecycle?.requireActive('inventory');
    return _serialized(ownerId.value, () async {
      final ref = _entryRef(ownerId, entryId);
      return _firestore.runTransaction((tx) async {
        final snap = await tx.get(ref);
        final data = snap.data();
        if (!snap.exists || data == null) {
          throw StateError(
            'No inventory entry ${entryId.value} for ${ownerId.value}',
          );
        }
        final doc = Map<String, dynamic>.of(data);
        if (expiryDate == null) {
          doc.remove('expiryDate');
        } else {
          doc['expiryDate'] = _dateIso(utcCalendarDay(expiryDate));
        }
        // An undated batch and a confirmed one carry no estimate markers.
        if (estimated && expiryDate != null) {
          doc['estimated'] = true;
          if (estimatedFromHistory == true) {
            doc['estimatedFromHistory'] = true;
          } else {
            doc.remove('estimatedFromHistory');
          }
        } else {
          doc.remove('estimated');
          doc.remove('estimatedFromHistory');
        }
        if (registeredAt != null) {
          doc['registeredAt'] = _dateIso(registeredAt);
        }
        doc['updatedAt'] = _nowIso();
        tx.set(ref, doc);
        return _entryOfDoc(ownerId, entryId.value, doc);
      });
    });
  }

  @override
  Future<InventoryEntry> moveEntry(
    OwnerId ownerId,
    InventoryEntryId entryId, {
    required String? locationId,
  }) {
    _lifecycle?.requireActive('inventory');
    return _serialized(ownerId.value, () async {
      final ref = _entryRef(ownerId, entryId);
      return _firestore.runTransaction((tx) async {
        final snap = await tx.get(ref);
        final data = snap.data();
        if (!snap.exists || data == null) {
          throw StateError(
            'No inventory entry ${entryId.value} for ${ownerId.value}',
          );
        }
        final doc = Map<String, dynamic>.of(data);
        if (locationId == null) {
          doc.remove('locationId');
        } else {
          doc['locationId'] = locationId;
        }
        doc['updatedAt'] = _nowIso();
        tx.set(ref, doc);
        return _entryOfDoc(ownerId, entryId.value, doc);
      });
    });
  }

  /// Consumes or discards up to [quantity] units of the one entry [entryId].
  Future<StockOutcome> _changeEntry(
    OwnerId ownerId,
    InventoryEntryId entryId, {
    required int quantity,
    required OperationId operationId,
    required bool discard,
  }) => _serialized(ownerId.value, () async {
    _requirePositive(quantity);
    final effectRef = _effectRef(ownerId, operationId);
    final entryRef = _entryRef(ownerId, entryId);
    final applied = await _firestore.runTransaction((tx) async {
      final effectSnap = await tx.get(effectRef);
      final entrySnap = await tx.get(entryRef);
      if (effectSnap.exists) {
        final data = entrySnap.data();
        return (
          duplicate: true,
          applied: 0,
          remaining: (data?['quantity'] as num?)?.toInt() ?? 0,
          product: data != null
              ? _productOf(entryId.value, data)
              : _productOfLedger(effectSnap.data()?['lines']),
        );
      }
      final data = entrySnap.data();
      if (data == null) {
        throw StateError(
          'No inventory entry ${entryId.value} for ${ownerId.value}',
        );
      }
      final state = _EntryState.fromSnap(entrySnap);
      final taken = state.removeUnits(quantity);
      final product = _productOf(entryId.value, data);
      tx.set(entryRef, state.doc);
      tx.set(
        effectRef,
        _effectDoc(
          ownerId: ownerId,
          operationId: operationId,
          kind: discard ? 'discard' : 'consume',
          quantity: taken,
          lines: [_ledgerLine(entryId.value, product, taken)],
        ),
      );
      return (
        duplicate: false,
        applied: taken,
        remaining: state.quantity,
        product: product,
      );
    });

    final outcome = StockOutcome(
      operationId: operationId,
      ownerId: ownerId,
      entries: [
        StockEntry(
          product: applied.product,
          quantity: applied.remaining.toDouble(),
          entryId: entryId,
        ),
      ],
      duplicate: applied.duplicate,
    );
    if (!applied.duplicate) {
      final line = StockLine(
        product: applied.product,
        quantity: applied.applied.toDouble(),
      );
      await _publish(
        () => discard
            ? StockDiscarded(
                eventId: operationId.value,
                ownerId: ownerId,
                occurredAt: _clock.now(),
                operationId: operationId,
                lines: [line],
              )
            : StockConsumed(
                eventId: operationId.value,
                ownerId: ownerId,
                occurredAt: _clock.now(),
                operationId: operationId,
                lines: [line],
              ),
      );
    }
    return outcome;
  });

  /// The owner's entry ids grouped by product, listed just before a
  /// transaction: the SDK's transactions read documents, not queries.
  Future<Map<String, List<String>>> _entryIdsByProduct(OwnerId ownerId) async {
    final snap = await _inventoryCollection(ownerId).get();
    final byProduct = <String, List<String>>{};
    for (final doc in snap.docs) {
      final data = doc.data();
      final productId =
          data['catalogId'] as String? ??
          data['catalogueId'] as String? ??
          data['legacyProductId'] as String?;
      if (productId != null) {
        byProduct.putIfAbsent(productId, () => []).add(doc.id);
      }
    }
    return byProduct;
  }

  /// Reads the state of every entry of [productId], plus its deterministic
  /// undated entry id, inside [tx]. The undated id is always read so a
  /// concurrent creation is part of the read set.
  Future<_ProductState> _readProduct(
    Transaction tx,
    OwnerId ownerId,
    String productId,
    ProductSnapshot? snapshot,
    List<String> listedIds, {
    String catalogIdKey = 'catalogId',
  }) async {
    final ids = <String>{...listedIds, '$_undatedEntryPrefix$productId'};
    final entries = <_EntryState>[];
    for (final id in ids) {
      final snap = await tx.get(_entryRef(ownerId, InventoryEntryId(id)));
      if (snap.exists) entries.add(_EntryState.fromSnap(snap));
    }
    return _ProductState(
      ownerId,
      productId,
      snapshot,
      entries,
      (id) => _entryRef(ownerId, InventoryEntryId(id)),
      catalogIdKey: catalogIdKey,
    );
  }

  Future<StockOutcome> _apply(StockCommand command) async {
    final quantities = [
      for (final line in command.lines) _requireWholePositive(line.quantity),
    ];
    final effectRef = _effectRef(command.ownerId, command.operationId);
    final listed = await _entryIdsByProduct(command.ownerId);
    final appliedPerLine = <double>[];
    final outcome = await _withCatalogIdFallback(command.ownerId, (
      catalogIdKey,
    ) async {
      appliedPerLine.clear();
      return _firestore.runTransaction((tx) async {
        // Firestore transactions require all reads before any writes.
        final effectSnap = await tx.get(effectRef);
        final states = <String, _ProductState>{};
        for (final line in command.lines) {
          final productId = line.product.productId.value;
          if (!states.containsKey(productId)) {
            states[productId] = await _readProduct(
              tx,
              command.ownerId,
              productId,
              line.product,
              listed[productId] ?? const [],
              catalogIdKey: catalogIdKey,
            );
          }
        }

        if (effectSnap.exists) {
          return (
            duplicate: true,
            entries: [
              for (final line in command.lines)
                StockEntry(
                  product: line.product,
                  quantity: states[line.product.productId.value]!.total
                      .toDouble(),
                ),
            ],
          );
        }

        final ledgerLines = <Map<String, dynamic>>[];
        final outcomeEntries = <StockEntry>[];
        for (var i = 0; i < command.lines.length; i++) {
          final line = command.lines[i];
          final state = states[line.product.productId.value]!;
          final touched = command is AddStockCommand
              ? state.add(quantities[i])
              : state.remove(quantities[i]);
          ledgerLines.addAll([
            for (final (entry, quantity) in touched)
              _ledgerLine(entry.id, line.product, quantity),
          ]);
          appliedPerLine.add(
            touched.fold<double>(0, (total, taken) => total + taken.$2),
          );
          outcomeEntries.add(
            StockEntry(product: line.product, quantity: state.total.toDouble()),
          );
        }
        if (ledgerLines.length > _maxEffectLines) {
          throw ArgumentError.value(
            ledgerLines.length,
            'lines',
            'A stock effect touches at most $_maxEffectLines entries '
                '(firestore.rules)',
          );
        }
        for (final state in states.values) {
          state.write(tx);
        }
        tx.set(
          effectRef,
          _effectDoc(
            ownerId: command.ownerId,
            operationId: command.operationId,
            kind: command.type,
            quantity: appliedPerLine.fold<int>(
              0,
              (total, applied) => total + applied.toInt(),
            ),
            lines: ledgerLines,
          ),
        );
        return (duplicate: false, entries: outcomeEntries);
      });
    });

    final result = StockOutcome(
      operationId: command.operationId,
      ownerId: command.ownerId,
      entries: outcome.entries,
      duplicate: outcome.duplicate,
    );
    if (outcome.duplicate) return result;
    await _publishStockEvent(command, appliedPerLine);
    return result;
  }

  Future<RevertOutcome> _revert(
    OwnerId ownerId,
    OperationId operationId,
  ) async {
    final effectRef = _effectRef(ownerId, operationId);
    final listed = await _entryIdsByProduct(ownerId);
    final result = await _withCatalogIdFallback(
      ownerId,
      (catalogIdKey) => _firestore.runTransaction((tx) async {
        final effect = await tx.get(effectRef);
        final data = effect.data();
        if (!effect.exists || data == null || data['revertedAt'] != null) {
          return (reverted: false, shortfall: 0, kind: null);
        }

        final kind = data['kind'];
        if (kind != 'add' && kind != 'consume' && kind != 'discard') {
          throw FormatException(
            'Invalid stock effect kind "$kind" for ${operationId.value}',
          );
        }
        final parsedLines = _parseLedgerLines(data['lines'], operationId);

        // Read every affected entry before applying any transaction writes.
        final entriesById = <String, _EntryState?>{};
        final products = <String, _ProductState>{};
        for (final line in parsedLines) {
          if (line.entryId != null) {
            if (!entriesById.containsKey(line.entryId)) {
              final snap = await tx.get(
                _entryRef(ownerId, InventoryEntryId(line.entryId!)),
              );
              entriesById[line.entryId!] = snap.exists
                  ? _EntryState.fromSnap(snap)
                  : null;
            }
            continue;
          }
          // A ledger line without an entry id predates #712; it names a
          // product, so the revert routes through that product's entries.
          if (!products.containsKey(line.productId)) {
            products[line.productId] = await _readProduct(
              tx,
              ownerId,
              line.productId,
              ProductSnapshot(
                productId: ProductId(line.productId),
                name: line.name ?? line.productId,
              ),
              listed[line.productId] ?? const [],
              catalogIdKey: catalogIdKey,
            );
          }
        }

        final isAdd = kind == 'add';
        var shortfall = 0;
        for (final line in parsedLines) {
          if (line.entryId != null) {
            final state = entriesById[line.entryId!];
            if (state == null) {
              // The entry is gone: its units are unrestorable (D6).
              shortfall += line.quantity;
            } else if (isAdd) {
              shortfall += line.quantity - state.removeUnits(line.quantity);
            } else {
              state.addUnits(line.quantity);
            }
            continue;
          }
          final state = products[line.productId]!;
          if (isAdd) {
            final removed = state
                .remove(line.quantity)
                .fold<int>(0, (total, taken) => total + taken.$2);
            shortfall += line.quantity - removed;
          } else {
            state.add(line.quantity);
          }
        }
        for (final state in entriesById.values) {
          state?.write(tx);
        }
        for (final state in products.values) {
          state.write(tx);
        }
        tx.update(effectRef, {
          'revertedAt': FieldValue.serverTimestamp(),
          'revertShortfall': shortfall,
        });
        return (reverted: true, shortfall: shortfall, kind: kind);
      }),
    );

    final outcome = RevertOutcome(
      operationId: operationId,
      ownerId: ownerId,
      reverted: result.reverted,
      shortfall: result.shortfall,
    );
    if (!result.reverted) return outcome;
    await _publish(
      () => StockEffectReverted(
        eventId: 'revert-${operationId.value}',
        ownerId: ownerId,
        occurredAt: _clock.now(),
        operationId: operationId,
        effect: StockEffectKind.values.byName(result.kind!),
        shortfall: result.shortfall,
      ),
    );
    return outcome;
  }

  /// Publishes the event matching [command] after it committed, with the
  /// quantity each line actually applied.
  Future<void> _publishStockEvent(
    StockCommand command,
    List<double> appliedPerLine,
  ) async {
    final lines = [
      for (var i = 0; i < command.lines.length; i++)
        StockLine(
          product: command.lines[i].product,
          quantity: appliedPerLine[i],
        ),
    ];
    await _publish(
      () => switch (command) {
        AddStockCommand() => StockAdded(
          eventId: command.operationId.value,
          ownerId: command.ownerId,
          occurredAt: command.occurredAt,
          operationId: command.operationId,
          lines: lines,
        ),
        ConsumeStockCommand() => StockConsumed(
          eventId: command.operationId.value,
          ownerId: command.ownerId,
          occurredAt: command.occurredAt,
          operationId: command.operationId,
          lines: lines,
        ),
        DiscardStockCommand() => StockDiscarded(
          eventId: command.operationId.value,
          ownerId: command.ownerId,
          occurredAt: command.occurredAt,
          operationId: command.operationId,
          lines: lines,
        ),
      },
    );
  }

  /// Retries a legacy write and clears the catalog-path marker so the next
  /// sign-in migrates the created `catalogueId` field.
  Future<T> _withCatalogIdFallback<T>(
    OwnerId ownerId,
    Future<T> Function(String catalogIdKey) op,
  ) => withLegacyCatalogIdFallback(
    op,
    onLegacyWrite: () => clearCatalogPathMarker(_store, ownerId),
  );

  /// Runs [change] after every earlier change of the same owner finished,
  /// whether it succeeded or failed.
  Future<T> _serialized<T>(String ownerId, Future<T> Function() change) {
    final previous = _running[ownerId] ?? Future<void>.value();
    final result = previous.then((_) => change());
    final tail = result.then<void>((_) {}, onError: (_) {});
    _running[ownerId] = tail;
    tail.whenComplete(() {
      if (identical(_running[ownerId], tail)) _running.remove(ownerId);
    });
    return result;
  }

  /// Publishes [event] to the bus, when one is wired, and awaits it: the
  /// bus is fail-soft, so a failing recorder never fails this domain.
  Future<void> _publish(DomainEvent Function() event) async {
    final bus = _bus;
    if (bus == null) return;
    await bus.publish(event());
  }

  CollectionReference<Map<String, dynamic>> _inventoryCollection(
    OwnerId ownerId,
  ) => _firestore
      .collection('owners')
      .doc(ownerId.value)
      .collection('inventory');

  DocumentReference<Map<String, dynamic>> _entryRef(
    OwnerId ownerId,
    InventoryEntryId entryId,
  ) => _inventoryCollection(ownerId).doc(entryId.value);

  DocumentReference<Map<String, dynamic>> _effectRef(
    OwnerId ownerId,
    OperationId operationId,
  ) => _firestore
      .collection('owners')
      .doc(ownerId.value)
      .collection('effects')
      .doc(operationId.value);

  /// The ledger document of one applied effect (`firestore.rules`).
  Map<String, dynamic> _effectDoc({
    required OwnerId ownerId,
    required OperationId operationId,
    required String kind,
    required int quantity,
    required List<Map<String, dynamic>> lines,
  }) => {
    'id': operationId.value,
    'ownerId': ownerId.value,
    'operationId': operationId.value,
    'kind': kind,
    'appliedAt': FieldValue.serverTimestamp(),
    'quantity': quantity,
    'lines': lines,
  };

  Map<String, dynamic> _ledgerLine(
    String entryId,
    ProductSnapshot product,
    int quantity,
  ) => {
    'entryId': entryId,
    'productId': product.productId.value,
    'name': product.name,
    'quantity': quantity,
  };

  String _nowIso() => _clock.now().toUtc().toIso8601String();

  InventoryEntry _entryOf(
    OwnerId ownerId,
    DocumentSnapshot<Map<String, dynamic>> snap,
  ) => _entryOfDoc(ownerId, snap.id, snap.data()!);

  /// The entry one stored document holds, defensively parsed.
  InventoryEntry _entryOfDoc(
    OwnerId ownerId,
    String entryId,
    Map<String, dynamic> data,
  ) {
    return InventoryEntry(
      id: InventoryEntryId(entryId),
      ownerId: ownerId,
      product: _productOf(entryId, data),
      quantity: (data['quantity'] as num?)?.toInt() ?? 0,
      expiryDate: _parseDate(data['expiryDate']),
      estimated: data['estimated'] == true,
      estimatedFromHistory: data['estimatedFromHistory'] == true ? true : null,
      registeredAt: _parseDate(data['registeredAt']),
      locationId: data['locationId'] as String?,
      notes: data['notes'] as String?,
      tags: [
        for (final tag in data['tags'] as List? ?? const [])
          if (tag is String) tag,
      ],
      legacyProductId: data['legacyProductId'] as String?,
      createdAt: _parseDate(data['createdAt']),
      updatedAt: _parseDate(data['updatedAt']),
    );
  }

  /// The snapshot an entry doc embeds: the catalog id, or the legacy
  /// product id, or the entry itself, so a deleted product never blanks an
  /// entry (#712 AC 2).
  ProductSnapshot _productOf(String entryId, Map<String, dynamic> data) {
    final productId =
        data['catalogId'] as String? ??
        data['catalogueId'] as String? ??
        data['legacyProductId'] as String? ??
        entryId;
    return ProductSnapshot(
      productId: ProductId(productId),
      name: data['name'] as String? ?? '',
      barcode: data['barcode'] as String?,
      category: data['category'] as String?,
      unit: data['unit'] as String?,
    );
  }

  /// The snapshot a pre-#712 ledger line names, for a duplicate whose entry
  /// is gone.
  ProductSnapshot _productOfLedger(Object? rawLines) {
    final line = rawLines is List && rawLines.isNotEmpty
        ? rawLines.first
        : null;
    if (line is Map) {
      return ProductSnapshot(
        productId: ProductId(line['productId'] as String? ?? ''),
        name: line['name'] as String? ?? '',
      );
    }
    return const ProductSnapshot(productId: ProductId('unknown'), name: '');
  }

  /// The first entry id a ledger recorded, for a duplicate's lookup.
  String? _firstEntryId(Object? rawLines) {
    if (rawLines is! List || rawLines.isEmpty) return null;
    final line = rawLines.first;
    return line is Map ? line['entryId'] as String? : null;
  }
}

/// Validates and parses the `lines` list of a persisted stock effect
/// document.
///
/// Firestore security rules cannot iterate list elements, so defensive
/// validation lives here before any revert write happens. A line of a
/// pre-#712 effect names a product only; a line of #712 also names the
/// entry it touched.
List<_LedgerLine> _parseLedgerLines(Object? rawLines, OperationId operationId) {
  if (rawLines is! List) {
    throw FormatException(
      'Invalid stock effect lines for ${operationId.value}: expected a list',
    );
  }
  final parsed = <_LedgerLine>[];
  for (var i = 0; i < rawLines.length; i++) {
    final entry = rawLines[i];
    if (entry is! Map) {
      throw FormatException(
        'Invalid stock effect line $i for ${operationId.value}: expected a map',
      );
    }
    final productId = entry['productId'];
    final quantity = entry['quantity'];
    final entryId = entry['entryId'];
    if (productId is! String || productId.isEmpty) {
      throw FormatException(
        'Invalid stock effect line $i productId for ${operationId.value}',
      );
    }
    if (entryId != null && (entryId is! String || entryId.isEmpty)) {
      throw FormatException(
        'Invalid stock effect line $i entryId for ${operationId.value}',
      );
    }
    if (quantity is! num ||
        !quantity.isFinite ||
        quantity < 0 ||
        quantity != quantity.truncateToDouble()) {
      throw FormatException(
        'Invalid stock effect line $i quantity for ${operationId.value}',
      );
    }
    parsed.add(
      _LedgerLine(
        entryId: entryId as String?,
        productId: productId,
        name: entry['name'] as String?,
        quantity: quantity.toInt(),
      ),
    );
  }
  return parsed;
}

/// One validated line of an effect's ledger.
final class _LedgerLine {
  const _LedgerLine({
    required this.entryId,
    required this.productId,
    required this.name,
    required this.quantity,
  });

  /// The entry the line touched; null in a pre-#712 ledger.
  final String? entryId;
  final String productId;
  final String? name;
  final int quantity;
}

int _requireWholePositive(double quantity) {
  if (!quantity.isFinite ||
      quantity <= 0 ||
      quantity != quantity.truncateToDouble()) {
    throw ArgumentError.value(
      quantity,
      'quantity',
      'Inventory quantities are positive whole units',
    );
  }
  return quantity.toInt();
}

void _requirePositive(int quantity) {
  if (quantity <= 0) {
    throw ArgumentError.value(
      quantity,
      'quantity',
      'Inventory quantities are positive whole units',
    );
  }
}

String _dateIso(DateTime date) => date.toUtc().toIso8601String();

DateTime? _parseDate(Object? value) => switch (value) {
  Timestamp t => t.toDate().toUtc(),
  DateTime d => d.toUtc(),
  String s => DateTime.tryParse(s)?.toUtc(),
  _ => null,
};

/// The state of one inventory entry document, held while a change runs.
final class _EntryState {
  _EntryState._(this.ref, this.exists, this.doc);

  factory _EntryState.fromSnap(DocumentSnapshot<Map<String, dynamic>> snap) =>
      _EntryState._(
        snap.reference,
        true,
        Map<String, dynamic>.of(snap.data()!),
      );

  factory _EntryState.create(
    DocumentReference<Map<String, dynamic>> ref,
    Map<String, dynamic> doc,
  ) => _EntryState._(ref, false, doc);

  final DocumentReference<Map<String, dynamic>> ref;

  /// Whether the document already exists in Firestore.
  final bool exists;
  Map<String, dynamic> doc;

  bool _changed = false;

  /// The entry's own id.
  String get id => doc['id'] as String? ?? ref.id;

  /// The quantity held now; never negative.
  int get quantity => (doc['quantity'] as num?)?.toInt() ?? 0;

  /// The entry's name, as stored.
  String get name => doc['name'] as String? ?? '';

  /// When this batch expires, when it is dated.
  DateTime? get expiryDate => _parseDate(doc['expiryDate']);

  /// Puts [units] in.
  void addUnits(int units) {
    if (units <= 0) return;
    doc['quantity'] = quantity + units;
    _touch();
  }

  /// Takes up to [units] out and returns how much was taken.
  int removeUnits(int units) {
    final taken = math.min(units, quantity);
    if (taken <= 0) return 0;
    doc['quantity'] = quantity - taken;
    _touch();
    return taken;
  }

  /// Adds this state's pending write to [tx], when there is one.
  void write(Transaction tx) {
    if (!_changed) return;
    tx.set(ref, doc);
  }

  void _touch() {
    doc['updatedAt'] = FieldValue.serverTimestamp();
    _changed = true;
  }
}

/// The entries of one product, held while a product-level change runs.
///
/// An addition fills the product's undated entry, creating it with the
/// deterministic id `p_<productId>` when it does not exist; a removal takes
/// the soonest-expiring entries first and then the undated pool, and never
/// goes below zero.
final class _ProductState {
  _ProductState(
    this.ownerId,
    this.productId,
    this.snapshot,
    this.entries,
    this._refOf, {
    this.catalogIdKey = 'catalogId',
  });

  final OwnerId ownerId;
  final String productId;

  /// The line's product copy, used only when the undated entry is created.
  final ProductSnapshot? snapshot;
  final List<_EntryState> entries;
  final DocumentReference<Map<String, dynamic>> Function(String entryId) _refOf;

  /// The product reference key accepted by the deployed rules.
  final String catalogIdKey;

  /// The quantity in stock now.
  int get total =>
      entries.fold<int>(0, (total, entry) => total + entry.quantity);

  /// Puts [units] into the undated entry, creating it when missing, and
  /// returns the entry it touched with what it put in.
  List<(_EntryState, int)> add(int units) {
    if (units <= 0) return const [];
    var undated = _undated;
    if (undated == null) {
      final id = 'p_$productId';
      final product = snapshot!;
      undated = _EntryState.create(_refOf(id), {
        'id': id,
        'ownerId': ownerId.value,
        'name': product.name,
        'quantity': 0,
        'schemaVersion': FirestoreInventoryApi.schemaVersion,
        catalogIdKey: productId,
        if (product.barcode != null) 'barcode': product.barcode,
        if (product.category != null) 'category': product.category,
        if (product.unit != null) 'unit': product.unit,
        'createdAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
      });
      entries.add(undated);
    }
    undated.addUnits(units);
    return [(undated, units)];
  }

  /// Takes up to [units] out, soonest-expiring first and then undated, and
  /// returns each entry it touched, with what it took from that entry.
  List<(_EntryState, int)> remove(int units) {
    if (units <= 0 || total <= 0) return const [];
    final soonestFirst = [...entries]
      ..sort((a, b) {
        if (a.expiryDate == null && b.expiryDate == null) return 0;
        if (a.expiryDate == null) return 1;
        if (b.expiryDate == null) return -1;
        return a.expiryDate!.compareTo(b.expiryDate!);
      });
    var remaining = units;
    final touched = <(_EntryState, int)>[];
    for (final entry in soonestFirst) {
      if (remaining <= 0) break;
      final taken = entry.removeUnits(remaining);
      if (taken <= 0) continue;
      touched.add((entry, taken));
      remaining -= taken;
    }
    return touched;
  }

  /// Adds every pending write of every changed entry to [tx].
  void write(Transaction tx) {
    for (final entry in entries) {
      entry.write(tx);
    }
  }

  _EntryState? get _undated {
    for (final entry in entries) {
      if (entry.expiryDate == null) return entry;
    }
    return null;
  }
}
