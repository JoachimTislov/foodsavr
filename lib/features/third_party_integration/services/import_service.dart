import 'package:foodsavr/features/third_party_integration/interfaces/i_import_service.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/source_adapter.dart';
import 'package:foodsavr/features/third_party_integration/services/source_adapter_registry.dart';
import 'package:foodsavr/features/third_party_integration/services/store_credentials.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/services/secure_storage_service.dart';
import 'package:foodsavr_core/foodsavr_core.dart';
import 'package:injectable/injectable.dart';
import 'package:logger/logger.dart';
import 'package:http/http.dart' as http;

@LazySingleton(as: IImportService)
class ImportService implements IImportService {
  final IAuthService _authService;
  final SourceAdapterRegistry _sources;

  /// Only [sources] is read; the other parameters stay for existing callers.
  /// Without a registry nothing is imported.
  ImportService(
    this._authService,
    Logger logger,
    SecureStorage storage,
    http.Client client, {
    StoreCredentials? credentials,
    SourceAdapterRegistry? sources,
  }) : _sources = sources ?? SourceAdapterRegistry(const []);

  @override
  Future<void> getReceiptById(String id) {
    throw UnimplementedError('getReceiptById is not implemented yet');
  }

  @override
  Future<void> getReceipts() {
    throw UnimplementedError('getReceipts is not implemented yet');
  }

  /// The purchases of every connected source with purchase history, each
  /// transaction once.
  ///
  /// Sources the user has not connected are skipped; any other
  /// [SourceException] stops the import.
  @override
  Future<List<Product>> getProducts() async {
    final userId = _authService.getUserId();
    if (userId == null) return [];
    final products = <Product>[];
    final registeredAt = DateTime.now();
    final inferer = ShelfLifeInferer();
    final seen = <(String, String)>{};
    for (final source in _sources.withCapability(
      SourceCapability.purchaseHistory,
    )) {
      final TransactionPage page;
      try {
        page = await source.listTransactions();
      } on SourceException catch (error) {
        if (error.kind != SourceErrorKind.notConnected) rethrow;
        continue;
      }
      for (final transaction in page.transactions) {
        if (!seen.add((source.id, transaction.externalId))) continue;
        for (final line in transaction.lines) {
          if (line.quantity <= 0) continue;
          final category =
              inferer.categorize(line.name.toLowerCase()) ?? FoodCategory.other;
          final days = inferer.defaultFor(category)!;
          products.add(
            Product(
              id: line.externalId,
              name: line.name,
              description: '',
              receiptChain: transaction.chain,
              receiptLineName: line.name,
              category: category.name,
              expiries: [
                ExpiryEntry(
                  quantity: line.quantity,
                  estimated: true,
                  registeredAt: registeredAt,
                  expirationDate: registeredAt.add(Duration(days: days)),
                ),
              ],
              userId: userId,
              barcode: line.barcode,
            ),
          );
        }
      }
    }
    return products;
  }
}
