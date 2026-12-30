/// The suggestions domain's public boundary (ADR 0013, #766).
///
/// Suggestions owns only derived, replaceable caches: smart shopping
/// suggestions and shelf life learned from history. It owns no source data
/// and no collection of its own — it reads through the history, inventory,
/// and catalog APIs, and its caches live in the local key-value store,
/// where they can be deleted and rebuilt at any time.
library;

import 'package:contracts/ids.dart';
import 'package:contracts/product_snapshot.dart';

export 'src/derived_suggestions_api.dart';
export 'src/suggestions_cache.dart';

/// Why a product is suggested for the next shopping run.
enum ShoppingSuggestionReason {
  /// The owner had the product and the current stock is zero.
  depleted,

  /// The owner bought the product repeatedly, at a learnable interval.
  frequentPurchase,

  /// The current stock expires within the suggestion window.
  expiringSoon,
}

/// One product the owner is nudged to buy next.
final class ShoppingSuggestion {
  const ShoppingSuggestion({
    required this.product,
    required this.suggestedQuantity,
    required this.reason,
    required this.score,
    this.averageIntervalDays,
    this.lastConsumedAt,
  });

  /// The product to buy, with its catalog-enriched facts.
  final ProductSnapshot product;

  /// How many units to buy; always at least one.
  final int suggestedQuantity;

  /// The primary reason this product ranks at all.
  final ShoppingSuggestionReason reason;

  /// The ranking weight; higher comes first. Ties break by product name
  /// and then id, so the order is deterministic.
  final double score;

  /// The mean interval between the product's recorded buys, in days, when
  /// at least two buys exist.
  final double? averageIntervalDays;

  /// When the product was last consumed, when it ever was.
  final DateTime? lastConsumedAt;

  @override
  bool operator ==(Object other) =>
      other is ShoppingSuggestion &&
      other.product == product &&
      other.suggestedQuantity == suggestedQuantity &&
      other.reason == reason &&
      other.score == score &&
      other.averageIntervalDays == averageIntervalDays &&
      other.lastConsumedAt?.toUtc() == lastConsumedAt?.toUtc();

  @override
  int get hashCode => Object.hash(
    runtimeType,
    product,
    suggestedQuantity,
    reason,
    score,
    averageIntervalDays,
    lastConsumedAt?.toUtc(),
  );

  @override
  String toString() =>
      'ShoppingSuggestion($product, $suggestedQuantity, $reason, '
      'score: $score)';
}

/// The shelf life one product has actually kept, learned from its recorded
/// stock events: how long each added batch stood before it was consumed or
/// discarded.
final class LearnedShelfLife {
  const LearnedShelfLife({
    required this.productId,
    required this.medianDays,
    required this.sampleCount,
    required this.minDays,
    required this.maxDays,
    required this.updatedAt,
  });

  final ProductId productId;

  /// The median of the learned day deltas; a half sample rounds up.
  final int medianDays;

  /// How many add-to-finish pairs built this value.
  final int sampleCount;

  /// The shortest learned day delta.
  final int minDays;

  /// The longest learned day delta.
  final int maxDays;

  /// When this value was rebuilt.
  final DateTime updatedAt;

  @override
  bool operator ==(Object other) =>
      other is LearnedShelfLife &&
      other.productId == productId &&
      other.medianDays == medianDays &&
      other.sampleCount == sampleCount &&
      other.minDays == minDays &&
      other.maxDays == maxDays &&
      other.updatedAt.toUtc() == updatedAt.toUtc();

  @override
  int get hashCode => Object.hash(
    runtimeType,
    productId,
    medianDays,
    sampleCount,
    minDays,
    maxDays,
    updatedAt.toUtc(),
  );

  @override
  String toString() =>
      'LearnedShelfLife($productId, median: $medianDays days, '
      'samples: $sampleCount)';
}

/// Serves the owner's derived suggestion caches.
///
/// Every value is a cache: it is rebuilt from history and inventory whenever
/// the cache is missing, stale, or asked for with `refresh: true`, and
/// [invalidateCache] throws it away without touching any source data.
abstract interface class SuggestionsApi {
  /// The owner's ranked shopping suggestions, at most [limit], rebuilt from
  /// history and inventory when [refresh] is true or the cache is cold.
  Future<List<ShoppingSuggestion>> getShoppingSuggestions(
    OwnerId ownerId, {
    int limit = 20,
    bool refresh = false,
  });

  /// The learned shelf life of [productId], or null when history holds no
  /// add-to-finish pair for it.
  Future<LearnedShelfLife?> getLearnedShelfLife(
    OwnerId ownerId,
    ProductId productId, {
    bool refresh = false,
  });

  /// Every learned shelf life of the owner, keyed by product.
  Future<Map<ProductId, LearnedShelfLife>> listLearnedShelfLives(
    OwnerId ownerId, {
    bool refresh = false,
  });

  /// Deletes the owner's whole `suggestions` cache; it rebuilds on the next
  /// read and no source data is touched.
  Future<void> invalidateCache(OwnerId ownerId);
}
