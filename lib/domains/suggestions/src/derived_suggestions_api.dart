/// The [SuggestionsApi] adapter that derives its caches from history,
/// inventory, and the catalogue (ADR 0013, #766).
///
/// The domain owns no source data: every read goes through the public APIs
/// of the domains that own the facts, through `HistoryApi`'s single-field
/// `occurredAt` query, and the derived results are cached in the
/// owner-scoped `suggestions` scope of the local key-value store. A cache is
/// never more than a snapshot: [SuggestionsApi.invalidateCache] deletes it,
/// and the next read rebuilds it.
library;

import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:injectable/injectable.dart';
import 'package:logger/logger.dart';

import '../../../contracts/domain_event.dart';
import '../../../contracts/ids.dart';
import '../../../contracts/product_snapshot.dart';
import '../../../platform/storage/local_key_value_store.dart';
import '../../catalogue/api.dart';
import '../../history/api.dart';
import '../../inventory/api.dart';
import '../api.dart';
import 'suggestions_cache.dart';

/// How long a rebuilt cache serves before the next read rebuilds it.
const _maxCacheAge = Duration(hours: 24);

/// How many days ahead a dated, in-stock entry counts as expiring soon.
const _expiringSoonWindowDays = 7;

/// The widest shelf life a history pair can teach; anything longer is a
/// misrecorded pair, not a shelf life.
const _maxShelfLifeDays = 3650;

/// Derives and caches smart shopping suggestions and learned shelf life.
@LazySingleton(as: SuggestionsApi)
class DerivedSuggestionsApi implements SuggestionsApi {
  DerivedSuggestionsApi(
    this._history,
    this._inventory,
    this._catalogue,
    this._store, {
    Clock? clock,
    Logger? logger,
  }) : _clock = clock ?? const Clock(),
       _logger = logger;

  final HistoryApi _history;
  final InventoryEntryApi _inventory;
  final CatalogueApi _catalogue;
  final LocalKeyValueStore _store;
  final Clock _clock;
  final Logger? _logger;
  final Map<String, int> _cacheGenerations = {};

  int _generationOf(OwnerId ownerId) => _cacheGenerations[ownerId.value] ?? 0;

  ScopedKeyValueStore _scope(OwnerId ownerId) =>
      _store.scopeForOwner(suggestionsScope, ownerId);

  @override
  Future<List<ShoppingSuggestion>> getShoppingSuggestions(
    OwnerId ownerId, {
    int limit = 20,
    bool refresh = false,
  }) async {
    if (!refresh) {
      final cached = await _readCachedSuggestions(ownerId);
      if (cached != null) {
        return cached.take(limit).toList();
      }
    }
    final rebuilt = await _rebuildSuggestions(ownerId);
    return rebuilt.take(limit).toList();
  }

  @override
  Future<LearnedShelfLife?> getLearnedShelfLife(
    OwnerId ownerId,
    ProductId productId, {
    bool refresh = false,
  }) async => (await _shelfLives(ownerId, refresh: refresh))[productId];

  @override
  Future<Map<ProductId, LearnedShelfLife>> listLearnedShelfLives(
    OwnerId ownerId, {
    bool refresh = false,
  }) => _shelfLives(ownerId, refresh: refresh);

  @override
  Future<void> invalidateCache(OwnerId ownerId) async {
    _cacheGenerations[ownerId.value] = _generationOf(ownerId) + 1;
    await _scope(ownerId).clear();
  }

  // ---------------------------------------------------------------------
  // Shopping suggestions
  // ---------------------------------------------------------------------

  Future<List<ShoppingSuggestion>> _rebuildSuggestions(OwnerId ownerId) async {
    final generation = _generationOf(ownerId);
    final events = await _history.query(
      HistoryQuery(
        ownerId: ownerId,
        types: const {
          'stock.consumed',
          'stock.discarded',
          'stock.added',
          'list.itemBought',
        },
      ),
    );
    final entries = await _inventory.listEntries(ownerId);
    final catalogue = await _catalogue.listPersonal(ownerId);

    final now = _clock.now().toUtc();
    final products = _ProductFacts.collect(
      events,
      entries,
      now: now,
      catalogueByProduct: {
        for (final entry in catalogue) ProductId(entry.id): entry,
      },
    );
    final suggestions = <ShoppingSuggestion>[];
    for (final facts in products.values) {
      final suggestion = facts.toSuggestion(now);
      if (suggestion != null) suggestions.add(suggestion);
    }
    suggestions.sort((a, b) {
      final byScore = b.score.compareTo(a.score);
      if (byScore != 0) return byScore;
      final byName = a.product.name.compareTo(b.product.name);
      if (byName != 0) return byName;
      return a.product.productId.value.compareTo(b.product.productId.value);
    });

    if (_generationOf(ownerId) == generation) {
      await _scope(ownerId).setString(
        shoppingSuggestionsCacheKey,
        jsonEncode({
          'cachedAt': now.toIso8601String(),
          'suggestions': [
            for (final suggestion in suggestions) _toJson(suggestion),
          ],
        }),
      );
    }
    return suggestions;
  }

