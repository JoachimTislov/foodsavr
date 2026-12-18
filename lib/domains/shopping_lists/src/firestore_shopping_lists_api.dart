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
import '../../inventory/api.dart';
import '../api.dart';
import 'pending_outbox.dart';
import 'shopping_migration.dart';

/// The [ShoppingListsApi] adapter over Firestore (#712).
///
/// Storage is this file's private concern: one document per entry in
/// `owners/{ownerId}/shopping/{entryId}`, as declared in
/// `specs/registries/domains.yaml` and guarded by `firestore.rules`. An
/// entry embeds its product facts, so a deleted catalog product never
/// blanks it (#712 AC 2); a free-text entry stores its name alone.
///
/// Buying is a command to `inventory`, never a stock write here:
/// [markBought] persists the operation id on the entry first, then applies
/// `AddStockCommand` under it, so a retry — after a crash or a double tap —
/// reuses the id, is answered `duplicate: true`, and creates exactly one
/// inventory entry (#712). The matching [ItemBought] is published after
/// the command applied, never on a duplicate; a rejection publishes
/// [ItemBuyRejected] and rethrows. A paused inventory queues the buy in the
/// `owners/{ownerId}/pending` outbox instead (D8): create-only, applied
/// once by [PendingOutboxApi.replayPending] when inventory resumes, and
/// canceled by [revertBuy] deleting it before that. [revertBuy] reverts an
/// applied effect and provisions the next buy's operation id, so buying
/// again after a revert adds fresh stock instead of colliding with the
/// reverted ledger entry.
///
/// Calls for one owner serialize in-process (#731).
@LazySingleton(as: ShoppingListsApi)
class FirestoreShoppingListsApi implements ShoppingListsApi, PendingOutboxApi {
  FirestoreShoppingListsApi(
    this._firestore,
    this._inventory, {
    DomainEventBus? eventBus,
    DomainLifecycle? lifecycle,
    PendingOutboxTracker? outboxTracker,
    Clock? clock,
  }) : _bus = eventBus,
       _lifecycle = lifecycle,
       _outboxTracker = outboxTracker,
       _clock = clock ?? const Clock();

  final FirebaseFirestore _firestore;
  final InventoryApi _inventory;
  final DomainEventBus? _bus;
  final DomainLifecycle? _lifecycle;
  final PendingOutboxTracker? _outboxTracker;
  final Clock _clock;

  /// Version of the shopping entry document shape.
  static const int schemaVersion = 1;

  /// The prefix of the deterministic operation id of an entry's first buy.
  static const String _buyPrefix = 'buy:';

  /// The prefix of a free-text entry's synthetic product id.
  static const String freeTextPrefix = 'text:';

  /// Tails of the running changes, keyed by owner id.
  final Map<String, Future<void>> _running = {};

  @override
  Future<List<ShoppingListEntry>> listEntries(
    OwnerId ownerId, {
    String? listId,
  }) async {
    final snap = await _collection(ownerId).get();
    return [
      for (final doc in snap.docs)
        if (listId == null || doc.data()['listId'] == listId)
          _entryOf(ownerId, doc),
    ]..sort((a, b) {
      final byList = a.listId.compareTo(b.listId);
      final byName = a.product.name.compareTo(b.product.name);
      return byList != 0
          ? byList
          : (byName != 0 ? byName : a.id.value.compareTo(b.id.value));
    });
  }

  @override
  Future<ShoppingListEntry?> getEntry(
    OwnerId ownerId,
    ListEntryId entryId,
  ) async {
    final snap = await _entryRef(ownerId, entryId).get();
    return snap.exists ? _entryOf(ownerId, snap) : null;
  }

  @override
  Future<ShoppingListEntry> addEntry(
    OwnerId ownerId, {
    required String listId,
    required ProductSnapshot product,
    int quantity = 1,
    String? notes,
  }) => _serialized(ownerId.value, () async {
    _requireListId(listId);
    _requireQuantity(quantity);
    return _create(
      ownerId,
      listId: listId,
      name: product.name,
      quantity: quantity,
      notes: notes,
      product: product,
    );
  });

