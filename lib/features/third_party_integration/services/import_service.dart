import 'package:foodsavr/features/third_party_integration/adapters/rema_adapter.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/i_import_service.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/source_adapter.dart';
import 'package:foodsavr/features/third_party_integration/services/oauth_service.dart';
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
  final Logger _logger;
  final SecureStorage _storage;
  final http.Client _client;
  final StoreCredentials? _injectedCredentials;
  final SourceAdapterRegistry? _injectedSources;

  late final StoreCredentials _credentials =
      _injectedCredentials ?? StoreCredentials(_storage, _client, _logger);

  // Without a registry the importing sources are built here. Clients read
  // provider keys from the environment on first use, so construction stays
  // independent of the env file.
  late final SourceAdapterRegistry _sources =
      _injectedSources ??
      SourceAdapterRegistry([
        RemaAdapter(
          OAuthService(_logger, _storage, credentials: _credentials),
          _logger,
          _credentials,
          _client,
        ),
      ]);

  ImportService(
    this._authService,
    this._logger,
    this._storage,
    this._client, {
    StoreCredentials? credentials,
    SourceAdapterRegistry? sources,
  }) : _injectedCredentials = credentials,
       _injectedSources = sources;

  @override
  Future<void> getReceiptById(String id) {
    throw UnimplementedError('getReceiptById is not implemented yet');
  }

  @override
  Future<void> getReceipts() {
    throw UnimplementedError('getReceipts is not implemented yet');
  }

  /// The purchases of every connected source with purchase history.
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
