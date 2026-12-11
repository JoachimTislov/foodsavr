import 'dart:convert';

import 'package:injectable/injectable.dart';
import 'package:logger/logger.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/product_model.dart';

/// How a purchase was confirmed. [name] is the stored value.
enum PurchaseSource { manual, receipt }

/// A shopping-list removal whose purchase-history entry is not yet confirmed
/// or withdrawn against a settled membership snapshot.
class PendingPurchaseRemoval {
  const PendingPurchaseRemoval({
    required this.userId,
    required this.collectionId,
    required this.productId,
    required this.entry,
  });

  final String userId;
  final String collectionId;
  final String productId;
  final Map<String, dynamic> entry;

  Map<String, dynamic> toJson() => {
    'userId': userId,
    'collectionId': collectionId,
    'productId': productId,
    'entry': entry,
  };

  /// Null when a stored record is missing required fields.
  static PendingPurchaseRemoval? tryParse(Map<String, dynamic> json) {
    final userId = json['userId'] as String?;
    final collectionId = json['collectionId'] as String?;
    final productId = json['productId'] as String?;
    final entry = json['entry'];
    if (userId == null ||
        userId.isEmpty ||
        collectionId == null ||
        collectionId.isEmpty ||
        productId == null ||
        productId.isEmpty ||
        entry is! Map) {
      return null;
    }
    return PendingPurchaseRemoval(
      userId: userId,
      collectionId: collectionId,
      productId: productId,
      entry: Map<String, dynamic>.from(entry),
    );
  }

  bool matchesEntry(Map<String, dynamic> other) =>
      entry['productId'] == other['productId'] &&
      entry['purchasedAt'] == other['purchasedAt'];
}

/// The purchases a user made from their shopping lists, newest first, kept on
/// this device.
@lazySingleton
class PurchaseHistoryService {
  static const maxEntries = 50;

  static const _pendingPrefix = 'pending_purchase_removals_';

  final Logger _logger;

  /// Completes when the latest write has finished.
  Future<void>? _lastWrite;

  /// Whether pending removals have been read from local storage.
  bool _pendingLoaded = false;

  /// How many pending removals are on this device across users.
  int _pendingCount = 0;

  PurchaseHistoryService(this._logger);

  static String _key(String userId) => 'purchase_history_$userId';

  static String _checkedKey(String listId) => 'shopping_checked_$listId';

  static String _pendingKey(String userId) => '$_pendingPrefix$userId';

  /// True until the first load finds none, and whenever a removal is still
  /// waiting for a settled membership snapshot.
  bool get hasUnsettledRemovals => !_pendingLoaded || _pendingCount > 0;

  /// The items of [listId] ticked off but not yet moved to an inventory.
  Future<Set<String>> loadChecked(String listId) async {
    final prefs = await SharedPreferences.getInstance();
    return {...?prefs.getStringList(_checkedKey(listId))};
  }