  @override
  Future<ShoppingListEntry> addFreeTextEntry(
    OwnerId ownerId, {
    required String listId,
    required String name,
    int quantity = 1,
    String? notes,
  }) => _serialized(ownerId.value, () async {
    _requireListId(listId);
    _requireQuantity(quantity);
    _requireName(name);
    return _create(
      ownerId,
      listId: listId,
      name: name,
      quantity: quantity,
      notes: notes,
    );
  });

  @override
  Future<ShoppingListEntry> updateEntry(ShoppingListEntry entry) =>
      _serialized(entry.ownerId.value, () async {
        final ref = _entryRef(entry.ownerId, entry.id);
        final existing = await ref.get();
        if (!existing.exists) {
          throw StateError(
            'No shopping entry ${entry.id.value} for '
            '${entry.ownerId.value}',
          );
        }
        final now = _nowIso();
        await _setEntryWithCatalogIdFallback(ref, {
          ..._entryDoc(entry),
          'createdAt':
              existing.data()?['createdAt'] as String? ??
              entry.createdAt?.toUtc().toIso8601String() ??
              now,
          'updatedAt': now,
        });
        return (await getEntry(entry.ownerId, entry.id))!;
      });

  @override
  Future<void> removeEntry(OwnerId ownerId, ListEntryId entryId) =>
      _serialized(ownerId.value, () => _entryRef(ownerId, entryId).delete());

  @override
  Future<BuyEntryOutcome> markBought(
    OwnerId ownerId,
    ListEntryId entryId, {
    OperationId? operationId,
  }) => _serialized(ownerId.value, () async {
    final ref = _entryRef(ownerId, entryId);
    final snap = await ref.get();
    final data = snap.data();
    if (!snap.exists || data == null) {
      throw StateError(
        'No shopping entry ${entryId.value} for ${ownerId.value}',
      );
    }
    var entry = _entryOf(ownerId, snap);
    final operation =
        operationId ??
        entry.pendingOperationId ??
        OperationId('$_buyPrefix${entryId.value}');

    // Persist the operation before the stock command runs, so a retry
    // after a crash reuses it and adds stock exactly once (#712).
    if (entry.pendingOperationId != operation) {
      await ref.update({
        'pendingOperationId': operation.value,
        'updatedAt': _nowIso(),
      });
    }
    final lines = [
      StockLine(product: entry.product, quantity: entry.quantity.toDouble()),
    ];

    // A paused inventory answers nothing: the buy queues in the outbox
    // instead, either by its own mode or by the inventory's rejection (D8).
    if (_lifecycle?.isPaused('inventory') ?? false) {
      return _queuePausedBuy(ownerId, entryId, ref, entry, operation, lines);
    }

    final StockOutcome outcome;
    try {
      outcome = await _inventory.applyStock(
        AddStockCommand(
          operationId: operation,
          ownerId: ownerId,
          lines: lines,
          occurredAt: _clock.now(),
        ),
      );
    } on DomainPausedException {
      return _queuePausedBuy(ownerId, entryId, ref, entry, operation, lines);
    } on Object {
      await _publish(
        () => ItemBuyRejected(
          eventId: '${operation.value}:rejected',
          ownerId: ownerId,
          occurredAt: _clock.now(),
          listEntryId: entryId,
          line: lines.single,
        ),
      );
      rethrow;
    }

    // A completed buy's retry changes nothing: not even its timestamps.
    final completed = entry.checked && entry.pendingOperationId == operation;
    if (!completed || !outcome.duplicate) {
      final boughtAt = _nowIso();
      await ref.update({
        'checked': true,
        'boughtAt': boughtAt,
        'pendingOperationId': operation.value,
        'updatedAt': boughtAt,
      });
      entry = _entryOf(ownerId, await ref.get());
    }
    if (!outcome.duplicate) {
      await _publish(
        () => ItemBought(
          eventId: operation.value,
          ownerId: ownerId,
          occurredAt: _clock.now(),
          listEntryId: entryId,
          line: lines.single,
        ),
      );
    }
    return BuyEntryOutcome(
      entry: entry,
      stockOutcome: outcome,
      duplicate: outcome.duplicate,
    );
  });

