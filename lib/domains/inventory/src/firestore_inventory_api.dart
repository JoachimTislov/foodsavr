import 'dart:math' as math;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:injectable/injectable.dart';

import '../../../contracts/ids.dart';
import '../../../contracts/product_snapshot.dart';
import '../../../contracts/stock_command.dart';
import '../../../contracts/stock_outcome.dart';
import '../api.dart';

/// The [InventoryApi] adapter over Firestore.
///
/// Storage is this file's private concern: stock lives in the legacy
/// `products` documents and the idempotency ledger of applied effects in
/// `owners/{ownerId}/effects/{operationId}`, both declared in
/// `specs/registries/domains.yaml`. Phase 2 S1a (#712) can swap the stock
/// location for `owners/{ownerId}/inventory` here without a change to a
/// contract or a caller.
///
/// A command's stock writes and its effect document are written in one atomic
/// [WriteBatch], so a retry either sees the effect and reports a duplicate,
/// or applies the whole batch. Calls for one owner run one at a time in this
/// process, so a second command cannot read the stock the first one is still
/// writing; cross-process races stay bounded by the batch atomicity and by
/// the caller's own serialization (#731).
///
/// The legacy `products` documents count quantities as whole numbers, so the
/// adapter keeps whatever number it reads (an int stays an int) and adds the
/// command's quantity as-is; fractional quantities surface only with a
/// backend that stores them.
@LazySingleton(as: InventoryApi)
class FirestoreInventoryApi implements InventoryApi {
  FirestoreInventoryApi(this._firestore);

  final FirebaseFirestore _firestore;

  /// Tails of the running changes, keyed by owner id.
  final Map<String, Future<void>> _running = {};

  @override
  Future<StockOutcome> applyStock(StockCommand command) =>
      _serialized(command.ownerId.value, () => _apply(command));

  @override
  Future<RevertOutcome> revertEffect(
    OwnerId ownerId,
    OperationId operationId,
  ) => _serialized(ownerId.value, () => _revert(ownerId, operationId));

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

  Future<StockOutcome> _apply(StockCommand command) async {
    final effectRef = _effectRef(command.ownerId, command.operationId);
    if ((await effectRef.get()).exists) {
      return StockOutcome(
        operationId: command.operationId,
        ownerId: command.ownerId,
        entries: await _currentEntries(command),
        duplicate: true,
      );
    }

    final batch = _firestore.batch();
    final lines = <Map<String, dynamic>>[];
    final entries = <StockEntry>[];
    final states = <String, _ProductStock>{};
    for (final line in command.lines) {
      final productId = line.product.productId.value;
      final state =
          states[productId] ?? await _readStock(productId, line.product);
      states[productId] = state;
      final applied = command is AddStockCommand
          ? state.add(line.quantity)
          : state.remove(line.quantity);
      lines.add({'productId': productId, 'quantity': applied});
      entries.add(
        StockEntry(product: line.product, quantity: state.total.toDouble()),
      );
    }
    for (final state in states.values) {
      state.write(batch, command.ownerId);
    }
    batch.set(effectRef, {
      'id': command.operationId.value,
      'ownerId': command.ownerId.value,
      'operationId': command.operationId.value,
      'kind': command.type,
      'appliedAt': FieldValue.serverTimestamp(),
      'quantity': lines.fold<num>(
        0,
        (total, line) => total + (line['quantity'] as num),
      ),
      'lines': lines,
    });
    await batch.commit();
    return StockOutcome(
      operationId: command.operationId,
      ownerId: command.ownerId,
      entries: entries,
      duplicate: false,
    );
  }

  Future<RevertOutcome> _revert(
    OwnerId ownerId,
    OperationId operationId,
  ) async {
    final effectRef = _effectRef(ownerId, operationId);
    final effect = await effectRef.get();
    final data = effect.data();
    if (!effect.exists || data == null || data['revertedAt'] != null) {
      return RevertOutcome(
        operationId: operationId,
        ownerId: ownerId,
        reverted: false,
      );
    }

    final isAdd = data['kind'] == 'add';
    final batch = _firestore.batch();
    final states = <String, _ProductStock>{};
    var shortfall = 0;
    for (final raw in (data['lines'] as List? ?? const []).whereType<Map>()) {
      final productId = raw['productId'];
      if (productId is! String) continue;
      final quantity = (raw['quantity'] as num? ?? 0);
      final state = states[productId] ?? await _readStock(productId, null);
      states[productId] = state;
      if (isAdd) {
        shortfall += (quantity - state.remove(quantity)).round();
      } else if (state.exists) {
        state.add(quantity);
      } else {
        // A take cannot be put back once its product is gone; the units are
        // unrestorable, which is what the shortfall reports.
        shortfall += quantity.round();
      }
    }
    for (final state in states.values) {
      state.write(batch, ownerId);
    }
    batch.update(effectRef, {
      'revertedAt': FieldValue.serverTimestamp(),
      'revertShortfall': shortfall,
    });
    await batch.commit();
    return RevertOutcome(
      operationId: operationId,
      ownerId: ownerId,
      reverted: true,
      shortfall: shortfall,
    );
  }

