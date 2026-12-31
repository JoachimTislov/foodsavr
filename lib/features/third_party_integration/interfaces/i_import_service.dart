import 'package:core/core.dart' show CatalogProduct;
import 'package:foodsavr/models/product_model.dart';

/// Public import contract. Purchase list/detail needs are served by the
/// source adapters (`SourceAdapter.listTransactions`); this interface only
/// exposes the product-level import.
abstract class IImportService {
  Future<List<Product>> getProducts({Iterable<CatalogProduct>? catalog});
}