  @override
  Future<RevertOutcome> revertBuy(OwnerId ownerId, ListEntryId entryId) =>
      _serialized(ownerId.value, () async {
        final ref = _entryRef(ownerId, entryId);
        final snap = await ref.get();
        final data = snap.data();
        if (!snap.exists || data == null) {
          throw StateError(
            'No shopping entry ${entryId.value} for ${ownerId.value}',
          );
        }
        final entry = _entryOf(ownerId, snap);
        final operation =
            entry.pendingOperationId ??
            OperationId('$_buyPrefix${entryId.value}');
        final pendingRef = _pendingRef(ownerId, operation);
        if (await pendingRef.get().then((doc) => doc.exists)) {
          // The buy never reached inventory: the cancel is the delete of
          // its queued operation, and no stock effect is reverted (D8).
          await pendingRef.delete();
          await ref.update({
            'checked': false,
            'boughtAt': FieldValue.delete(),
            'pendingOperationId': _nextOperationId(operation).value,
            'updatedAt': _nowIso(),
          });
          return RevertOutcome(
            operationId: operation,
            ownerId: ownerId,
            reverted: true,
          );
        }
        final outcome = await _inventory.revertEffect(ownerId, operation);
        if (entry.checked || outcome.reverted) {
          // The entry goes back to its list, and the next buy starts a
          // fresh operation: the reverted effect must not absorb it.
          await ref.update({
            'checked': false,
            'boughtAt': FieldValue.delete(),
            'pendingOperationId': _nextOperationId(operation).value,
            'updatedAt': _nowIso(),
          });
        }
        return outcome;
      });

  @override
  Future<List<PendingBuyOperation>> listPending(OwnerId ownerId) async {
    final snap = await _pendingCollection(ownerId).orderBy('createdAt').get();
    return [for (final doc in snap.docs) pendingOperationOf(ownerId, doc)];
  }

  /// Runs the idempotent legacy migration (#712, D14); reads stay legal
  /// under a pause, and the migration itself only writes entries this
  /// owner still lacks.
  @override
  Future<int> migrateLegacyOwner(OwnerId ownerId) async {
    final report = await ShoppingLegacyMigration(
      _firestore,
    ).migrateOwner(ownerId);
    return report.entriesWritten;
  }

  @override
  Future<int> replayPending(OwnerId ownerId) =>
      _serialized(ownerId.value, () async {
        var replayed = 0;
        for (final operation in await listPending(ownerId)) {
          final StockOutcome outcome;
          try {
            outcome = await _inventory.applyStock(
              AddStockCommand(
                operationId: operation.operationId,
                ownerId: ownerId,
                lines: operation.lines,
                occurredAt: _clock.now(),
              ),
            );
          } on DomainPausedException {
            // Still paused: the rest stays queued for the next replay.
            return replayed;
          }
          // Applied or already applied before the pause: either way the
          // document is consumed, exactly once.
          await _pendingRef(ownerId, operation.operationId).delete();
          replayed++;
          if (!outcome.duplicate) {
            await _completeReplayedBuy(ownerId, operation);
            for (var i = 0; i < operation.lines.length; i++) {
              await _publish(
                () => ItemBought(
                  eventId: i == 0
                      ? operation.operationId.value
                      : '${operation.operationId.value}:$i',
                  ownerId: ownerId,
                  occurredAt: _clock.now(),
                  listEntryId: operation.listEntryId,
                  line: operation.lines[i],
                ),
              );
            }
          }
        }
        return replayed;
      });

  /// Queues [operation] for [entryId] in the outbox: create-only, so a
  /// retry finds its document and queues nothing again; the entry is
  /// checked off under the operation that will apply it (D8).
  Future<BuyEntryOutcome> _queuePausedBuy(
    OwnerId ownerId,
    ListEntryId entryId,
    DocumentReference<Map<String, dynamic>> ref,
    ShoppingListEntry entry,
    OperationId operation,
    List<StockLine> lines,
  ) async {
    final pendingRef = _pendingRef(ownerId, operation);
    final alreadyQueued = (await pendingRef.get()).exists;
    if (!alreadyQueued) {
      await pendingRef.set(
        pendingOperationDoc(
          operationId: operation,
          ownerId: ownerId,
          listEntryId: entryId,
          lines: lines,
        ),
      );
    }
    _outboxTracker?.track(ownerId);
    if (!entry.checked || entry.pendingOperationId != operation) {
      await ref.update({
        'checked': true,
        'pendingOperationId': operation.value,
        'updatedAt': _nowIso(),
      });
      entry = _entryOf(ownerId, await ref.get());
    }
    return BuyEntryOutcome(
      entry: entry,
      stockOutcome: null,
      duplicate: alreadyQueued,
      queued: true,
    );
  }