  Future<List<ShoppingSuggestion>?> _readCachedSuggestions(
    OwnerId ownerId,
  ) async {
    final raw = await _scope(ownerId).getString(shoppingSuggestionsCacheKey);
    if (raw == null) return null;
    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final cachedAt = DateTime.parse(decoded['cachedAt'] as String);
      if (_clock.now().toUtc().difference(cachedAt) > _maxCacheAge) {
        return null;
      }
      return [
        for (final entry in decoded['suggestions'] as List)
          _fromJson(entry as Map<String, dynamic>),
      ];
    } on Object catch (error) {
      // A derived cache is never worth failing a read for: log the shape of
      // the failure, never its message, and rebuild.
      _logger?.w(
        'suggestions cache read failed: ${error.runtimeType}; rebuilding',
      );
      return null;
    }
  }

  Map<String, dynamic> _toJson(ShoppingSuggestion suggestion) => {
    'product': suggestion.product.toJson(),
    'suggestedQuantity': suggestion.suggestedQuantity,
    'reason': suggestion.reason.name,
    'score': suggestion.score,
    'averageIntervalDays': suggestion.averageIntervalDays,
    'lastConsumedAt': suggestion.lastConsumedAt?.toUtc().toIso8601String(),
  };

  ShoppingSuggestion _fromJson(Map<String, dynamic> json) => ShoppingSuggestion(
    product: ProductSnapshot.fromJson(json['product'] as Map<String, dynamic>),
    suggestedQuantity: json['suggestedQuantity'] as int,
    reason: ShoppingSuggestionReason.values.byName(json['reason'] as String),
    score: (json['score'] as num).toDouble(),
    averageIntervalDays: (json['averageIntervalDays'] as num?)?.toDouble(),
    lastConsumedAt: json['lastConsumedAt'] == null
        ? null
        : DateTime.parse(json['lastConsumedAt'] as String),
  );

  // ---------------------------------------------------------------------
  // Learned shelf life
  // ---------------------------------------------------------------------

  Future<Map<ProductId, LearnedShelfLife>> _shelfLives(
    OwnerId ownerId, {
    required bool refresh,
  }) async {
    if (!refresh) {
      final cached = await _readCachedShelfLives(ownerId);
      if (cached != null) return cached;
    }
    final generation = _generationOf(ownerId);
    final events = await _history.query(
      HistoryQuery(
        ownerId: ownerId,
        types: const {'stock.added', 'stock.consumed', 'stock.discarded'},
      ),
    );
    // The query answers newest first; the pairs are chronological.
    final ordered = [...events]
      ..sort((a, b) => a.occurredAt.compareTo(b.occurredAt));

    // Each stock added opens one dated batch; the first later consumed or
    // discarded event of the same product closes every open batch of it.
    final openBatches = <ProductId, List<DateTime>>{};
    final samples = <ProductId, List<int>>{};
    for (final event in ordered) {
      switch (event) {
        case StockAdded(:final lines):
          for (final line in lines) {
            if (line.quantity > 0) {
              openBatches
                  .putIfAbsent(line.product.productId, () => [])
                  .add(event.occurredAt);
            }
          }
        case StockConsumed(:final lines) || StockDiscarded(:final lines):
          for (final line in lines) {
            if (line.quantity <= 0) continue;
            final opened = openBatches.remove(line.product.productId);
            if (opened == null) continue;
            for (final addedAt in opened) {
              final days = event.occurredAt
                  .toUtc()
                  .difference(addedAt.toUtc())
                  .inDays;
              if (days >= 1 && days <= _maxShelfLifeDays) {
                samples.putIfAbsent(line.product.productId, () => []).add(days);
              }
            }
          }
        case StockEffectReverted() ||
            ItemBought() ||
            ItemBuyRejected() ||
            PurchaseRecorded():
          break;
      }
    }

    final now = _clock.now().toUtc();
    final lives = <ProductId, LearnedShelfLife>{};
    for (final MapEntry(key: productId, value: deltas) in samples.entries) {
      final sorted = [...deltas]..sort();
      lives[productId] = LearnedShelfLife(
        productId: productId,
        medianDays: _median(sorted),
        sampleCount: sorted.length,
        minDays: sorted.first,
        maxDays: sorted.last,
        updatedAt: now,
      );
    }

    if (_generationOf(ownerId) == generation) {
      await _scope(ownerId).setString(
        shelfLivesCacheKey,
        jsonEncode({
          'cachedAt': now.toIso8601String(),
          'shelfLives': {
            for (final MapEntry(key: productId, value: life) in lives.entries)
              productId.value: {
                'medianDays': life.medianDays,
                'sampleCount': life.sampleCount,
                'minDays': life.minDays,
                'maxDays': life.maxDays,
                'updatedAt': life.updatedAt.toUtc().toIso8601String(),
              },
          },
        }),
      );
    }
    return lives;
  }

  Future<Map<ProductId, LearnedShelfLife>?> _readCachedShelfLives(
    OwnerId ownerId,
  ) async {
    final raw = await _scope(ownerId).getString(shelfLivesCacheKey);
    if (raw == null) return null;
    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final cachedAt = DateTime.parse(decoded['cachedAt'] as String);
      if (_clock.now().toUtc().difference(cachedAt) > _maxCacheAge) {
        return null;
      }
      final entries = decoded['shelfLives'] as Map<String, dynamic>;
      return {
        for (final MapEntry(:key, :value) in entries.entries)
          ProductId(key): _shelfLifeFromJson(
            ProductId(key),
            value as Map<String, dynamic>,
          ),
      };
    } on Object catch (error) {
      _logger?.w(
        'suggestions shelf-life cache read failed: ${error.runtimeType}; '
        'rebuilding',
      );
      return null;
    }
  }

  LearnedShelfLife _shelfLifeFromJson(
    ProductId productId,
    Map<String, dynamic> json,
  ) => LearnedShelfLife(
    productId: productId,
    medianDays: json['medianDays'] as int,
    sampleCount: json['sampleCount'] as int,
    minDays: json['minDays'] as int,
    maxDays: json['maxDays'] as int,
    updatedAt: DateTime.parse(json['updatedAt'] as String),
  );
}

