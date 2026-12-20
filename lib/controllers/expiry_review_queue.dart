import 'package:core/core.dart';

import '../models/product_model.dart';
import '../models/stocked_product.dart';
import '../services/ingestion_pipeline.dart' show foodCategoryFromKey;

typedef EstimatedBatch = ({StockedProduct product, ExpiryEntry entry});

/// The category the expiry queue classifies a product under.
///
/// This queue does not write the category field, so it reads the single
/// [FoodCategory] taxonomy the writer ([IngestionPipeline]) stores, through
/// [foodCategoryFromKey] rather than a second list of category strings.
/// Products without a resolvable stored category fall back to the same name
/// keywords the writer uses.
FoodCategory? reviewCategory(StockedProduct product) =>
    foodCategoryFromKey(product.category) ??
    ShelfLifeInferer().categorize(product.name.toLowerCase());

List<EstimatedBatch> expiryReviewQueue(
  Iterable<StockedProduct> products, {
  bool includeLongLife = false,
}) {
  final result = <EstimatedBatch>[];
  for (final product in products) {
    if (!includeLongLife &&
        const {
          FoodCategory.pantry,
          FoodCategory.frozen,
          FoodCategory.beverages,
        }.contains(reviewCategory(product))) {
      continue;
    }
    for (final entry in product.expiries.where((e) => e.estimated)) {
      result.add((product: product, entry: entry));
    }
  }
  result.sort((a, b) {
    final date = a.entry.daysUntilExpiration.compareTo(
      b.entry.daysUntilExpiration,
    );
    if (date != 0) return date;
    final confidence =
        (a.entry.estimatedFromHistory == true ? 1 : 0) -
        (b.entry.estimatedFromHistory == true ? 1 : 0);
    return confidence != 0
        ? confidence
        : a.product.name.compareTo(b.product.name);
  });
  return result;
}
