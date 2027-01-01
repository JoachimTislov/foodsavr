import 'package:flutter/foundation.dart';
import 'package:logger/logger.dart';

import '../constants/product_categories.dart';
import '../contracts/ids.dart';
import '../domains/catalog/api.dart';
import '../interfaces/i_auth_service.dart';
import '../models/stocked_product.dart';
import '../services/owned_stock.dart';
import '../services/product_service.dart';
import '../utils/registration_mirror.dart';

/// One row of the personal Products tab: a user-owned base product (catalog
/// identity only, never an expiry date) plus a read-only stock summary
/// projected from inventory entries (#1241).
class PersonalProductRow {
  const PersonalProductRow({required this.entry, this.stockUnits = 0});

  final CatalogEntry entry;

  /// Total units across all stock instances; read-only here.
  final int stockUnits;

  String get id => entry.id;
  String get name => entry.name;
  String? get barcode => entry.barcode;
  String? get brand => entry.brand;
  String? get category => entry.category;
  String? get imageUrl => entry.imageUrl;
}

/// Loads the user's owned base products for the personal Products tab.
///
/// Base products come from the personal catalog (`owners/{ownerId}/catalog`,
/// with the legacy `products` fallback inside [CatalogApi.listPersonal]), so
/// products with zero stock still list. Stock summaries are a read-only
/// projection from [OwnedStock]; no expiry state is exposed or filtered here.
class PersonalProductsController extends ChangeNotifier {
  final CatalogApi _catalog;
  final OwnedStock _stock;
  final IAuthService _auth;
  final ProductService _productService;
  final Logger _logger = Logger(level: Level.off);

  bool _disposed = false;
  List<PersonalProductRow> _rows = const [];
  Map<String, StockedProduct> _stockById = const {};
  String _search = '';
  String? _category;

  PersonalProductsController({
    required CatalogApi catalog,
    required OwnedStock stock,
    required IAuthService auth,
    required ProductService productService,
  }) : _catalog = catalog,
       _stock = stock,
       _auth = auth,
       _productService = productService {
    _stock.addListener(_onStockChanged);
  }

  /// The signed-in user, or null when signed out (state is cleared).
  String? get userId => _auth.getUserId();

  List<PersonalProductRow> get rows => _rows;

  /// Rows matching the current search and category, name first. There is
  /// deliberately no expiry-status filter on this surface.
  List<PersonalProductRow> get filtered {
    final term = _search.trim().toLowerCase();
    final filterCategory = ProductCategory.normalize(_category);
    final results = _rows.where((row) {
      final rowCategory = ProductCategory.normalize(row.category);
      return (filterCategory == null || rowCategory == filterCategory) &&
          (term.isEmpty ||
              row.name.toLowerCase().contains(term) ||
              (row.brand?.toLowerCase().contains(term) ?? false) ||
              (row.barcode?.toLowerCase().contains(term) ?? false));
    }).toList();
    results.sort(
      (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()) == 0
          ? a.id.compareTo(b.id)
          : a.name.toLowerCase().compareTo(b.name.toLowerCase()),
    );
    return results;
  }

  String? get category => _category;

  void searchFor(String value) {
    _search = value;
    notifyListeners();
  }

  void setCategory(String? value) {
    _category = ProductCategory.normalize(value);
    notifyListeners();
  }

  /// The stock projection behind [row], for opening the product detail.
  StockedProduct stockedFor(PersonalProductRow row) {
    final stocked = _stockById[row.id];
    if (stocked != null) return stocked;
    return StockedProduct(
      product: productFromCatalogEntry(row.entry, userId ?? ''),
      nonExpiringQuantity: row.stockUnits,
    );
  }

  /// Loads base products and their stock summaries.
  Future<void> load({bool forceRefresh = false}) async {
    final userId = this.userId;
    if (userId == null) {
      if (_disposed) return;
      _rows = const [];
      _stockById = const {};
      notifyListeners();
      return;
    }
    final owner = OwnerId(userId);
    final entries = await _catalog.listPersonal(owner);
    final stock = await _stock.list(userId, forceRefresh: forceRefresh);
    if (_disposed) return;
    final units = <String, int>{for (final p in stock) p.id: p.quantity};
    _stockById = {for (final p in stock) p.id: p};
    final seen = <String>{};
    final rows = <PersonalProductRow>[
      for (final entry in entries)
        if (seen.add(entry.id))
          PersonalProductRow(entry: entry, stockUnits: units[entry.id] ?? 0),
      // A product that exists only as an inventory snapshot still lists.
      for (final stocked in stock)
        if (seen.add(stocked.id))
          PersonalProductRow(
            entry: CatalogEntry(
              id: stocked.id,
              ownerId: owner,
              name: stocked.name,
              barcode: stocked.barcode,
              category: stocked.category,
              imageUrl: stocked.imageUrl,
            ),
            stockUnits: stocked.quantity,
          ),
    ];
    _rows = rows;
    notifyListeners();
  }

  /// Deletes the base product only: the personal catalog entry and any
  /// legacy `products` document. Stock instances are instance lifecycle and
  /// stay on the inventory/expiry surfaces untouched.
  Future<void> deleteRow(PersonalProductRow row) async {
    final userId = this.userId;
    if (userId == null) return;
    await _catalog.deletePersonal(OwnerId(userId), row.id);
    try {
      await _productService.deleteProduct(row.id);
    } catch (error, stack) {
      // A product that only ever lived in the catalog has no legacy document.
      _logger.w(
        'No legacy product document for ${row.id}',
        error: error,
        stackTrace: stack,
      );
    }
    if (_disposed) return;
    _rows = [
      for (final r in _rows)
        if (r.id != row.id) r,
    ];
    _stockById = {..._stockById}..remove(row.id);
    notifyListeners();
  }

  void _onStockChanged() {
    if (_disposed) return;
    final userId = this.userId;
    if (userId == null) return;
    final next = _stock.peek(userId);
    if (next == null) return;
    final units = <String, int>{for (final p in next) p.id: p.quantity};
    _stockById = {for (final p in next) p.id: p};
    _rows = [
      for (final row in _rows)
        PersonalProductRow(entry: row.entry, stockUnits: units[row.id] ?? 0),
    ];
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _stock.removeListener(_onStockChanged);
    super.dispose();
  }
}