/// The median of a non-empty, ascending [sorted] list; a half sample rounds
/// up.
int _median(List<int> sorted) {
  final middle = sorted.length ~/ 2;
  if (sorted.length.isOdd) return sorted[middle];
  return ((sorted[middle - 1] + sorted[middle]) / 2).ceil();
}

/// Every fact history, inventory, and the catalogue teach about one product.
class _ProductFacts {
  _ProductFacts(this.productId);

  final ProductId productId;
  ProductSnapshot snapshot = const ProductSnapshot(
    productId: ProductId('unknown'),
    name: '',
  );
  DateTime? _historySnapshotAt;

  /// The buy-like moments: stock added and list items bought, with the units
  /// each buy carried.
  final List<(DateTime, int)> purchases = [];

  /// When the product was consumed, in query order.
  final List<DateTime> consumptions = [];

  /// Whether any history event mentioned the product.
  bool seenInHistory = false;

  /// The current stock, summed over the inventory entries.
  int currentStock = 0;

  /// The earliest non-expired dated expiry among positive-stock entries.
  DateTime? earliestExpiry;

  /// The owner's personal catalogue entry, when the registry has one.
  CatalogueEntry? catalogueEntry;

  void _recordHistorySnapshot(ProductSnapshot candidate, DateTime occurredAt) {
    final at = occurredAt.toUtc();
    final existingAt = _historySnapshotAt;
    if (existingAt == null || at.isAfter(existingAt)) {
      snapshot = candidate;
      _historySnapshotAt = at;
    }
  }

