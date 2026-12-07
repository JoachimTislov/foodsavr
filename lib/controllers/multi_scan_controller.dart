import 'package:flutter/foundation.dart';
import 'package:foodsavr_core/foodsavr_core.dart' show ObservedShelfLife;

import '../models/product_model.dart';
import '../services/barcode_scanner_service.dart';
import '../services/collection_service.dart';
import '../services/ingestion_pipeline.dart';
import '../services/open_food_facts_client.dart';
import '../services/product_service.dart';

class ScannedBatch {
  ScannedBatch(this.barcode, this.scannedAt, this.date);
  final String barcode;
  final DateTime scannedAt;
  DateTime? date;
  bool estimated = false;
  bool fromHistory = false;
  int quantity = 1;
  String? name;
  String? imageUrl;
  List<String> tags = const [];
  bool saved = false;
}

/// Holds the camera session in memory until Done. Successful writes are kept
/// on retry if a later product or the collection update fails.
///
/// Every scanned barcode runs through [BarcodeScannerService.ingestBarcode]
/// (the shared ingestion pipeline): it is normalized, matched against the
/// user's product and Open Food Facts, and given an inferred shelf life. Only
/// an accepted match is named and saved at Done without the form; a pending
/// or rejected one is reviewed in the product form.
class MultiScanController extends ChangeNotifier {
  MultiScanController(
    this.products,
    this.collections,
    this.userId,
    this.scanner,
  );
  final ProductService products;
  final CollectionService collections;
  final String userId;
  final BarcodeScannerService scanner;
  final batches = <ScannedBatch>[];
  (String barcode, DateTime? printed)? _visibleCode;
  final _pending = <Future<void>>{};
  final _savedIds = <String>{};
  bool saving = false;
  bool _closed = false;

  /// A frame without barcodes allows the same package code to be read again.
  void clearFrame() => _visibleCode = null;

  Future<void> accept(
    String barcode,
    String language, {
    DateTime? at,
    DateTime? printed,
  }) async {
    if (saving) return;
    barcode = ProductService.normalizeBarcode(barcode);
    final code = (barcode, printed);
    if (_visibleCode == code) return;
    _visibleCode = code;
    final existing = batches
        .where(
          (b) =>
              b.barcode == barcode &&
              (printed == null
                  ? b.estimated || b.date == null
                  : !b.estimated && b.date == printed) &&
              !b.saved,
        )
        .firstOrNull;
    if (existing != null) {
      existing.quantity++;
      notifyListeners();
      return;
    }
    final batch = ScannedBatch(barcode, at ?? DateTime.now(), printed);
    batches.add(batch);
    notifyListeners();
    final task = _lookup(batch, language);
    _pending.add(task);
    try {
      await task;
    } finally {
      _pending.remove(task);
    }
  }

  Future<void> _lookup(ScannedBatch batch, String language) async {
    try {
      final owned = await products.findOwnedByBarcode(userId, batch.barcode);
      OffProductData? found;
      final result = await scanner.ingestBarcode(
        batch.barcode,
        userId: userId,
        now: batch.scannedAt,
        catalog: owned == null
            ? const []
            : IngestionPipeline.catalogFromProducts([owned]),
        tags: owned?.tags ?? const [],
        category: owned?.category,
        lookupByBarcode: (barcode) async {
          final lookup = await products.lookupByBarcode(
            userId: userId,
            barcode: barcode,
            languageCode: language,
          );
          return found = lookup.exact ? lookup.candidates.first : null;
        },
      );
      final evaluated = result.evaluated;
      if (evaluated.isAccepted) {
        batch.name = owned?.name ?? found?.name;
        batch.imageUrl = found?.imageUrl;
        batch.tags = found?.tags ?? const [];
      }
      if (batch.date == null && batch.name != null) {
        final observed = owned?.observedShelfLifeDays;
        batch.fromHistory = observed != null;
        final days =
            observed ??
            evaluated.shelfLifeDays ??
            ShelfLifeInferer.defaultDays[FoodCategory.other]!;
        batch.date = ObservedShelfLife.expiryDate(batch.scannedAt, days);
        batch.estimated = true;
      }
    } catch (_) {
      // The row stays available for manual registration.
    }
    if (!_closed) notifyListeners();
  }

  void adjust(ScannedBatch batch, int delta) {
    if (saving || batch.saved) return;
    batch.quantity += delta;
    if (batch.quantity <= 0) batches.remove(batch);
    notifyListeners();
  }

  Future<bool> finish(
    String? collectionId,
    Future<bool> Function(Product draft) editUnknown,
  ) async {
    if (saving || batches.isEmpty) return false;
    saving = true;
    notifyListeners();
    try {
      await Future.wait(_pending.toList());
      for (final barcode in batches.map((b) => b.barcode).toSet()) {
        final rows = batches
            .where((b) => b.barcode == barcode && !b.saved)
            .toList();
        if (rows.isEmpty) continue;
        final owned = await products.findOwnedByBarcode(userId, barcode);
        var product =
            owned ??
            Product(
              id: '',
              name: rows.first.name ?? '',
              description: '',
              userId: userId,
              barcode: barcode,
              imageUrl: rows.first.imageUrl,
              tags: rows.first.tags,
            );
        for (final b in rows) {
          product = b.date == null
              ? product.copyWith(
                  nonExpiringQuantity: product.nonExpiringQuantity + b.quantity,
                )
              : product.withExpiry(
                  b.date!,
                  quantity: b.quantity,
                  estimated: b.estimated,
                  fromHistory: b.fromHistory,
                  registeredAt: b.scannedAt,
                );
        }
        if (product.name.isEmpty) {
          if (!await editUnknown(product)) {
            // The form can create the product and still report failure; the
            // rows must not be applied to it again on retry.
            final created = await products.findOwnedByBarcode(userId, barcode);
            if (created != null) {
              _savedIds.add(created.id);
              for (final b in rows) {
                b.saved = true;
              }
            }
            return false;
          }
        } else if (owned == null) {
          _savedIds.add((await products.createProduct(product)).id);
        } else {
          await products.updateProduct(product);
          _savedIds.add(product.id);
        }
        for (final b in rows) {
          b.saved = true;
        }
      }
      return true;
    } finally {
      try {
        if (collectionId != null && _savedIds.isNotEmpty) {
          await collections.addProductsToCollection(
            collectionId,
            _savedIds.toList(),
          );
          _savedIds.clear();
        }
      } finally {
        saving = false;
        if (!_closed) notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _closed = true;
    super.dispose();
  }
}
