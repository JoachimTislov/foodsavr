import 'package:flutter/foundation.dart';
import 'package:foodsavr_core/foodsavr_core.dart';

import '../interfaces/i_auth_service.dart';
import '../models/product_model.dart';
import '../services/collection_service.dart';
import '../services/open_food_facts_client.dart';
import '../services/product_service.dart';
import '../utils/product_add_helper.dart' show BarcodeScanAction;
import 'preferences_controller.dart';

/// One expiry saved during a batch session.
class RegisteredExpiry {
  final String name;
  final DateTime date;
  final int quantity;

  const RegisteredExpiry({
    required this.name,
    required this.date,
    required this.quantity,
  });
}

/// Where [BatchExpiryController.estimate] got the date it proposes.
enum ExpiryEstimateBasis {
  /// Median of this household's earlier confirmed dates for the product.
  history,

  /// [ShelfLifeInferer] category or tag default, when there is no history.
  typical,
}

/// State of a batch expiry session: pick or create a product, capture its
/// expiry, save, repeat.
class BatchExpiryController extends ChangeNotifier {
  final ProductService _products;
  final CollectionService _collections;
  final PreferencesController _preferences;
  final IAuthService _auth;
  final String? collectionId;

  BatchExpiryController({
    required ProductService products,
    required CollectionService collections,
    required PreferencesController preferences,
    required IAuthService auth,
    this.collectionId,
  }) : _products = products,
       _collections = collections,
       _preferences = preferences,
       _auth = auth;

  List<Product> owned = [];
  Product? selected;
  bool creating = false;
  String draftName = '';
  String? draftBarcode;
  List<String> draftTags = const [];
  DateTime? date;

  /// When the current item was scanned or chosen. [estimate] adds the shelf
  /// life to this instant, and [save] stores it as [ExpiryEntry.registeredAt].
  DateTime? scannedAt;

  /// True when [date] was estimated rather than read from the pack.
  bool estimated = false;

  /// [ExpiryEstimateBasis.history] or [ExpiryEstimateBasis.typical] while
  /// [estimated] is true.
  ExpiryEstimateBasis? estimateBasis;

  int quantity = 1;
  bool saving = false;
  final List<RegisteredExpiry> registered = [];

  bool get hasProduct => selected != null || creating;

  String get productName => selected?.name ?? draftName;

  bool get canSave =>
      hasProduct &&
      date != null &&
      !saving &&
      (selected != null || draftName.trim().isNotEmpty);

  Future<void> load() async {
    owned = await _products.getProducts(_auth.getUserId());
    notifyListeners();
  }

  /// Own products whose name or barcode contains [query].
  List<Product> matches(String query) {
    final needle = query.trim().toLowerCase();
    if (needle.isEmpty) return const [];
    return [
      for (final product in owned)
        if (product.name.toLowerCase().contains(needle) ||
            (product.barcode?.contains(needle) ?? false))
          product,
    ];
  }

  void select(Product product) {
    selected = product;
    creating = false;
    _takeProduct();
    notifyListeners();
  }

  void startNew(String name, {String? barcode, List<String> tags = const []}) {
    selected = null;
    creating = true;
    draftName = name;
    draftBarcode = barcode;
    draftTags = tags;
    _takeProduct();
    notifyListeners();
  }

  /// A new product drops an estimate that belonged to the previous one and
  /// records a fresh scan time. A date the user confirmed is left in place.
  void _takeProduct() {
    if (estimated) date = null;
    estimated = false;
    estimateBasis = null;
    scannedAt = DateTime.now();
  }

  void setName(String name) {
    draftName = name;
    notifyListeners();
  }

  void clearProduct() {
    selected = null;
    creating = false;
    draftName = '';
    draftBarcode = null;
    if (estimated) date = null;
    estimated = false;
    estimateBasis = null;
    scannedAt = null;
    notifyListeners();
  }

  /// Records [value] as a confirmed date.
  void setDate(DateTime value) {
    date = value;
    estimated = false;
    estimateBasis = null;
    notifyListeners();
  }

