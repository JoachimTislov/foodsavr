import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:injectable/injectable.dart';
import 'package:logger/logger.dart';

import '../interfaces/i_auth_service.dart';
import '../interfaces/i_receipt_repository.dart';
import '../models/collection_model.dart';
import '../models/dashboard_insights.dart';
import '../models/stocked_product.dart';
import '../models/receipt_record.dart';
import '../models/waste_insight.dart';
import '../services/collection_service.dart';
import '../services/insights/insight_generator.dart';
import '../services/owned_stock.dart';
import '../utils/collection_types.dart';
import 'collection_preferences_controller.dart';

/// Holds the dashboard state and the logic to load it, keeping the view free
/// of service logic and manual setState calls. The view rebuilds reactively
/// via watch_it when this notifier changes.
@lazySingleton
class DashboardController extends ChangeNotifier {
  final IAuthService _authService;
  final CollectionService _collectionService;
  final CollectionPreferencesController _preferences;
  final IReceiptRepository _receipts;
  final InsightGenerator<WasteInsight> _wasteGenerator;
  final Logger _logger;
  final OwnedStock _stock;

  DashboardController(
    this._authService,
    this._collectionService,
    this._preferences,
    this._receipts,
    this._wasteGenerator,
    this._logger,
    this._stock,
  ) {
    _preferences.addListener(_onPreferencesChanged);
    _stock.addListener(_onStockChanged);
  }

  List<StockedProduct> estimatedProducts = const [];
  List<StockedProduct> _expired = const [];
  List<StockedProduct> _expiringSoon = const [];
  List<Collection> _inventories = const [];
  List<Collection> _shoppingLists = const [];
  Map<String, int> _productCounts = const {};
  DashboardInsights _insights = const DashboardInsights();
  bool _isEmptyAccount = false;
  WasteInsight? _waste;
  List<ReceiptRecord> _receiptRecords = const [];
  int _loadGeneration = 0;
  int? _loadedExpiringSoonDays;
  bool _expiredBannerDismissed = false;

  /// Products with an expired quantity, oldest first.
  List<StockedProduct> get expired => _expired;

  /// Whether the "Expired" section banner shows: it renders while there are
  /// expired products and the user has not dismissed it this session.
  bool get expiredBannerVisible =>
      !_expiredBannerDismissed && _expired.isNotEmpty;

  /// Hides the "Expired" section banner for this session.
  void dismissExpiredBanner() {
    if (_expiredBannerDismissed) return;
    _expiredBannerDismissed = true;
    notifyListeners();
  }

  List<StockedProduct> get expiringSoon => _expiringSoon;
  List<Collection> get inventories => _inventories;
  List<Collection> get shoppingLists => _shoppingLists;

  /// Product count per collection ID. Empty when the counts could not be
  /// resolved.
  Map<String, int> get productCounts => _productCounts;

  /// The counts behind the insight tiles.
  DashboardInsights get insights => _insights;

  /// Null until loaded, and when it could not be computed.
  WasteInsight? get waste => _waste;

  /// Whether the user has no inventory, shopping list or product yet.
  bool get isEmptyAccount => _isEmptyAccount;

  /// Loads the dashboard data for the current user and notifies listeners.
  /// Completes normally when there is no signed-in user (state is cleared).
  /// Stale loads are discarded: if the signed-in user changes (or signs out)
  /// while a load is pending, the older results are never published.
  Future<void> load({bool forceRefresh = false}) async {
    final generation = ++_loadGeneration;
    final expiringSoonDays = _preferences.expiringSoonDays;
    _loadedExpiringSoonDays = expiringSoonDays;
    final userId = _authService.getUserId();
    if (userId == null) {
      estimatedProducts = const [];
      _expired = const [];
      _expiringSoon = const [];
      _inventories = const [];
      _shoppingLists = const [];
      _productCounts = const {};
      _insights = const DashboardInsights();
      _waste = null;
      _isEmptyAccount = false;
      notifyListeners();
      return;
    }

    final products = await _stock.list(userId, forceRefresh: forceRefresh);
    final expired = _visibleExpired(products);
    final expiringSoon = OwnedStock.soonOf(
      products,
      expiringSoonDays: expiringSoonDays,
    );
    final collections = await _collectionService.getCollectionsForUser(userId);

    if (generation != _loadGeneration) return;
    final productCounts = await _resolveCounts(userId, collections);
    final receipts = _receiptRecords = await _loadReceipts(userId);
    final waste = await _loadWaste(userId);

    if (generation != _loadGeneration) return;

    estimatedProducts = products
        .where((p) => p.expiries.any((entry) => entry.estimated))
        .toList();
    _expired = expired;
    _expiringSoon = expiringSoon;
    _inventories = _ofType(collections, CollectionType.inventory);
    _shoppingLists = _ofType(collections, CollectionType.shoppingList);
    _productCounts = productCounts;
    _insights = _buildInsights(products, receipts);
    _waste = waste;
    _isEmptyAccount = collections.isEmpty && products.isEmpty;
    notifyListeners();
  }

