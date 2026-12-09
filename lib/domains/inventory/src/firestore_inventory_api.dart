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
/// Each command and revert executes inside a Firestore [Transaction], reading
/// the effect document and every affected product before applying writes. That
/// guarantees strictly-once effect application across retries and devices, and
/// automatically retries when a concurrent writer modifies a product between
/// read and commit. Calls for one owner also serialize in-process (#731).
///
/// The legacy `products` documents count quantities as whole integers
/// (`nonExpiringQuantity` and `ExpiryEntry.quantity`) and store timestamps as
/// UTC ISO-8601 strings (`Product.fromJson`). Until Phase 2 S1a (#712) moves
/// stock to `owners/{ownerId}/inventory`, this adapter rejects non-whole
/// quantities before writing so legacy readers never silently truncate stock.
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
    final quantities = [
      for (final line in command.lines) _requireWholePositive(line.quantity),
    ];

    final effectRef = _effectRef(command.ownerId, command.operationId);
    return _firestore.runTransaction((tx) async {
      // Firestore transactions require all reads before any writes.
      final effectSnap = await tx.get(effectRef);
      final states = <String, _ProductStock>{};
      for (final line in command.lines) {
        final productId = line.product.productId.value;
        if (!states.containsKey(productId)) {
          states[productId] = await _readStock(tx, productId, line.product);
        }
      }

      if (effectSnap.exists) {
        return StockOutcome(
          operationId: command.operationId,
          ownerId: command.ownerId,
          entries: [
            for (final line in command.lines)
              StockEntry(
                product: line.product,
                quantity: states[line.product.productId.value]!.total
                    .toDouble(),
              ),
          ],
          duplicate: true,
        );
      }

      final lines = <Map<String, dynamic>>[];
      final entries = <StockEntry>[];
      for (var i = 0; i < command.lines.length; i++) {
        final line = command.lines[i];
        final quantity = quantities[i];
        final productId = line.product.productId.value;
        final state = states[productId]!;
        final applied = command is AddStockCommand
            ? state.add(quantity)
            : state.remove(quantity);
        lines.add({'productId': productId, 'quantity': applied});
        entries.add(
          StockEntry(product: line.product, quantity: state.total.toDouble()),
        );
      }
      for (final state in states.values) {
        state.write(tx, command.ownerId);
      }
      tx.set(effectRef, {
        'id': command.operationId.value,
        'ownerId': command.ownerId.value,
        'operationId': command.operationId.value,
        'kind': command.type,
        'appliedAt': FieldValue.serverTimestamp(),
        'quantity': lines.fold<int>(
          0,
          (total, line) => total + (line['quantity'] as int),
        ),
        'lines': lines,
      });
      return StockOutcome(
        operationId: command.operationId,
        ownerId: command.ownerId,
        entries: entries,
        duplicate: false,
      );
    });
  }

  Future<RevertOutcome> _revert(
    OwnerId ownerId,
    OperationId operationId,
  ) async {
    final effectRef = _effectRef(ownerId, operationId);
    return _firestore.runTransaction((tx) async {
      final effect = await tx.get(effectRef);
      final data = effect.data();
      if (!effect.exists || data == null || data['revertedAt'] != null) {
        return RevertOutcome(
          operationId: operationId,
          ownerId: ownerId,
          reverted: false,
        );
      }

      final kind = data['kind'];
      if (kind != 'add' && kind != 'consume' && kind != 'discard') {
        throw FormatException(
          'Invalid stock effect kind "$kind" for ${operationId.value}',
        );
      }
      final parsedLines = _parseLedgerLines(data['lines'], operationId);

      // Read every affected product before applying any transaction writes.
      final states = <String, _ProductStock>{};
      for (final (productId, _) in parsedLines) {
        if (!states.containsKey(productId)) {
          states[productId] = await _readStock(tx, productId, null);
        }
      }

      final isAdd = kind == 'add';
      var shortfall = 0;
      for (final (productId, quantity) in parsedLines) {
        final state = states[productId]!;
        if (isAdd) {
          shortfall += quantity - state.remove(quantity);
        } else if (state.exists) {
          state.add(quantity);
        } else {
          // A take cannot be put back once its product is gone; the units are
          // unrestorable, which is what the shortfall reports.
          shortfall += quantity;
        }
      }
      for (final state in states.values) {
        state.write(tx, ownerId);
      }
      tx.update(effectRef, {
        'revertedAt': FieldValue.serverTimestamp(),
        'revertShortfall': shortfall,
      });
      return RevertOutcome(
        operationId: operationId,
        ownerId: ownerId,
        reverted: true,
        shortfall: shortfall,
      );
    });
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
    Transaction tx,
    String productId,
    ProductSnapshot? snapshot,
  ) async {
    final ref = _firestore.collection('products').doc(productId);
    DocumentSnapshot<Map<String, dynamic>>? doc;
    try {
      doc = await tx.get(ref);
    } on FirebaseException catch (error) {
      // The products rule reads the document to check its owner, so an
      // absent document is denied instead of reported missing, the same
      // trade ProductRepository._isOwnedProduct makes.
      if (error.code != 'permission-denied') rethrow;
    }
    return _ProductStock.of(snapshot, ref, doc);
  }
}

