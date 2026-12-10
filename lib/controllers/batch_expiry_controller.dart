import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:core/core.dart';

import '../domains/intake/api.dart';
import '../interfaces/i_auth_service.dart';
import '../models/product_model.dart';
import '../services/collection_service.dart';
import '../services/open_food_facts_client.dart';
import '../services/product_service.dart';
import '../utils/barcode_scan_action.dart';
import 'collection_preferences_controller.dart';

/// One expiry saved during a batch session.
class RegisteredExpiry {
  final String name;
  final DateTime date;
  final int quantity;

  final bool estimated;

  const RegisteredExpiry({
    this.estimated = false,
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
  final CollectionPreferencesController _preferences;
  final IAuthService _auth;

  /// The session's open receipt lines (S4): what a scanned barcode can
  /// still match. Null only where a caller wired no receipt flow at all.
  final IntakeReceiptLineTracker? receiptLines;
  final String? collectionId;

  BatchExpiryController({
    required ProductService products,
    required CollectionService collections,
    required CollectionPreferencesController preferences,
    required IAuthService auth,
    this.receiptLines,
    this.collectionId,
  }) : _products = products,
       _collections = collections,
       _preferences = preferences,
       _auth = auth;

  /// Units of [product] its open receipt line still holds; 0 when the
  /// product is not a tracked line of this session.
  int openReceiptUnitsOf(Product product) =>
      receiptLines?.openUnitsFor(product.id) ?? 0;

  /// The chain [product]'s receipt line was bought at, when it is tracked.
  String? receiptChainOf(Product product) =>
      receiptLines?.entryFor(product.id)?.chain;

  /// Open receipt lines of this session, including ones outside the three
  /// barcode-less suggestions.
  List<Product> get openReceiptLines {
    final lines = [
      for (final product in owned)
        if (openReceiptUnitsOf(product) > 0) product,
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return lines;
  }

  /// True when a line this scan can still match is not among the shortcuts.
  bool get hasMoreReceiptLines {
    final shown = {for (final line in receiptCandidates) line.id};
    return openReceiptLines.any((line) => !shown.contains(line.id));
  }

  List<Product> owned = [];
  Product? selected;
  bool creating = false;
  String draftName = '';
  String? draftBarcode;
  List<Product> receiptCandidates = const [];
  String? receiptBarcode;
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

  final _local = SharedPreferencesAsync();
  bool _restored = false;
  bool _disposed = false;

  String? get _progressKey {
    final user = _auth.getUserId();
    return user == null
        ? null
        : 'expirySession.${jsonEncode([user, collectionId])}';
  }

  Future<void> completeSession() async {
    if (_progressKey case final key?) await _local.remove(key);
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  Future<void> load() async {
    owned = await _products.getProducts(_auth.getUserId());
    if (!_restored && _progressKey != null) {
      _restored = true;
      try {
        final rows = await _local.getStringList(_progressKey!);
        if (registered.isEmpty && rows != null) {
          for (final row in rows) {
            final data = jsonDecode(row);
            if (data case [
              String name,
              String date,
              int quantity,
              bool estimated,
            ]) {
              final parsed = DateTime.tryParse(date);
              if (parsed != null) {
                registered.add(
                  RegisteredExpiry(
                    name: name,
                    date: parsed,
                    quantity: quantity,
                    estimated: estimated,
                  ),
                );
              }
            }
          }
        }
      } catch (error) {
        debugPrint('Could not restore the expiry session: $error');
      }
    }
    notifyListeners();
  }

  Future<void> _recordProgress(String? key) async {
    if (key != null) {
      try {
        await _local.setStringList(key, [
          for (final r in registered)
            jsonEncode([
              r.name,
              r.date.toIso8601String(),
              r.quantity,
              r.estimated,
            ]),
        ]);
      } catch (error) {
        debugPrint('Could not cache the saved expiry session: $error');
      }
    }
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
    receiptCandidates = const [];
    receiptBarcode = null;
    selected = product;
    creating = false;
    _takeProduct();
    notifyListeners();
  }

  void startNew(String name, {String? barcode, List<String> tags = const []}) {
    receiptCandidates = const [];
    receiptBarcode = null;
    selected = null;
    creating = true;
    draftName = name;
    draftBarcode = barcode;
    draftTags = tags;
    _takeProduct();
    notifyListeners();
  }

  /// Starts a fresh expiry entry for the newly selected product.
  void _takeProduct() {
    date = null;
    estimated = false;
    estimateBasis = null;
    scannedAt = DateTime.now();
  }

  void setName(String name) {
    draftName = name;
    notifyListeners();
  }

  void clearProduct() {
    receiptCandidates = const [];
    receiptBarcode = null;
    selected = null;
    creating = false;
    draftName = '';
    draftBarcode = null;
    date = null;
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
    final median = product?.observedShelfLifeDays;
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
    date = ObservedShelfLife.expiryDate(at, days);
    estimated = true;
    estimateBasis = basis;
    notifyListeners();
    return true;
  }

  void setQuantity(int value) {
    if (value < 1 ||
        (receiptBarcode != null && value > openReceiptUnitsOf(selected!))) {
      return;
    }
    quantity = value;
    notifyListeners();
  }

  /// Matches an exact open receipt line first. Otherwise an owned product or
  /// new draft is shown alongside any suggested receipt lines.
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

  void chooseReceiptLine(Product product, String barcode) {
    final at = scannedAt;
    // A suggested receipt line can replace the product from the current scan.
    final scannedDate = receiptCandidates.contains(product) && !estimated
        ? date
        : null;
    select(product);
    date = scannedDate;
    scannedAt = at ?? scannedAt;
    receiptBarcode = barcode;
    quantity = openReceiptUnitsOf(product);
    notifyListeners();
  }

  Future<void> _handleBarcode(
    String barcode,
    String languageCode, {
    String? name,
    List<String> tags = const [],
  }) async {
    final normalized = ProductService.normalizeBarcode(barcode);
    final storeCode = ProductService.isStoreBarcode(normalized);
    final open = owned.where((p) => openReceiptUnitsOf(p) > 0);
    final exact = open.where(
      (p) =>
          p.barcode != null &&
          ProductService.normalizeBarcode(p.barcode!) == normalized,
    );
    final firstMatch = exact.firstOrNull;
    if (firstMatch != null) {
      if (!storeCode || exact.skip(1).isEmpty) {
        return chooseReceiptLine(firstMatch, normalized);
      }
      startNew('', barcode: normalized);
      receiptCandidates = exact.toList();
      return;
    }

    final userId = _auth.getUserId();
    final existing = userId == null || storeCode
        ? null
        : await _products.findOwnedByBarcode(userId, barcode);
    var resolved = storeCode ? null : existing?.name ?? name;
    if (!storeCode && resolved == null && existing == null) {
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
    if (existing != null) {
      select(existing);
      draftBarcode = normalized;
    } else {
      startNew(
        resolved ?? '',
        barcode: normalized,
        tags: storeCode ? [] : tags,
      );
    }
    final matcher = FuzzyMatcher(minConfidence: 0);
    final query = LineItem(
      id: barcode,
      rawName: resolved ?? '',
      normalizedName: (resolved ?? '').toLowerCase(),
    );
    // A suggested line is scored by the label this session's tracker holds
    // for it; a product with no tracked label cannot be suggested.
    double score(Product p) {
      final lineName = receiptLines?.entryFor(p.id)?.lineName;
      if (lineName == null || lineName.trim().isEmpty) return 0;
      return matcher.match(query, [
        CatalogProduct(id: p.id, name: lineName),
      ]).confidence;
    }

    final suggestions = open.where((p) => p.barcode == null).toList()
      ..sort((a, b) => score(b).compareTo(score(a)));
    receiptCandidates = suggestions.take(3).toList();
  }

  /// Saves the expiry on the selected or new product and resets the form. A
  /// failure to place a new product in its inventory is thrown after the
  /// expiry itself was registered.
  Future<void> save() async {
    final expiry = date;
    if (!canSave || expiry == null) return;
    saving = true;
    notifyListeners();
    // The signed-in user can change while the write is pending.
    final progressKey = _progressKey;
    String? newProductId;
    try {
      final Product saved;
      if (selected case final product?) {
        saved = receiptBarcode != null
            ? await _products.matchReceiptLine(
                product,
                receiptBarcode!,
                expiry,
                quantity: quantity,
                estimated: estimated,
                registeredAt: scannedAt ?? DateTime.now(),
                fromHistory: estimateBasis == ExpiryEstimateBasis.history,
              )
            : await _products.addExpiry(
                product.id,
                expiry,
                quantity: quantity,
                estimated: estimated,
                fromHistory: estimateBasis == ExpiryEstimateBasis.history,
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
        RegisteredExpiry(
          name: saved.name,
          date: expiry,
          quantity: quantity,
          estimated: estimated,
        ),
      );
      await _recordProgress(progressKey);
      clearProduct();
      date = null;
      quantity = 1;
    } on ReceiptLineChanged {
      // The cached line is stale, so it has to be chosen again.
      clearProduct();
      quantity = 1;
      await load();
      rethrow;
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
