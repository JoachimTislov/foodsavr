/// Shared fakes for the suggestions domain, for the tests of other domains.
library;

import '../../contracts/ids.dart';
import 'api.dart';

/// An in-memory [SuggestionsApi] for tests.
///
/// Every call is recorded, and every answer comes from the canned maps, so
/// a caller's tests run without history, inventory, or a store.
class FakeSuggestionsApi implements SuggestionsApi {
  /// The answers of [SuggestionsApi.getShoppingSuggestions], by owner id.
  final Map<String, List<ShoppingSuggestion>> suggestionsByOwner = {};

  /// The answers of the learned-shelf-life reads, by owner id.
  final Map<String, Map<ProductId, LearnedShelfLife>> shelfLivesByOwner = {};

  /// Every [SuggestionsApi.invalidateCache] call, in order.
  final List<OwnerId> invalidated = [];

  /// Every shopping-suggestions read, as `(owner, limit, refresh)`.
  final List<(OwnerId, int, bool)> suggestionCalls = [];

  /// Every single-product shelf-life read, as `(owner, product, refresh)`.
  final List<(OwnerId, ProductId, bool)> shelfLifeCalls = [];

  /// Every list-all shelf-life read, as `(owner, refresh)`.
  final List<(OwnerId, bool)> listShelfLifeCalls = [];

  @override
  Future<List<ShoppingSuggestion>> getShoppingSuggestions(
    OwnerId ownerId, {
    int limit = 20,
    bool refresh = false,
  }) async {
    suggestionCalls.add((ownerId, limit, refresh));
    return (suggestionsByOwner[ownerId.value] ?? const []).take(limit).toList();
  }

  @override
  Future<LearnedShelfLife?> getLearnedShelfLife(
    OwnerId ownerId,
    ProductId productId, {
    bool refresh = false,
  }) async {
    shelfLifeCalls.add((ownerId, productId, refresh));
    return shelfLivesByOwner[ownerId.value]?[productId];
  }

  @override
  Future<Map<ProductId, LearnedShelfLife>> listLearnedShelfLives(
    OwnerId ownerId, {
    bool refresh = false,
  }) async {
    listShelfLifeCalls.add((ownerId, refresh));
    return Map.of(shelfLivesByOwner[ownerId.value] ?? const {});
  }

  @override
  Future<void> invalidateCache(OwnerId ownerId) async {
    invalidated.add(ownerId);
    suggestionsByOwner.remove(ownerId.value);
    shelfLivesByOwner.remove(ownerId.value);
  }
}
