import 'dart:convert';
import 'dart:math' as math;

import 'package:core/core.dart' show Gs1Code, ObservedShelfLife;
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../contracts/ids.dart';
import '../controllers/collection_preferences_controller.dart';
import '../domains/catalog/api.dart';
import '../domains/inventory/api.dart';
import '../domains/intake/api.dart';
import '../interfaces/i_auth_service.dart';
import '../services/product_service.dart' show ReceiptLineChanged;
import '../services/receipt_barcode_mapping.dart';
import '../services/scan_stock_service.dart';
import '../utils/barcode_scan_action.dart';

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

  /// A category or tag default, when there is no history.
  typical,
}

/// State of a batch expiry session: pick or register a product, capture its
/// expiry, save, repeat.
///
/// The products offered are the owner's registrations that hold stock, and
/// every save writes one independent dated inventory entry through the
/// inventory domain (#797); registering a new one writes a personal
/// catalog entry through the catalog domain.
class BatchExpiryController extends ChangeNotifier {
  final CatalogApi _catalog;
  final InventoryEntryApi _inventory;
  final CollectionPreferencesController _preferences;
  final IAuthService _auth;

  /// The session's open receipt lines (S4): what a scanned barcode can
  /// still match, keyed by the registration the line's stock belongs to.
  /// Null only where a caller wired no receipt flow at all.
  final IntakeReceiptLineTracker? receiptLines;
  final String? collectionId;

  BatchExpiryController({
    required CatalogApi catalog,
    required InventoryEntryApi inventory,
    required CollectionPreferencesController preferences,
    required IAuthService auth,
    this.receiptLines,
    this.collectionId,
  }) : _catalog = catalog,
       _inventory = inventory,
       _preferences = preferences,
       _auth = auth;

  /// Units of [product]'s open receipt line; 0 when it is not a tracked
  /// line of this session.
  int openReceiptUnitsOf(CatalogEntry product) =>
      receiptLines?.openUnitsFor(product.id) ?? 0;

  /// The chain [product]'s receipt line was bought at, when it is tracked.
  String? receiptChainOf(CatalogEntry product) =>
      receiptLines?.entryFor(product.id)?.chain;

  /// The same registration with [barcode] remembered, so the next scan of
  /// that code finds this receipt line.
  CatalogEntry _withBarcode(CatalogEntry product, String barcode) =>
      CatalogEntry(
        id: product.id,
        ownerId: product.ownerId,
        name: product.name,
        barcode: barcode,
        brand: product.brand,
        category: product.category,
        defaultShelfLifeDays: product.defaultShelfLifeDays,
        unit: product.unit,
        imageUrl: product.imageUrl,
        source: product.source,
        notes: product.notes,
        tags: product.tags,
        globalProductId: product.globalProductId,
        createdAt: product.createdAt,
        updatedAt: product.updatedAt,
      );