  /// The stock of every command line's product as it is right now.
  Future<List<StockEntry>> _currentEntries(StockCommand command) async {
    final quantities = <String, num>{};
    final entries = <StockEntry>[];
    for (final line in command.lines) {
      final productId = line.product.productId.value;
      if (!quantities.containsKey(productId)) {
        final state = await _readStock(productId, line.product);
        quantities[productId] = state.total;
      }
      entries.add(
        StockEntry(
          product: line.product,
          quantity: quantities[productId]!.toDouble(),
        ),
      );
    }
    return entries;
  }

  DocumentReference<Map<String, dynamic>> _effectRef(
    OwnerId ownerId,
    OperationId operationId,
  ) => _firestore
      .collection('owners')
      .doc(ownerId.value)
      .collection('effects')
      .doc(operationId.value);

  Future<_ProductStock> _readStock(
    String productId,
    ProductSnapshot? snapshot,
  ) async {
    final ref = _firestore.collection('products').doc(productId);
    DocumentSnapshot<Map<String, dynamic>>? doc;
    try {
      doc = await ref.get();
    } on FirebaseException catch (error) {
      // The products rule reads the document to check its owner, so an
      // absent document is denied instead of reported missing, the same
      // trade the legacy repositories make.
      if (error.code != 'permission-denied') rethrow;
    }
    return _ProductStock.of(snapshot, ref, doc);
  }
}

/// The stock of one legacy `products` document, held while a batch is built.
///
/// The total counts the undated pool and every expiry entry's quantity. A
/// removal takes the undated pool first and then the latest-expiring
/// entries, mirroring `Product.adjustQuantity`, and never goes below zero.
class _ProductStock {
  _ProductStock._(this.snapshot, this._ref, this.exists);

  factory _ProductStock.of(
    ProductSnapshot? snapshot,
    DocumentReference<Map<String, dynamic>> ref,
    DocumentSnapshot<Map<String, dynamic>>? doc,
  ) {
    final state = _ProductStock._(snapshot, ref, doc?.exists ?? false);
    final data = doc?.data();
    if (data == null) return state;
    state._undated = _asQuantity(data['nonExpiringQuantity']);
    state._entries = [
      for (final raw
          in (data['expiries'] as List? ?? const []).whereType<Map>())
        Map<String, dynamic>.from(raw),
    ];
    return state;
  }

  /// The line's product copy, used only when the document is created.
  final ProductSnapshot? snapshot;
  final DocumentReference<Map<String, dynamic>> _ref;

  /// Whether the product document exists in Firestore.
  final bool exists;

  num _undated = 0;
  List<Map<String, dynamic>> _entries = const [];
  bool _changed = false;

  /// The quantity in stock now.
  num get total =>
      _undated +
      _entries.fold<num>(
        0,
        (total, entry) => total + _asQuantity(entry['quantity']),
      );

  /// Puts [quantity] into the undated pool and returns how much was added.
  num add(num quantity) {
    if (quantity <= 0) return 0;
    _undated = _undated + quantity;
    _changed = true;
    return quantity;
  }

  /// Takes up to [quantity] out of stock and returns how much was taken.
  num remove(num quantity) {
    if (quantity <= 0 || total <= 0) return 0;
    final undated = math.min(quantity, _undated);
    var remaining = quantity - undated;
    final latestFirst = [..._entries]
      ..sort(
        (a, b) => _millis(
          b['expirationDate'],
        ).compareTo(_millis(a['expirationDate'])),
      );
    for (final entry in latestFirst) {
      if (remaining <= 0) break;
      final available = _asQuantity(entry['quantity']);
      final taken = math.min(remaining, available);
      entry['quantity'] = available - taken;
      remaining -= taken;
    }
    _undated = _undated - undated;
    _entries = [
      for (final entry in _entries)
        if (_asQuantity(entry['quantity']) > 0) entry,
    ];
    _changed = true;
    return quantity - remaining;
  }

  /// Adds this state's pending write to [batch], when there is one.
  void write(WriteBatch batch, OwnerId ownerId) {
    if (!_changed) return;
    final now = DateTime.now();
    if (!exists) {
      final product = snapshot!;
      batch.set(_ref, {
        'id': product.productId.value,
        'name': product.name,
        'description': '',
        'userId': ownerId.value,
        'expiries': _entries,
        'nonExpiringQuantity': _undated,
        'shelfLifeHistory': <String, dynamic>{},
        'category': product.category ?? '',
        'imageUrl': '',
        'barcode': product.barcode ?? '',
        'isGlobal': false,
        'registryType': 'current',
        'tags': <String>[],
        'createdAt': now,
        'updatedAt': now,
      });
      return;
    }
    batch.update(_ref, {
      'nonExpiringQuantity': _undated,
      'expiries': _entries,
      'updatedAt': now,
    });
  }
}

num _asQuantity(Object? value) => value is num ? value : 0;

/// Epoch milliseconds of a stored expiry date, whatever its stored type.
num _millis(Object? value) => switch (value) {
  Timestamp t => t.millisecondsSinceEpoch,
  DateTime d => d.millisecondsSinceEpoch,
  String s => DateTime.tryParse(s)?.millisecondsSinceEpoch ?? 0,
  num n => n,
  _ => 0,
};