  /// Fills [date] when the pack has no readable date.
  ///
  /// The date is the scan time plus the median shelf life of earlier confirmed
  /// samples for the selected product. Pass [scannedAt] to use that instant;
  /// otherwise the [scannedAt] already recorded for this item, or now, is
  /// used, and the chosen instant is stored. Samples that are estimates, or
  /// that have no [ExpiryEntry.registeredAt], are ignored. With no samples,
  /// the days come from [ShelfLifeInferer] (a tag, then the category).
  /// Returns false when neither source has a number of days.
  bool estimate({DateTime? scannedAt}) {
    final at = scannedAt ?? this.scannedAt ?? DateTime.now();
    final product = selected;
    final samples = <int>[
      for (final entry in product?.expiries ?? const <ExpiryEntry>[])
        if (!entry.estimated)
          if (entry.registeredAt case final registered?)
            ?ObservedShelfLife.sample(
              registeredAt: registered,
              expiresAt: entry.expirationDate,
            ),
    ];
    final median = ObservedShelfLife.median(samples);
    final int days;
    final ExpiryEstimateBasis basis;
    if (median != null) {
      days = median;
      basis = ExpiryEstimateBasis.history;
    } else {
      final typical = ShelfLifeInferer().estimate(
        tags: product?.tags ?? draftTags,
        category: product?.category,
        normalizedName: productName.toLowerCase(),
      );
      days = typical?.days ?? ShelfLifeInferer.defaultDays[FoodCategory.other]!;
      basis = ExpiryEstimateBasis.typical;
    }
    this.scannedAt = at;
    date = at.add(Duration(days: days));
    estimated = true;
    estimateBasis = basis;
    notifyListeners();
    return true;
  }

  void setQuantity(int value) {
    if (value < 1) return;
    quantity = value;
    notifyListeners();
  }

  /// Applies what the barcode scanner returned: an owned product is selected,
  /// an unknown barcode starts a new product named from Open Food Facts.
  ///
  /// A [Gs1Code] is looked up by [Gs1Code.barcode]. Its [Gs1Code.bestExpiry],
  /// when the code carries one, is filled in as a confirmed date. A plain
  /// barcode string is unchanged. [scannedAt] is the moment this was called.
  Future<void> handleScan(Object? result, String languageCode) async {
    final scanned = DateTime.now();
    switch (result) {
      case BarcodeScanAction.addWithoutBarcode:
        startNew('');
      case Gs1Code code:
        await _handleBarcode(code.barcode, languageCode);
        if (code.bestExpiry case final expiry?) setDate(expiry);
      case OffProductData(:final barcode, :final name, :final tags):
        if (barcode == null) {
          startNew(name ?? '', tags: tags);
        } else {
          await _handleBarcode(barcode, languageCode, name: name, tags: tags);
        }
      case String raw when raw.isNotEmpty:
        final code = Gs1Code.parse(raw);
        if (code != null) {
          await _handleBarcode(code.barcode, languageCode);
          if (code.bestExpiry case final expiry?) setDate(expiry);
        } else {
          await _handleBarcode(raw, languageCode);
        }
      default:
        return;
    }
    scannedAt = scanned;
    notifyListeners();
  }

  Future<void> _handleBarcode(
    String barcode,
    String languageCode, {
    String? name,
    List<String> tags = const [],
  }) async {
    final userId = _auth.getUserId();
    final existing = userId == null
        ? null
        : await _products.findOwnedByBarcode(userId, barcode);
    if (existing != null) return select(existing);
    var resolved = name;
    if (resolved == null) {
      final lookup = await _products.lookupByBarcode(
        userId: userId,
        barcode: barcode,
        languageCode: languageCode,
      );
      if (lookup.exact) {
        resolved = lookup.candidates.first.name;
        tags = lookup.candidates.first.tags;
      }
    }
    startNew(
      resolved ?? '',
      barcode: ProductService.normalizeBarcode(barcode),
      tags: tags,
    );
  }

  /// Saves the expiry on the selected or new product and resets the form. A
  /// failure to place a new product in its inventory is thrown after the
  /// expiry itself was registered.
  Future<void> save() async {
    final expiry = date;
    if (!canSave || expiry == null) return;
    saving = true;
    notifyListeners();
    String? newProductId;
    try {
      final Product saved;
      if (selected case final product?) {
        saved = await _products.addExpiry(
          product.id,
          expiry,
          quantity: quantity,
          estimated: estimated,
          registeredAt: scannedAt,
        );
      } else {
        final userId = _auth.getUserId();
        if (userId == null) throw StateError('No signed-in user');
        saved = await _products.createProduct(
          Product(
            id: '',
            name: draftName.trim(),
            description: '',
            userId: userId,
            barcode: draftBarcode,
            tags: draftTags,
            expiries: [
              ExpiryEntry(
                quantity: quantity,
                expirationDate: expiry,
                estimated: estimated,
                registeredAt: scannedAt,
              ),
            ],
          ),
        );
        newProductId = saved.id;
      }
      registered.insert(
        0,
        RegisteredExpiry(name: saved.name, date: expiry, quantity: quantity),
      );
      clearProduct();
      date = null;
      quantity = 1;
    } finally {
      saving = false;
      notifyListeners();
    }
    if (newProductId != null) {
      final target =
          collectionId ?? await _preferences.resolveDefaultInventoryId();
      if (target != null) {
        await _collections.addProductToCollection(target, newProductId);
      }
    }
    await load();
  }
}
