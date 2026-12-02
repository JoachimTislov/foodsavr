import 'dart:convert';

import 'package:injectable/injectable.dart';
import 'package:logger/logger.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/product_model.dart';

/// How a purchase was confirmed. [name] is the stored value.
enum PurchaseSource { manual, receipt }

/// The purchases a user made from their shopping lists, newest first, kept on
/// this device.
@lazySingleton
class PurchaseHistoryService {
  static const maxEntries = 50;

  final Logger _logger;

  /// Completes when the latest write has finished.
  Future<void>? _lastWrite;

  PurchaseHistoryService(this._logger);

  static String _key(String userId) => 'purchase_history_$userId';

  static String _checkedKey(String listId) => 'shopping_checked_$listId';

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
    PurchaseSource source,
  ) => _serialized(() => _append(userId, products, source));

  /// Removes [entry], a purchase that turned out not to have happened, and
  /// returns the saved history.
  Future<List<Map<String, dynamic>>> withdraw(
    String userId,
    Map<String, dynamic> entry,
  ) => _serialized(() async {
    final prefs = await SharedPreferences.getInstance();
    return _save(prefs, userId, [
      for (final item in _decode(prefs.getString(_key(userId))))
        if (item['productId'] != entry['productId'] ||
            item['purchasedAt'] != entry['purchasedAt'])
          item,
    ]);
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
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final purchasedAt = DateTime.now().toIso8601String();
    final entries = [
      for (final product in products)
        <String, dynamic>{
          'productId': product.id,
          'name': product.name,
          'quantity': product.quantity,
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
}
