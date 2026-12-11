import 'package:flutter/foundation.dart';

import 'list_query.dart';

import '../interfaces/i_auth_service.dart';
import '../models/collection_model.dart';
import '../models/stocked_product.dart';
import '../services/collection_service.dart';
import '../services/owned_stock.dart';
import '../services/product_service.dart';
import '../utils/collection_types.dart';
import '../utils/view_mode_helper.dart';

/// Manages the product list state for a product list view, keeping the view
/// free of service logic and manual setState calls.
///
/// Refreshes fetch products and the user's collections concurrently and
/// publish a single state change once both complete, so a refresh triggers
/// one rebuild of the watching widgets instead of several sequential ones.
class ProductListController extends ChangeNotifier {
  final ProductService _productService;
  final OwnedStock _stock;
  final CollectionService _collectionService;
  final IAuthService _authService;
  final bool _showGlobalProducts;

  ProductListController({
    required ProductService productService,
    required OwnedStock stock,
    required CollectionService collectionService,
    required IAuthService authService,
    bool showGlobalProducts = false,
  }) : _productService = productService,
       _stock = stock,
       _collectionService = collectionService,
       _authService = authService,
       _showGlobalProducts = showGlobalProducts {
    _stock.addListener(_onStockChanged);
  }

  List<Collection> collections = const [];
  Map<String, Set<String>> _collectionProductIds = const {};
  List<StockedProduct> _products = const [];
  Map<String, List<String>> _productInventories = const {};
  ProductViewMode _viewMode = ProductViewMode.normal;
  bool _disposed = false;

  /// Set when fetching inventory names failed during the last [load];
  /// the product list itself is still published.
  Object? inventoryLoadError;

  List<StockedProduct> get products => _products;
  List<StockedProduct> queryProducts(ListQuery query, int expiringSoonDays) =>
      query.apply(
        _products,
        now: DateTime.now(),
        expiringSoonDays: expiringSoonDays,
        collectionProductIds: _collectionProductIds,
      );

  Map<String, List<String>> get productInventories => _productInventories;
  ProductViewMode get viewMode => _viewMode;

  /// The signed-in user at the start of the last [load]; null when signed out
  /// (or when showing global products, which are not user-scoped).
  String? get userId => _showGlobalProducts ? null : _authService.getUserId();

  /// Applies the view mode and notifies only when it changed.
  void setViewMode(ProductViewMode mode) {
    if (_viewMode == mode) return;
    _viewMode = mode;
    notifyListeners();
  }

  /// Loads products (and the inventory map for the details view mode)
  /// for the current user and notifies listeners once both complete.
  /// Completes normally when there is no signed-in user (state is cleared).
  Future<void> load({bool forceRefresh = false}) async {
    final userId = _showGlobalProducts ? null : _authService.getUserId();
    if (!_showGlobalProducts && userId == null) {
      if (_disposed) return;
      _products = const [];
      collections = const [];
      _collectionProductIds = const {};
      _productInventories = const {};
      inventoryLoadError = null;
      notifyListeners();
      return;
    }

    final productsFuture = _showGlobalProducts
        ? _productService.getAllProducts().then(
            (found) => [
              for (final product in found) StockedProduct(product: product),
            ],
          )
        : _stock.list(userId, forceRefresh: forceRefresh);

    Object? inventoryError;
    final collectionsFuture = _showGlobalProducts || userId == null
        ? Future.value(const <Collection>[])
        : _collectionService.getCollectionsForUser(userId).catchError((
            Object e,
          ) {
            inventoryError = e;
            return const <Collection>[];
          });

    final results = await Future.wait([productsFuture, collectionsFuture]);
    if (_disposed) return;
    final products = results[0] as List<StockedProduct>;
    collections = results[1] as List<Collection>;
    _collectionProductIds = {
      for (final collection in collections)
        collection.id: collection.productIds.toSet(),
    };

    _products = products;
    inventoryLoadError = inventoryError;
    if (inventoryError == null) {
      final productIds = products.map((p) => p.id).toSet();
      final inventoryMap = <String, List<String>>{};
      for (final collection in collections) {
        if (collection.type != CollectionType.inventory) continue;
        for (final pid in collection.productIds) {
          if (productIds.contains(pid)) {
            inventoryMap.putIfAbsent(pid, () => []).add(collection.name);
          }
        }
      }
      _productInventories = inventoryMap;
    } else {
      _productInventories = const {};
    }
    if (_disposed) return;
    notifyListeners();
  }

  /// A local delete already updated [OwnedStock]; publish that list without
  /// waiting for another fetch.
  void _onStockChanged() {
    if (_disposed || _showGlobalProducts) return;
    final userId = _authService.getUserId();
    if (userId == null) return;
    final next = _stock.peek(userId);
    if (next == null) return;
    _products = next;
    final ids = next.map((product) => product.id).toSet();
    _productInventories = {
      for (final entry in _productInventories.entries)
        if (ids.contains(entry.key)) entry.key: entry.value,
    };
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _stock.removeListener(_onStockChanged);
    super.dispose();
  }
}
