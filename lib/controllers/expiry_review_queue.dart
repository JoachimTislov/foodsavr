import 'package:core/core.dart';

import '../models/product_model.dart';
import '../models/stocked_product.dart';

typedef EstimatedBatch = ({StockedProduct product, ExpiryEntry entry});

List<EstimatedBatch> expiryReviewQueue(
  Iterable<StockedProduct> products, {
  bool includeLongLife = false,
}) {
  final result = <EstimatedBatch>[];
  for (final product in products) {
    final category =
        product.category ??
        ShelfLifeInferer().categorize(product.name.toLowerCase())?.name;
    if (!includeLongLife &&
        const {'pantry', 'frozen', 'beverages'}.contains(category)) {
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
