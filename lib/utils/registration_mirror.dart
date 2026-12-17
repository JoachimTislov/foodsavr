import '../contracts/ids.dart';
import '../domains/catalog/api.dart';
import '../models/product_model.dart';

/// The personal registration behind a legacy product during the cutover
/// (#797): its catalog mirror when the form saved one, or the legacy
/// product's own facts under its id, so saving the form registers exactly
/// the id the product's stock entries already reference.
Future<CatalogEntry> registrationOfLegacyProduct({
  required CatalogApi catalog,
  required OwnerId ownerId,
  required Product product,
}) async {
  final mirror = await catalog.getPersonal(ownerId, product.id);
  return mirror ??
      CatalogEntry(
        id: product.id,
        ownerId: ownerId,
        name: product.name,
        barcode: product.barcode,
        category: product.category,
        imageUrl: product.imageUrl,
        source: product.source?.name,
        notes: product.description,
        tags: product.tags,
      );
}
