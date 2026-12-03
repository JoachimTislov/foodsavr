import '../models/collection_model.dart';
import '../models/inventory_command.dart';
import '../models/product_model.dart';
import 'i_repository.dart';

/// Abstract interface for product data access operations.
/// Implementations can be in-memory, Firestore, or any other data source.
/// Extends the generic IRepository interface with product-specific methods.
abstract class IProductRepository extends IRepository<Product, String> {
  /// Atomically move collection members or delete them, then delete the source.
  Future<void> deleteCollection(Collection source, {String? destinationId});

  /// Writes [product]'s stock and creates the inbox events for [commands] in
  /// one atomic batch, so both commit or fail together, also offline.
  Future<void> updateStock(
    String userId,
    Product product,
    List<InventoryCommand> commands, {
    void Function()? onRejected,
  });

  /// Removes the [productIds] an import added, with their memberships, and
  /// records one `dismissed` inbox event for [importEventId] in the same batch.
  /// A second revert of the same import is rejected.
  Future<void> revertImport(
    String userId,
    String importEventId,
    List<String> productIds, {
    void Function()? onRejected,
  });

  Future<List<Product>> getProducts(
    String userId,
  ); // Get user-specific products
  Future<List<Product>> getPersonalProducts(
    String userId,
  ); // Get user-specific personal registry products
  Future<List<Product>> getGlobalProducts(); // Get global catalog products
}