  static Map<ProductId, _ProductFacts> collect(
    List<DomainEvent> events,
    List<InventoryEntry> inventoryEntries, {
    required DateTime now,
    required Map<ProductId, CatalogueEntry> catalogueByProduct,
  }) {
    final products = <ProductId, _ProductFacts>{};
    _ProductFacts factsOf(ProductId productId) =>
        products.putIfAbsent(productId, () => _ProductFacts(productId));

    for (final event in events) {
      switch (event) {
        case StockAdded(:final lines):
          for (final line in lines) {
            final facts = factsOf(line.product.productId);
            facts.seenInHistory = true;
            facts._recordHistorySnapshot(line.product, event.occurredAt);
            if (line.quantity > 0) {
              facts.purchases.add((event.occurredAt, line.quantity.toInt()));
            }
          }
        case ItemBought(:final line):
          final facts = factsOf(line.product.productId);
          facts.seenInHistory = true;
          facts._recordHistorySnapshot(line.product, event.occurredAt);
          if (line.quantity > 0) {
            facts.purchases.add((event.occurredAt, line.quantity.toInt()));
          }
        case StockConsumed(:final lines):
          for (final line in lines) {
            final facts = factsOf(line.product.productId);
            facts.seenInHistory = true;
            facts._recordHistorySnapshot(line.product, event.occurredAt);
            if (line.quantity > 0) {
              facts.consumptions.add(event.occurredAt);
            }
          }
        case StockDiscarded(:final lines):
          for (final line in lines) {
            final facts = factsOf(line.product.productId);
            facts.seenInHistory = true;
            facts._recordHistorySnapshot(line.product, event.occurredAt);
          }
        case StockEffectReverted() || ItemBuyRejected() || PurchaseRecorded():
          break;
      }
    }

    for (final entry in inventoryEntries) {
      final facts = factsOf(entry.product.productId);
      facts.snapshot = entry.product;
      facts.currentStock += entry.quantity;
      final expiry = entry.expiryDate;
      if (entry.quantity > 0 && expiry != null) {
        final at = expiry.toUtc();
        if (!at.isBefore(now)) {
          final earliest = facts.earliestExpiry;
          if (earliest == null || at.isBefore(earliest)) {
            facts.earliestExpiry = at;
          }
        }
      }
    }

    for (final MapEntry(key: productId, :value) in catalogueByProduct.entries) {
      factsOf(productId).catalogueEntry = value;
    }
    return products;
  }

  /// The suggestion these facts justify, or null when they justify none.
  ///
  /// A depleted product outranks an expiring one, which outranks a merely
  /// frequent buy; consumption in the last month adds a recency bonus.
  ShoppingSuggestion? toSuggestion(DateTime now) {
    ShoppingSuggestionReason? reason;
    var score = 0.0;

    if (currentStock == 0 && seenInHistory) {
      reason = ShoppingSuggestionReason.depleted;
      score += 3;
    }
    final expiry = earliestExpiry;
    if (currentStock > 0 && expiry != null && !expiry.isBefore(now)) {
      final remaining = expiry.difference(now);
      if (remaining <= const Duration(days: _expiringSoonWindowDays)) {
        final daysLeft = remaining.inDays;
        reason ??= ShoppingSuggestionReason.expiringSoon;
        score += 2 * (1 - daysLeft / _expiringSoonWindowDays);
      }
    }
    purchases.sort((a, b) => a.$1.compareTo(b.$1));
    if (purchases.length >= 2) {
      reason ??= ShoppingSuggestionReason.frequentPurchase;
      score += 1;
    }
    if (reason == null) return null;

    final lastConsumedAt = consumptions.isEmpty
        ? null
        : consumptions.reduce((a, b) => a.isAfter(b) ? a : b);
    if (lastConsumedAt != null) {
      final daysSince = now.difference(lastConsumedAt.toUtc()).inDays;
      score += ((30 - daysSince) / 30).clamp(0.0, 1.0);
    }

    return ShoppingSuggestion(
      product: _enrichedSnapshot(),
      suggestedQuantity: reason == ShoppingSuggestionReason.depleted
          ? _medianPurchaseQuantity()
          : 1,
      reason: reason,
      score: score,
      averageIntervalDays: _averageIntervalDays(),
      lastConsumedAt: lastConsumedAt,
    );
  }

  ProductSnapshot _enrichedSnapshot() {
    final entry = catalogueEntry;
    if (entry == null) return snapshot;
    return ProductSnapshot(
      productId: productId,
      name: entry.name,
      barcode: entry.barcode ?? snapshot.barcode,
      category: entry.category ?? snapshot.category,
      unit: entry.unit ?? snapshot.unit,
    );
  }

  int _medianPurchaseQuantity() {
    if (purchases.isEmpty) return 1;
    final quantities = [for (final (_, quantity) in purchases) quantity]
      ..sort();
    final middle = quantities.length ~/ 2;
    if (quantities.length.isOdd) return quantities[middle];
    return ((quantities[middle - 1] + quantities[middle]) / 2).ceil();
  }

  double? _averageIntervalDays() {
    if (purchases.length < 2) return null;
    var total = 0.0;
    for (var i = 1; i < purchases.length; i++) {
      total += purchases[i].$1
          .toUtc()
          .difference(purchases[i - 1].$1.toUtc())
          .inDays;
    }
    return total / (purchases.length - 1);
  }
}