  Future<void> saveChecked(String listId, Set<String> itemIds) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_checkedKey(listId), itemIds.toList());
  }

  Future<List<Map<String, dynamic>>> load(String userId) async {
    final prefs = await SharedPreferences.getInstance();
    return _decode(prefs.getString(_key(userId)));
  }

  /// Adds [products] and returns the saved history, newest first.
  Future<List<Map<String, dynamic>>> record(
    String userId,
    List<Product> products,
    PurchaseSource source, {
    Map<String, int> quantities = const {},
  }) => _serialized(() => _append(userId, products, source, quantities));

  /// Removes [entry], a purchase that turned out not to have happened, and
  /// returns the saved history. A matching pending removal is cleared, so an
  /// in-session rejection and a later reconcile cannot withdraw twice.
  Future<List<Map<String, dynamic>>> withdraw(
    String userId,
    Map<String, dynamic> entry,
  ) => _serialized(() async {
    final prefs = await SharedPreferences.getInstance();
    final history = await _save(prefs, userId, [
      for (final item in _decode(prefs.getString(_key(userId))))
        if (item['productId'] != entry['productId'] ||
            item['purchasedAt'] != entry['purchasedAt'])
          item,
    ]);
    await _dropPending(prefs, userId, entry);
    return history;
  });

  /// Remembers that [entry] was recorded for a shopping-list removal that the
  /// server has not acknowledged yet.
  Future<void> trackPendingRemoval(PendingPurchaseRemoval removal) =>
      _serialized(() async {
        final prefs = await SharedPreferences.getInstance();
        final pending = [
          ..._decodePending(prefs.getString(_pendingKey(removal.userId))),
          removal,
        ];
        await _savePending(prefs, removal.userId, pending);
        await _refreshPendingCount(prefs);
      });

  /// Drops [removal] without touching purchase history, once the removal is
  /// confirmed.
  Future<void> clearPendingRemoval(PendingPurchaseRemoval removal) =>
      _serialized(() async {
        final prefs = await SharedPreferences.getInstance();
        await _dropPending(prefs, removal.userId, removal.entry);
      });

  /// Every unconfirmed shopping-list removal on this device.
  Future<List<PendingPurchaseRemoval>> loadAllPendingRemovals() =>
      _serialized(() async {
        final prefs = await SharedPreferences.getInstance();
        return _refreshPendingCount(prefs);
      });

  /// Runs writes one at a time, so overlapping ones cannot overwrite each
  /// other.
  Future<T> _serialized<T>(Future<T> Function() write) {
    final result = (_lastWrite ?? Future<void>.value()).then((_) => write());
    // A failed write is reported to its caller and never blocks later ones.
    _lastWrite = result.then<void>(
      (_) {},
      onError: (Object error) =>
          _logger.e('Could not save purchase history: ${error.runtimeType}'),
    );
    return result;
  }

  Future<List<Map<String, dynamic>>> _append(
    String userId,
    List<Product> products,
    PurchaseSource source,
    Map<String, int> quantities,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final purchasedAt = DateTime.now().toIso8601String();
    final entries = [
      for (final product in products)
        <String, dynamic>{
          'productId': product.id,
          'name': product.name,
          'quantity': quantities[product.id] ?? 1,
          'source': source.name,
          'purchasedAt': purchasedAt,
        },
      ..._decode(prefs.getString(_key(userId))),
    ].take(maxEntries).toList(growable: false);
    return _save(prefs, userId, entries);
  }

  Future<List<Map<String, dynamic>>> _save(
    SharedPreferences prefs,
    String userId,
    List<Map<String, dynamic>> entries,
  ) async {
    if (!await prefs.setString(_key(userId), jsonEncode(entries))) {
      throw StateError('The purchase history was not saved.');
    }
    return entries;
  }

  Future<List<PendingPurchaseRemoval>> _refreshPendingCount(
    SharedPreferences prefs,
  ) async {
    final pending = [
      for (final key in prefs.getKeys())
        if (key.startsWith(_pendingPrefix))
          ..._decodePending(prefs.getString(key)),
    ];
    _pendingCount = pending.length;
    _pendingLoaded = true;
    return pending;
  }

  Future<void> _dropPending(
    SharedPreferences prefs,
    String userId,
    Map<String, dynamic> entry,
  ) async {
    final remaining = [
      for (final item in _decodePending(prefs.getString(_pendingKey(userId))))
        if (!item.matchesEntry(entry)) item,
    ];
    await _savePending(prefs, userId, remaining);
    await _refreshPendingCount(prefs);
  }

  Future<void> _savePending(
    SharedPreferences prefs,
    String userId,
    List<PendingPurchaseRemoval> pending,
  ) async {
    final key = _pendingKey(userId);
    if (pending.isEmpty) {
      await prefs.remove(key);
      return;
    }
    if (!await prefs.setString(
      key,
      jsonEncode([for (final item in pending) item.toJson()]),
    )) {
      throw StateError('The pending purchase removals were not saved.');
    }
  }

  List<Map<String, dynamic>> _decode(String? raw) {
    if (raw == null || raw.isEmpty) return const [];
    try {
      return (jsonDecode(raw) as List<dynamic>)
          .whereType<Map<String, dynamic>>()
          .toList(growable: false);
    } catch (error) {
      _logger.w('Discarding unreadable purchase history: ${error.runtimeType}');
      return const [];
    }
  }

  List<PendingPurchaseRemoval> _decodePending(String? raw) {
    if (raw == null || raw.isEmpty) return const [];
    try {
      return [
        for (final item in jsonDecode(raw) as List<dynamic>)
          if (item is Map<String, dynamic>)
            ?PendingPurchaseRemoval.tryParse(item),
      ];
    } catch (error) {
      _logger.w(
        'Discarding unreadable pending purchase removals: '
        '${error.runtimeType}',
      );
      return const [];
    }
  }
}