  /// Marks the entry of a replayed buy as bought, when it still carries
  /// the replayed operation.
  Future<void> _completeReplayedBuy(
    OwnerId ownerId,
    PendingBuyOperation operation,
  ) async {
    final ref = _entryRef(ownerId, operation.listEntryId);
    final snap = await ref.get();
    if (!snap.exists) return;
    if (_entryOf(ownerId, snap).pendingOperationId != operation.operationId) {
      return;
    }
    final now = _nowIso();
    await ref.update({'boughtAt': now, 'updatedAt': now});
  }

  /// Creates the entry document and returns the stored entry.
  Future<ShoppingListEntry> _create(
    OwnerId ownerId, {
    required String listId,
    required String name,
    required int quantity,
    String? notes,
    ProductSnapshot? product,
  }) async {
    _requireName(name);
    final ref = _collection(ownerId).doc();
    final entryId = ListEntryId(ref.id);
    final snapshot =
        product ??
        ProductSnapshot(
          productId: ProductId('$freeTextPrefix${entryId.value}'),
          name: name,
        );
    final now = _nowIso();
    final entry = ShoppingListEntry(
      id: entryId,
      ownerId: ownerId,
      listId: listId,
      product: snapshot,
      quantity: quantity,
      checked: false,
      notes: notes,
      createdAt: _parseDate(now),
      updatedAt: _parseDate(now),
    );
    await _setEntryWithCatalogIdFallback(ref, {
      ..._entryDoc(entry),
      'createdAt': now,
      'updatedAt': now,
    });
    return entry;
  }

  /// Writes [data] with the canonical `catalogId` key and retries with the
  /// legacy `catalogueId` key when pre-#866 rules reject the write.
  Future<void> _setEntryWithCatalogIdFallback(
    DocumentReference<Map<String, dynamic>> ref,
    Map<String, dynamic> data,
  ) => _withCatalogIdFallback((catalogIdKey) {
    final payload = catalogIdKey == 'catalogId'
        ? data
        : <String, dynamic>{
            for (final entry in data.entries)
              if (entry.key == 'catalogId')
                catalogIdKey: entry.value
              else
                entry.key: entry.value,
          };
    return ref.set(payload);
  });

  Future<T> _withCatalogIdFallback<T>(
    Future<T> Function(String catalogIdKey) op,
  ) async {
    try {
      return await op('catalogId');
    } on FirebaseException catch (primaryError) {
      if (primaryError.code != 'permission-denied') rethrow;
      try {
        return await op('catalogueId');
      } on FirebaseException catch (legacyError) {
        if (legacyError.code == 'permission-denied') throw primaryError;
        rethrow;
      }
    }
  }

  /// The document of one entry, exactly the keys `firestore.rules` allows.
  ///
  /// A free-text entry stores its name only; a product-backed entry also
  /// stores the snapshot's catalog id, barcode, category, and unit.
  Map<String, dynamic> _entryDoc(ShoppingListEntry entry) => <String, dynamic>{
    'id': entry.id.value,
    'ownerId': entry.ownerId.value,
    'listId': entry.listId,
    'name': entry.product.name,
    'checked': entry.checked,
    'quantity': entry.quantity,
    'schemaVersion': schemaVersion,
    'notes': ?entry.notes,
    'pendingOperationId': ?entry.pendingOperationId?.value,
    'boughtAt': ?entry.boughtAt?.toUtc().toIso8601String(),
    'legacyProductId': ?entry.legacyProductId,
    'legacyTextItemId': ?entry.legacyTextItemId,
    if (!_isFreeText(entry)) ...{
      'catalogId': entry.product.productId.value,
      'barcode': ?entry.product.barcode,
      'category': ?entry.product.category,
      'unit': ?entry.product.unit,
    },
  };

