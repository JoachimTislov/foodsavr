import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/controllers/pending_items_controller.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/source_adapter.dart';
import 'package:foodsavr/features/third_party_integration/oauth_controller.dart';
import 'package:foodsavr/features/third_party_integration/services/import_service.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/platform/storage/local_key_value_store.dart';
import 'package:foodsavr/services/feature_module_registry.dart';
import 'package:foodsavr/services/feature_module_resolver.dart';
import 'package:foodsavr/services/ingestion_pipeline.dart';
import 'package:foodsavr/services/product_service.dart';
import 'package:injectable/injectable.dart';
import 'package:logger/logger.dart';

/// Syncs connected-store purchases into inventory from the Intake Import view.
@lazySingleton
class StorePurchaseSyncController extends ChangeNotifier {
  StorePurchaseSyncController(
    this._authService,
    this._importService,
    this._products,
    this._pending,
    this._oauth,
    this._store,
    this._logger, {
    FeatureModuleResolver? modules,
  }) : _modules = modules {
    _modules?.addListener(_onModulesChanged);
  }

  static const _domain = 'store_purchase_sync';
  static const _seenKey = 'seen';

  final IAuthService _authService;
  final ImportService _importService;
  final ProductService _products;
  final PendingItemsController _pending;
  final OAuthController _oauth;
  final LocalKeyValueStore _store;
  final Logger _logger;
  final FeatureModuleResolver? _modules;

  bool get _isStorePurchaseSyncEnabled =>
      _modules?.isEnabled(FeatureModuleIds.storePurchaseSync) ?? true;

  void _onModulesChanged() {
    if (!_isStorePurchaseSyncEnabled && _canSync) {
      _canSync = false;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _modules?.removeListener(_onModulesChanged);
    super.dispose();
  }

  bool _syncing = false;
  bool _canSync = false;
  int _lastSavedCount = 0;
  int _lastReviewCount = 0;
  String? _error;

  bool get syncing => _syncing;
  bool get canSync => _canSync;
  int get lastSavedCount => _lastSavedCount;
  int get lastReviewCount => _lastReviewCount;
  String? get error => _error;

  /// Reloads store connections and whether Sync purchases should appear.
  Future<void> refreshAvailability() async {
    if (!_isStorePurchaseSyncEnabled) {
      _canSync = false;
      notifyListeners();
      return;
    }
    await _oauth.loadConnections();
    _canSync = _hasConnectedPurchaseHistory();
    notifyListeners();
  }

  /// Imports purchases from every connected store that can deliver history.
  ///
  /// Accepted lines go through [ProductService.addProduct]. Withheld lines
  /// are queued on [PendingItemsController.queueLoyaltyReview]. Replay keys
  /// persist per owner so a second sync of the same transactions adds no
  /// duplicate saved lines.
  Future<void> syncPurchases() async {
    if (_syncing) return;
    if (!_isStorePurchaseSyncEnabled) {
      _canSync = false;
      notifyListeners();
      return;
    }
    final userId = _authService.getUserId();
    if (userId == null || userId.isEmpty) return;

    _syncing = true;
    _error = null;
    notifyListeners();
    try {
      await refreshAvailability();
      if (!_canSync) return;

      List<CatalogProduct>? catalog;
      try {
        final owned = await _products.getProducts(userId);
        if (owned.isNotEmpty) {
          catalog = IngestionPipeline.catalogFromProducts(owned);
        }
      } catch (error, stack) {
        _logger.w(
          'Store purchase sync: catalog unavailable; importing every valid line',
          error: error,
          stackTrace: stack,
        );
      }

      final seen = await _loadSeen(userId);
      final result = await _importService.importTransactions(
        catalog: catalog,
        saveProduct: _products.addProduct,
        seenTransactions: seen,
      );
      await _saveSeen(userId, seen);
      _pending.queueLoyaltyReview(
        userId: userId,
        items: [...result.pendingItems, ...result.rejectedItems],
      );
      _lastSavedCount = result.products.length;
      _lastReviewCount = [
        for (final item in [...result.pendingItems, ...result.rejectedItems])
          if (item.requiresReview) item,
      ].length;
    } catch (error, stack) {
      _logger.e('Store purchase sync failed', error: error, stackTrace: stack);
      _error = error.toString();
    } finally {
      _syncing = false;
      notifyListeners();
    }
  }

  bool _hasConnectedPurchaseHistory() {
    for (final connection in _oauth.connections) {
      if (!connection.isConnected) continue;
      final adapter = _oauth.sources.byId(connection.sourceId);
      if (adapter != null &&
          adapter.capabilities.contains(SourceCapability.purchaseHistory)) {
        return true;
      }
    }
    return false;
  }

  Future<Set<String>> _loadSeen(String ownerId) async {
    final raw = await _store
        .scopeForOwner(_domain, OwnerId(ownerId))
        .getString(_seenKey);
    if (raw == null || raw.trim().isEmpty) return <String>{};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return <String>{};
      return {
        for (final item in decoded)
          if (item is String && item.isNotEmpty) item,
      };
    } catch (_) {
      return <String>{};
    }
  }

  Future<void> _saveSeen(String ownerId, Set<String> seen) {
    return _store
        .scopeForOwner(_domain, OwnerId(ownerId))
        .setString(_seenKey, jsonEncode(seen.toList()..sort()));
  }
}