/// Validates and parses the `lines` list of a persisted stock effect document.
///
/// Firestore security rules cannot iterate list elements, so defensive
/// validation lives here before any revert write happens.
List<(String, int)> _parseLedgerLines(
  Object? rawLines,
  OperationId operationId,
) {
  if (rawLines is! List) {
    throw FormatException(
      'Invalid stock effect lines for ${operationId.value}: expected a list',
    );
  }
  final parsed = <(String, int)>[];
  for (var i = 0; i < rawLines.length; i++) {
    final entry = rawLines[i];
    if (entry is! Map) {
      throw FormatException(
        'Invalid stock effect line $i for ${operationId.value}: expected a map',
      );
    }
    final productId = entry['productId'];
    final quantity = entry['quantity'];
    if (productId is! String || productId.isEmpty) {
      throw FormatException(
        'Invalid stock effect line $i productId for ${operationId.value}',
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
    parsed.add((productId, quantity.toInt()));
  }
  return parsed;
}

int _requireWholePositive(double quantity) {
  if (!quantity.isFinite ||
      quantity <= 0 ||
      quantity != quantity.truncateToDouble()) {
    throw ArgumentError.value(
      quantity,
      'quantity',
      'Legacy products stock requires a positive whole-unit quantity',
    );
  }
  return quantity.toInt();
}

/// The stock of one legacy `products` document, held while a transaction runs.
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

  int _undated = 0;
  List<Map<String, dynamic>> _entries = const [];
  bool _changed = false;

  /// The quantity in stock now.
  int get total =>
      _undated +
      _entries.fold<int>(
        0,
        (total, entry) => total + _asQuantity(entry['quantity']),
      );

  /// Puts [quantity] into the undated pool and returns how much was added.
  int add(int quantity) {
    if (quantity <= 0) return 0;
    _undated += quantity;
    _changed = true;
    return quantity;
  }

  /// Takes up to [quantity] out of stock and returns how much was taken.
  int remove(int quantity) {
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
    _undated -= undated;
    _entries = [
      for (final entry in _entries)
        if (_asQuantity(entry['quantity']) > 0) entry,
    ];
    _changed = true;
    return quantity - remaining;
  }

  /// Adds this state's pending write to [tx], when there is one.
  void write(Transaction tx, OwnerId ownerId) {
    if (!_changed) return;
    final now = DateTime.now().toUtc().toIso8601String();
    if (!exists) {
      final product = snapshot!;
      tx.set(_ref, {
        'id': product.productId.value,
        'name': product.name,
        'description': '',
        'userId': ownerId.value,
        'expiries': _entries,
        'nonExpiringQuantity': _undated,
        'shelfLifeHistory': <String, int>{},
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
    tx.update(_ref, {
      'nonExpiringQuantity': _undated,
      'expiries': _entries,
      'updatedAt': now,
    });
  }
}

int _asQuantity(Object? value) =>
    value is num && value.isFinite ? value.truncate() : 0;

/// Epoch milliseconds of a stored expiry date, whatever its stored type.
num _millis(Object? value) => switch (value) {
  Timestamp t => t.millisecondsSinceEpoch,
  DateTime d => d.millisecondsSinceEpoch,
  String s => DateTime.tryParse(s)?.millisecondsSinceEpoch ?? 0,
  num n => n,
  _ => 0,
};
