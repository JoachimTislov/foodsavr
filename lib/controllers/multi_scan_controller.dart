import 'package:flutter/foundation.dart';
import 'package:foodsavr_core/foodsavr_core.dart';

import '../models/product_model.dart';
import '../services/collection_service.dart';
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
class MultiScanController extends ChangeNotifier {
  MultiScanController(this.products, this.collections, this.userId);
  final ProductService products;
  final CollectionService collections;
  final String userId;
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
      final lookup = owned == null
          ? await products.lookupByBarcode(
              userId: userId,
              barcode: batch.barcode,
              languageCode: language,
            )
          : null;
      final item = lookup?.exact == true ? lookup!.candidates.first : null;
      batch.name = owned?.name ?? item?.name;
      batch.imageUrl = item?.imageUrl;
      batch.tags = item?.tags ?? const [];
      if (batch.date == null && batch.name != null) {
        final observed = owned?.observedShelfLifeDays;
        batch.fromHistory = observed != null;
        final days =
            observed ??
            ShelfLifeInferer()
                .estimate(
                  tags: owned?.tags ?? item?.tags ?? [],
                  category: owned?.category,
                  normalizedName: batch.name!.toLowerCase(),
                )
                ?.days ??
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
