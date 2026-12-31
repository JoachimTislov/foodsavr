import 'package:injectable/injectable.dart';

import '../contracts/ids.dart';
import '../domains/inventory/api.dart';
import '../utils/barcode_validator.dart';

/// One in-stock batch of a matched product: how many units it holds and
/// when it expires, when dated.
final class StockLookupBatch {
  const StockLookupBatch({required this.quantity, this.expiryDate});

  final int quantity;
  final DateTime? expiryDate;
}

/// The outcome of one read-only stock lookup (#795).
sealed class StockLookupResult {
  const StockLookupResult();
}

/// Registered stock matches the query: [quantity] units across [batches],
/// one per in-stock entry of the product.
final class StockLookupMatch extends StockLookupResult {
  const StockLookupMatch({
    required this.productId,
    required this.name,
    this.barcode,
    required this.quantity,
    required this.batches,
  });

  final ProductId productId;
  final String name;
  final String? barcode;

  /// The total in-stock quantity of the product.
  final int quantity;

  /// One batch per in-stock entry, soonest expiry first; undated last.
  final List<StockLookupBatch> batches;

  /// The earliest expiry among the dated batches, or null when no batch is
  /// dated.
  DateTime? get soonestExpiry {
    DateTime? soonest;
    for (final batch in batches) {
      final expiry = batch.expiryDate;
      if (expiry != null && (soonest == null || expiry.isBefore(soonest))) {
        soonest = expiry;
      }
    }
    return soonest;
  }
}

/// No registered inventory matches the query — even when a catalog or
/// Open Food Facts product exists for it (#795).
final class StockLookupNotRegistered extends StockLookupResult {
  const StockLookupNotRegistered();
}

/// Read-only single-item lookup of registered stock (#795): one product at a
/// time, by barcode or by name. It only ever reads inventory entries; adding
/// or registering stock stays a separate, explicit action.
@lazySingleton
class StockLookupService {
  StockLookupService(this._entries);

  final InventoryEntryApi _entries;

  static const _minNameLength = 2;
  static final _numeric = RegExp(r'^[0-9]+$');

  /// Looks [query] up in the owner's registered stock. A usable numeric
  /// query is read as a barcode, anything else as a product name. Never
  /// applies a stock command or writes anything.
  Future<StockLookupResult> lookup(OwnerId ownerId, String query) async {
    final text = query.trim();
    final normalized = BarcodeValidator.normalize(text);
    final barcode =
        _numeric.hasMatch(normalized) && BarcodeValidator.isUsable(normalized)
        ? normalized
        : null;
    final name = barcode == null && text.length >= _minNameLength
        ? text.toLowerCase()
        : null;
    if (barcode == null && name == null) {
      return const StockLookupNotRegistered();
    }

    final entries = await _entries.listEntries(ownerId);
    final matches = [
      for (final entry in entries)
        if (entry.quantity > 0 &&
            (barcode != null
                ? entry.product.barcode == barcode
                : entry.product.name.toLowerCase().contains(name!)))
          entry,
    ];
    if (matches.isEmpty) return const StockLookupNotRegistered();

    // One product at a time: an exact name beats a partial one, then name
    // order decides.
    final byProduct = <ProductId, List<InventoryEntry>>{};
    for (final entry in matches) {
      (byProduct[entry.product.productId] ??= []).add(entry);
    }
    final groups = byProduct.values.toList()
      ..sort((a, b) => a.first.product.name.compareTo(b.first.product.name));
    final exact = name == null
        ? const <List<InventoryEntry>>[]
        : groups
              .where((g) => g.first.product.name.toLowerCase() == name)
              .toList();
    final chosen = exact.isNotEmpty ? exact.first : groups.first;

    final product = chosen.first.product;
    final batches =
        [
          for (final entry in chosen)
            StockLookupBatch(
              quantity: entry.quantity,
              expiryDate: entry.expiryDate,
            ),
        ]..sort((a, b) {
          final aExpiry = a.expiryDate;
          final bExpiry = b.expiryDate;
          if (aExpiry == null) return bExpiry == null ? 0 : 1;
          if (bExpiry == null) return -1;
          return aExpiry.compareTo(bExpiry);
        });
    return StockLookupMatch(
      productId: product.productId,
      name: product.name,
      barcode: product.barcode,
      quantity: chosen.fold(0, (total, entry) => total + entry.quantity),
      batches: batches,
    );
  }
}
