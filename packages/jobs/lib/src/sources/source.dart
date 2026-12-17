/// Pluggable fetch sources for products / discounts.
library;

import '../job_config.dart';
import '../models.dart';
import '../run_options.dart';

/// Result batch from a product source.
final class ProductSourceBatch {
  const ProductSourceBatch({
    required this.records,
    this.message,
    this.skippedWithoutGtin = 0,
  });

  final List<SharedCatalogRecord> records;
  final String? message;

  /// Rows seen without a GTIN (never invented into the store).
  final int skippedWithoutGtin;
}

/// Result batch from a discount source for one seed product.
final class DiscountSourceBatch {
  const DiscountSourceBatch({
    required this.facts,
    this.message,
  });

  final List<DiscountFact> facts;
  final String? message;
}

/// Fetches shared-catalog product facts for Norway (etc.) groceries.
abstract interface class ProductSource {
  String get id;

  Future<ProductSourceBatch> fetchProducts({
    required JobConfig config,
    required JobSourceConfig source,
    required JobRunOptions options,
  });
}

/// Fetches discount observations for one shared-catalog seed row.
abstract interface class DiscountSource {
  String get id;

  Future<DiscountSourceBatch> fetchDiscounts({
    required JobConfig config,
    required JobSourceConfig source,
    required JobRunOptions options,
    required SharedCatalogRecord seed,
  });
}