  DashboardInsights _buildInsights(
    List<StockedProduct> products,
    List<ReceiptRecord> receipts,
  ) {
    final since = DateTime.now().subtract(
      const Duration(days: DashboardInsights.recentReceiptDays),
    );
    return DashboardInsights(
      productCount: products.length,
      expiringSoonCount: _expiringSoon.length,
      expiredCount: _expired.length,
      hasExpiries: products.any((product) => product.expiries.isNotEmpty),
      shoppingListCount: _shoppingLists.length,
      shoppingListItemCount: [
        for (final list in _shoppingLists)
          _productCounts[list.id] ?? list.itemCount,
      ].fold(0, (sum, count) => sum + count),
      receiptCount: receipts.length,
      recentReceiptItemCount: [
        for (final receipt in receipts)
          if (receipt.occurredAt.isAfter(since)) receipt.itemCount,
      ].fold(0, (sum, count) => sum + count),
    );
  }

  /// Receipts only feed an insight, so a failure never fails the dashboard.
  Future<List<ReceiptRecord>> _loadReceipts(String userId) async {
    try {
      return await _receipts.list(userId);
    } catch (e) {
      _logger.w('Could not load the dashboard receipts: $e');
      return const [];
    }
  }

  Future<WasteInsight?> _loadWaste(String userId) async {
    try {
      return await _wasteGenerator.generate(userId);
    } catch (e) {
      _logger.w('Could not compute the waste insight: $e');
      return null;
    }
  }

  List<Collection> _ofType(List<Collection> collections, CollectionType type) =>
      [
        for (final collection in collections)
          if (collection.type == type) collection,
      ];

  /// The expired products the dashboard shows: products expired more than
  /// [maxExpiredDaysShown] days are hidden from the "Expired" section and
  /// the lists derived from it (#1020 item 3).
  static const int maxExpiredDaysShown = 7;

  List<StockedProduct> _visibleExpired(List<StockedProduct> products) => [
    for (final product in OwnedStock.expiredOf(products))
      if ((product.daysUntilFirstExpiry(expired: true) ?? 0) >=
          -maxExpiredDaysShown)
        product,
  ];

  /// The counts only decorate the collection cards, so a failure never fails
  /// the dashboard.
  Future<Map<String, int>> _resolveCounts(
    String userId,
    List<Collection> collections,
  ) async {
    if (collections.isEmpty) return const {};
    try {
      return await _collectionService.resolveCounts(userId, collections);
    } catch (e) {
      _logger.w('Could not resolve the dashboard product counts: $e');
      return const {};
    }
  }

  /// Refreshes the synced preferences, then reloads, so a window changed on
  /// another device applies on pull-to-refresh.
  Future<void> refresh() async {
    await _preferences.load();
    await load(forceRefresh: true);
  }

  /// Reloads when a synced or edited preference changes the expiring-soon
  /// window after the dashboard was already loaded. Errors on this background
  /// path are logged; the next explicit refresh surfaces them.
  void _onPreferencesChanged() {
    final loaded = _loadedExpiringSoonDays;
    if (loaded != null && loaded != _preferences.expiringSoonDays) {
      unawaited(
        load().catchError((Object e) {
          _logger.w('Dashboard reload after a preference change failed: $e');
        }),
      );
    }
  }

  /// A local delete already updated [OwnedStock]; publish that list without
  /// waiting for another fetch.
  void _onStockChanged() {
    final userId = _authService.getUserId();
    if (userId == null) return;
    final products = _stock.peek(userId);
    if (products == null) return;
    estimatedProducts = products
        .where((p) => p.expiries.any((entry) => entry.estimated))
        .toList();
    _expired = _visibleExpired(products);
    _expiringSoon = OwnedStock.soonOf(
      products,
      expiringSoonDays: _preferences.expiringSoonDays,
    );
    _insights = _buildInsights(products, _receiptRecords);
    _isEmptyAccount =
        _inventories.isEmpty && _shoppingLists.isEmpty && products.isEmpty;
    notifyListeners();
  }

  @override
  void dispose() {
    _preferences.removeListener(_onPreferencesChanged);
    _stock.removeListener(_onStockChanged);
    super.dispose();
  }
}