  ShoppingListEntry _entryOf(
    OwnerId ownerId,
    DocumentSnapshot<Map<String, dynamic>> snap,
  ) {
    final data = snap.data()!;
    final catalogId =
        data['catalogId'] as String? ?? data['catalogueId'] as String?;
    final name = data['name'] as String? ?? '';
    final product = catalogId == null
        ? ProductSnapshot(
            productId: ProductId('$freeTextPrefix${snap.id}'),
            name: name,
          )
        : ProductSnapshot(
            productId: ProductId(catalogId),
            name: name,
            barcode: data['barcode'] as String?,
            category: data['category'] as String?,
            unit: data['unit'] as String?,
          );
    return ShoppingListEntry(
      id: ListEntryId(snap.id),
      ownerId: ownerId,
      listId: data['listId'] as String? ?? '',
      product: product,
      quantity: (data['quantity'] as num?)?.toInt() ?? 1,
      checked: data['checked'] as bool? ?? false,
      notes: data['notes'] as String?,
      pendingOperationId: data['pendingOperationId'] == null
          ? null
          : OperationId(data['pendingOperationId'] as String),
      boughtAt: _parseDate(data['boughtAt']),
      legacyProductId: data['legacyProductId'] as String?,
      legacyTextItemId: data['legacyTextItemId'] as String?,
      createdAt: _parseDate(data['createdAt']),
      updatedAt: _parseDate(data['updatedAt']),
    );
  }

  /// Whether [entry] is a free-text entry: no catalog provenance.
  bool _isFreeText(ShoppingListEntry entry) =>
      entry.legacyTextItemId != null ||
      entry.product.productId.value.startsWith(freeTextPrefix);

  /// The operation id of the entry's next buy: the previous one with its
  /// trailing counter advanced, or `:2` appended when it has none.
  OperationId _nextOperationId(OperationId operation) {
    final parts = operation.value.split(':');
    final counter = int.tryParse(parts.last);
    if (counter != null && parts.length > 1) {
      final head = parts.sublist(0, parts.length - 1).join(':');
      return OperationId('$head:${counter + 1}');
    }
    return OperationId('${operation.value}:2');
  }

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

  CollectionReference<Map<String, dynamic>> _collection(OwnerId ownerId) =>
      _firestore.collection('owners').doc(ownerId.value).collection('shopping');

  DocumentReference<Map<String, dynamic>> _entryRef(
    OwnerId ownerId,
    ListEntryId entryId,
  ) => _collection(ownerId).doc(entryId.value);

  /// The paused-inventory outbox of [ownerId] (D8): one create-only
  /// document per queued operation.
  CollectionReference<Map<String, dynamic>> _pendingCollection(
    OwnerId ownerId,
  ) => _firestore.collection('owners').doc(ownerId.value).collection('pending');

  DocumentReference<Map<String, dynamic>> _pendingRef(
    OwnerId ownerId,
    OperationId operationId,
  ) => _pendingCollection(ownerId).doc(operationId.value);

  String _nowIso() => _clock.now().toUtc().toIso8601String();
}

DateTime? _parseDate(Object? value) => switch (value) {
  Timestamp t => t.toDate().toUtc(),
  DateTime d => d.toUtc(),
  String s => DateTime.tryParse(s)?.toUtc(),
  _ => null,
};

void _requireListId(String listId) {
  if (listId.isEmpty || listId.length > 128) {
    throw ArgumentError.value(
      listId,
      'listId',
      'A list id is 1 to 128 characters (firestore.rules)',
    );
  }
}

void _requireQuantity(int quantity) {
  if (quantity < 1) {
    throw ArgumentError.value(
      quantity,
      'quantity',
      'A shopping entry holds at least one unit (firestore.rules)',
    );
  }
}

void _requireName(String name) {
  if (name.isEmpty || name.length > 200) {
    throw ArgumentError.value(
      name,
      'name',
      'A name is 1 to 200 characters (firestore.rules)',
    );
  }
}