  /// Open receipt lines of this session, including ones outside the three
  /// barcode-less suggestions.
  List<CatalogEntry> get openReceiptLines {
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

  /// The owner's registrations that hold stock, name first.
  List<CatalogEntry> owned = [];
  CatalogEntry? selected;
  bool creating = false;
  String draftName = '';
  String? draftBarcode;
  List<CatalogEntry> receiptCandidates = const [];
  String? receiptBarcode;
  List<String> draftTags = const [];
  DateTime? date;

  /// When the current item was scanned or chosen. [estimate] adds the shelf
  /// life to this instant, and [save] stores it as the entry's registration
  /// time.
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

  OwnerId? get _owner {
    final user = _auth.getUserId();
    return user == null ? null : OwnerId(user);
  }

  Future<void> load() async {
    final owner = _owner;
    if (owner != null) {
      final entries = await _inventory.listEntries(owner);
      final registrations = await _catalog.listPersonal(owner);
      final byId = {for (final r in registrations) r.id: r};
      final seen = <String>{};
      owned = [
        for (final entry in entries)
          if (seen.add(entry.product.productId.value))
            byId[entry.product.productId.value] ??
                CatalogEntry(
                  id: entry.product.productId.value,
                  ownerId: owner,
                  name: entry.product.name,
                  barcode: entry.product.barcode,
                  category: entry.product.category,
                ),
      ]..sort((a, b) => a.name.compareTo(b.name));
      // The confirmed, registered batches an estimate is mediated from,
      // keyed by registration, so estimating never refetches.
      final confirmed = <String, List<(DateTime, DateTime)>>{};
      for (final entry in entries) {
        if (!entry.estimated &&
            entry.expiryDate != null &&
            entry.registeredAt != null) {
          confirmed.putIfAbsent(entry.product.productId.value, () => []).add((
            entry.registeredAt!,
            entry.expiryDate!,
          ));
        }
      }
      _confirmedBatches = confirmed;
    }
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

  /// Own registrations whose name or barcode contains [query].
  List<CatalogEntry> matches(String query) {
    final needle = query.trim().toLowerCase();
    if (needle.isEmpty) return const [];
    return [
      for (final product in owned)
        if (product.name.toLowerCase().contains(needle) ||
            (product.barcode?.contains(needle) ?? false))
          product,
    ];
  }

  void select(CatalogEntry product) {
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

  /// Starts a fresh expiry capture for the newly selected product.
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
  /// The date is the scan time plus the median shelf life of the owner's
  /// confirmed batches of the product, then the registration's own shelf
  /// life, then a tag, category, or name rule; the last stop is the typical
  /// default.
  bool estimate({DateTime? scannedAt}) {
    final at = scannedAt ?? this.scannedAt ?? DateTime.now();
    final entry = selected;
    final owner = _owner;
    var days = 14;
    var basis = ExpiryEstimateBasis.typical;
    if (entry != null && owner != null) {
      final batches = _confirmedBatches[entry.id] ?? const [];
      final resolved = ScanStockService.estimateFromSources(
        observedDays: [
          for (final (registeredAt, expiryDate) in batches)
            if (ObservedShelfLife.sample(
                  registeredAt: registeredAt,
                  expiresAt: expiryDate,
                )
                case final int sample)
              sample,
        ],
        defaultShelfLifeDays: entry.defaultShelfLifeDays,
        tags: entry.tags,
        category: entry.category,
        name: entry.name,
      );
      if (resolved != null) {
        days = resolved.days;
        basis = resolved.fromHistory
            ? ExpiryEstimateBasis.history
            : ExpiryEstimateBasis.typical;
      }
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

  /// Matches an exact open receipt line first. Otherwise an own registration
  /// or a new draft is shown alongside any suggested receipt lines.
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
      case CatalogEntry(:final barcode, :final name, :final tags):
        if (barcode == null) {
          startNew(name, tags: tags);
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

  void chooseReceiptLine(CatalogEntry product, String barcode) {
    final at = scannedAt;
    // A suggested receipt line can replace the product from the current
    // scan.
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
    final owner = _owner;
    if (owner == null) return;
    final normalized = normalizeBarcode(barcode);
    final storeCode = isStoreBarcode(normalized);
    final open = owned.where((p) => openReceiptUnitsOf(p) > 0);
    final exact = open.where(
      (p) => p.barcode != null && normalizeBarcode(p.barcode!) == normalized,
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

    var resolved = storeCode ? null : name;
    CatalogEntry? existing;
    if (!storeCode) {
      switch (await _catalog.lookupBarcode(normalized, ownerId: owner)) {
        case final CatalogLookupFound found:
          if (found.entry.ownerId == owner) {
            existing = found.entry;
            resolved = existing.name;
          } else if (resolved == null) {
            resolved = found.entry.name;
            tags = found.entry.tags;
          }
        case CatalogLookupNotFound():
        case CatalogLookupUnavailable():
          break;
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

    // A suggested line is matched by the label this session's tracker holds
    // for it; a registration with no tracked label cannot be suggested.
    final needle = (resolved ?? '').toLowerCase();
    final suggestions = open.where((p) => p.barcode == null).toList()
      ..sort(
        (a, b) =>
            _labelScore(needle, b.id).compareTo(_labelScore(needle, a.id)),
      );
    receiptCandidates = suggestions.take(3).toList();
  }

  double _labelScore(String needle, String id) {
    final lineName = receiptLines?.entryFor(id)?.lineName;
    if (lineName == null || lineName.trim().isEmpty) return 0;
    final normalized = lineName.trim().toLowerCase();
    if (needle.isEmpty) return 0;
    return needle
        .split(' ')
        .where((word) => word.isNotEmpty && normalized.contains(word))
        .length
        .toDouble();
  }

  /// The owner's confirmed, dated, registered batches of stock, keyed by
  /// registration: the samples an estimate is mediated from. Filled by
  /// [load], so estimating never refetches.
  Map<String, List<(DateTime, DateTime)>> _confirmedBatches = const {};

  /// Saves the expiry on the selected or new registration and resets the
  /// form.
  Future<void> save({bool Function()? expiryOn}) async {
    final expiry = date;
    if (!canSave || expiry == null) return;
    final owner = _owner;
    if (owner == null) return;
    saving = true;
    notifyListeners();
    // The signed-in user can change while the write is pending.
    final progressKey = _progressKey;
    final locationId =
        collectionId ?? await _preferences.resolveDefaultInventoryId();
    if (expiryOn != null && !expiryOn()) {
      saving = false;
      notifyListeners();
      return;
    }
    try {
      final CatalogEntry saved;
      final entry = selected;
      if (entry case final product?) {
        final chain = receiptBarcode == null ? null : receiptChainOf(product);
        final lineUnits = receiptBarcode == null
            ? 0
            : openReceiptUnitsOf(product);
        if (receiptBarcode != null && (chain == null || quantity > lineUnits)) {
          throw ReceiptLineChanged();
        }
        var current = product;
        final matchedBarcode = receiptBarcode;
        if (matchedBarcode != null && current.barcode != matchedBarcode) {
          current = await _catalog.savePersonal(
            _withBarcode(current, matchedBarcode),
          );
          if (expiryOn != null && !expiryOn()) return;
        }
        saved = current;
        if (expiryOn != null && !expiryOn()) return;
        await _inventory.addEntry(
          owner,
          product: current.toSnapshot(),
          quantity: quantity,
          operationId: OperationId(_operationId()),
          expiryDate: expiry,
          estimated: estimated,
          estimatedFromHistory:
              estimated && estimateBasis == ExpiryEstimateBasis.history
              ? true
              : null,
          registeredAt: scannedAt,
          locationId: locationId,
        );
        if (receiptBarcode != null) {
          // Matching a receipt line re-dates its open units: they leave the
          // product's undated batches and become this dated batch.
          await _consumeUndated(owner, current.id, quantity);
          final consumed = receiptLines?.consume(current.id, quantity);
          final lineName = consumed?.lineName;
          if (chain != null && lineName != null) {
            try {
              await ReceiptBarcodeMapping().remember(
                owner.value,
                chain,
                lineName,
                receiptBarcode!,
              );
            } catch (error) {
              debugPrint(
                'The local barcode mapping could not be cached: $error',
              );
            }
          }
        }
      } else {
        final registered = await _catalog.savePersonal(
          CatalogEntry(
            id: '',
            ownerId: owner,
            name: draftName.trim(),
            barcode: draftBarcode,
            tags: draftTags,
          ),
        );
        if (expiryOn != null && !expiryOn()) return;
        saved = registered;
        if (expiryOn != null && !expiryOn()) return;
        await _inventory.addEntry(
          owner,
          product: registered.toSnapshot(),
          quantity: quantity,
          operationId: OperationId(_operationId()),
          expiryDate: expiry,
          estimated: estimated,
          estimatedFromHistory:
              estimated && estimateBasis == ExpiryEstimateBasis.history
              ? true
              : null,
          registeredAt: scannedAt,
          locationId: locationId,
        );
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
    await load();
  }

  /// Moves [units] out of [productId]'s undated batches, the deterministic
  /// pool first. Dated batches are a different purchase and stay.
  Future<void> _consumeUndated(
    OwnerId owner,
    String productId,
    int units,
  ) async {
    final undated =
        (await _inventory.listEntries(owner))
            .where(
              (entry) =>
                  entry.product.productId.value == productId &&
                  entry.expiryDate == null &&
                  entry.quantity > 0,
            )
            .toList()
          ..sort((a, b) {
            final aPool = a.id.value.startsWith('p_') ? 0 : 1;
            final bPool = b.id.value.startsWith('p_') ? 0 : 1;
            return aPool.compareTo(bPool);
          });
    var left = units;
    for (final entry in undated) {
      if (left <= 0) break;
      final take = math.min(left, entry.quantity);
      await _inventory.consumeEntry(
        owner,
        entry.id,
        quantity: take,
        operationId: OperationId(_operationId()),
      );
      left -= take;
    }
  }

  int _operations = 0;

  String _operationId() =>
      'batch-${DateTime.now().microsecondsSinceEpoch}-${_operations++}';
}
