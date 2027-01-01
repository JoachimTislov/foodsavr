import 'package:flutter/foundation.dart';
import 'package:injectable/injectable.dart';

import '../constants/preferences_config.dart';
import '../contracts/ids.dart';
import '../domains/inventory/api.dart';
import '../models/collection_model.dart';
import '../models/product_model.dart';
import '../models/expiry_entry.dart';
import '../models/stocked_product.dart';

/// The owner's stock, read from inventory entries.
///
/// One [StockedProduct] per product identity, with quantity and expiry copied
/// from the entries. A product that exists only as a catalog registration
/// and an inventory batch is included. Ids removed in this session stay
/// hidden even when a later read still returns them. The row is not a
/// `products` document: nothing here is written back onto one.
@lazySingleton
class OwnedStock extends ChangeNotifier {
  OwnedStock(this._entries);

  final InventoryEntryApi _entries;

  final Map<String, List<StockedProduct>> _cache = {};
  final Set<String> _removedEntries = {};
  final Set<String> _removedProducts = {};

  /// Whether [productId] was removed by a successful local write and has not
  /// come back as a new entry since.
  bool isRemoved(String productId) => _removedProducts.contains(productId);

  /// The last list published for [userId], or null before the first [list].
  List<StockedProduct>? peek(String userId) {
    final cached = _cache[userId];
    return cached == null ? null : List.of(cached);
  }

  /// The owner's stock. A warm cache is reused unless [forceRefresh] is set.
  Future<List<StockedProduct>> list(
    String? userId, {
    bool forceRefresh = false,
  }) async {
    if (userId == null) return const [];
    if (!forceRefresh) {
      final cached = _cache[userId];
      if (cached != null) return List.of(cached);
    }
    final entries = await _entries.listEntries(OwnerId(userId));
    final products = project(userId, entries);
    _cache[userId] = products;
    return List.of(products);
  }

  /// Stock kept in [collection]: entries stored there, plus entries whose
  /// product is still a member of the collection.
  Future<List<StockedProduct>> heldIn(Collection collection) async {
    final entries = await _entries.listEntries(OwnerId(collection.userId));
    final members = collection.productIds.toSet();
    return project(collection.userId, [
      for (final entry in entries)
        if (_inCollection(entry, collection.id, members)) entry,
    ]);
  }

  /// Drops cached stock lists so the next read queries inventory again.
  void invalidateCache([String? userId]) {
    if (userId == null) {
      _cache.clear();
    } else {
      _cache.remove(userId);
    }
    notifyListeners();
  }

  /// Clears local tombstones for restored items (for example, after bulk delete
  /// undo) and invalidates the cached list for [userId].
  void forgetRemoved(
    String userId, {
    Iterable<String> productIds = const [],
    Iterable<String> entryIds = const [],
  }) {
    for (final id in productIds) {
      _removedProducts.remove(id);
    }
    for (final id in entryIds) {
      _removedEntries.remove(id);
    }
    _cache.remove(userId);
    notifyListeners();
  }

  /// Deletes every entry of [productId] and drops it from the cached list
  /// before this future completes. A second call, or a missing entry, changes
  /// nothing and does not throw.
  Future<void> remove(String userId, String productId) =>
      removeAll(userId, [productId]);

  /// Deletes every entry belonging to any product in [productIds] and drops
  /// them from the cached list before this future completes.
  Future<void> removeAll(String userId, Iterable<String> productIds) async {
    final targets = productIds.toSet();
    if (targets.isEmpty) return;
    final owner = OwnerId(userId);
    final entries = await _entries.listEntries(owner);
    final matching = [
      for (final entry in entries)
        if (targets.any((id) => _names(entry, id))) entry,
    ];
    for (final entry in matching) {
      _removedEntries.add(entry.id.value);
    }
    for (final entry in matching) {
      await _entries.deleteEntry(owner, entry.id);
    }
    _removedProducts.addAll(targets);
    final cached = _cache[userId];
    if (cached != null) {
      _cache[userId] = [
        for (final product in cached)
          if (!targets.contains(product.id)) product,
      ];
    }
    notifyListeners();
  }

  /// One product per identity. Undated entries add to the undated quantity;
  /// dated entries with positive stock become expiry rows. Zero-quantity
  /// products remain visible as out-of-stock; removed ids are left out.
  @visibleForTesting
  List<StockedProduct> project(String userId, List<InventoryEntry> entries) {
    final grouped = <String, List<InventoryEntry>>{};
    for (final entry in entries) {
      if (entry.quantity < 0) continue;
      if (_removedEntries.contains(entry.id.value)) continue;
      grouped.putIfAbsent(entry.product.productId.value, () => []).add(entry);
    }
    final products = [
      for (final group in grouped.values) _product(userId, group),
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    for (final product in products) {
      _removedProducts.remove(product.id);
    }
    return products;
  }

  /// Products with an expired quantity, oldest expiry first.
  static List<StockedProduct> expiredOf(
    List<StockedProduct> products, {
    DateTime? now,
  }) {
    final expired = [
      for (final product in products)
        if (product.daysUntilFirstExpiry(expired: true, now: now)
            case final int days)
          (product: product, days: days),
    ]..sort((a, b) => a.days.compareTo(b.days));
    return [for (final entry in expired) entry.product];
  }

  /// Products that expire today or within [expiringSoonDays], soonest first.
  static List<StockedProduct> soonOf(
    List<StockedProduct> products, {
    int expiringSoonDays = PreferencesConfig.defaultExpiringSoonDays,
    DateTime? now,
  }) {
    final upcoming = [
      for (final product in products)
        if (product.daysUntilFirstExpiry(expired: false, now: now)
            case final int days when days == 0 || days <= expiringSoonDays)
          (product: product, days: days),
    ]..sort((a, b) => a.days.compareTo(b.days));
    return [for (final entry in upcoming) entry.product];
  }

  static bool _inCollection(
    InventoryEntry entry,
    String collectionId,
    Set<String> members,
  ) {
    final id = entry.product.productId.value;
    return entry.locationId == collectionId ||
        members.contains(id) ||
        (entry.legacyProductId != null &&
            members.contains(entry.legacyProductId));
  }

  static bool _names(InventoryEntry entry, String productId) =>
      entry.product.productId.value == productId ||
      entry.legacyProductId == productId;

  static StockedProduct _product(String userId, List<InventoryEntry> entries) {
    final first = entries.first;
    var undated = 0;
    final expiries = <ExpiryEntry>[];
    for (final entry in entries) {
      if (entry.quantity <= 0) continue;
      final expiry = entry.expiryDate;
      if (expiry == null) {
        undated += entry.quantity;
        continue;
      }
      expiries.add(
        ExpiryEntry(
          quantity: entry.quantity,
          expirationDate: expiry,
          estimated: entry.estimated,
          estimatedFromHistory: entry.estimatedFromHistory,
          registeredAt: entry.registeredAt,
          inventoryEntryId: entry.id.value,
        ),
      );
    }
    return StockedProduct(
      product: Product(
        id: first.product.productId.value,
        name: first.product.name,
        description: '',
        userId: userId,
        barcode: first.product.barcode,
        category: first.product.category,
      ),
      expiries: expiries,
      nonExpiringQuantity: undated,
    );
  }
}
