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
  final SecureStorage _storage;
  final StoreCredentials? _credentials;
  final SourceAdapterRegistry _sources;

  /// Only [sources], [storage] and [credentials] are read beyond auth; the
  /// other parameters stay for existing callers. Without a registry nothing is
  /// imported.
  ImportService(
    this._authService,
    Logger logger,
    this._storage,
    http.Client client, {
    StoreCredentials? credentials,
    SourceAdapterRegistry? sources,
  }) : _credentials = credentials,
       _sources = sources ?? SourceAdapterRegistry(const []);

  String? get _sessionAccount => _credentials?.account ?? _storage.accountId;

  int get _sessionGeneration =>
      _credentials?.accountGeneration ?? _storage.accountGeneration;

  @override
  Future<void> getReceiptById(String id) {
    throw UnimplementedError('getReceiptById is not implemented yet');
  }

  @override
  Future<void> getReceipts() {
    throw UnimplementedError('getReceipts is not implemented yet');
  }

  /// The purchases of every connected source with purchase history, each
  /// transaction once, following each source's cursors to its last page.
  ///
  /// Sources the user has not connected are skipped (a source that becomes
  /// unconnected between pages keeps its earlier pages); any other
  /// [SourceException] stops the import. The import is bound to the signed-in
  /// account and session it started with; if either changes before it finishes,
  /// the result is discarded and an empty list is returned.
  @override
  Future<List<Product>> getProducts() async {
    final userId = _authService.getUserId();
    if (userId == null) return [];
    final sessionAccount = _sessionAccount;
    final sessionGeneration = _sessionGeneration;
    bool sessionChanged() =>
        _authService.getUserId() != userId ||
        _sessionAccount != sessionAccount ||
        _sessionGeneration != sessionGeneration;

    final products = <Product>[];
    final registeredAt = DateTime.now();
    final inferer = ShelfLifeInferer();
    final seen = <(String, String)>{};
    for (final source in _sources.withCapability(
      SourceCapability.purchaseHistory,
    )) {
      // Follow the cursors until the source has nothing newer. A repeated
      // cursor or an empty page also ends it, so a source that hands back
      // its latest cursor every time is read once.
      String? cursor;
      final cursors = <String>{};
      while (true) {
        if (sessionChanged()) return [];
        final TransactionPage page;
        try {
          page = await source.listTransactions(since: cursor);
        } on StoreAccountChanged {
          return [];
        } on SourceException catch (error) {
          if (sessionChanged()) return [];
          if (error.kind != SourceErrorKind.notConnected) rethrow;
          break;
        }
        if (sessionChanged()) return [];
        for (final transaction in page.transactions) {
          if (!seen.add((source.id, transaction.externalId))) continue;
          for (final line in transaction.lines) {
            if (line.quantity <= 0) continue;
            final category =
                inferer.categorize(line.name.toLowerCase()) ??
                FoodCategory.other;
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
        cursor = page.cursor;
        if (cursor == null ||
            page.transactions.isEmpty ||
            !cursors.add(cursor)) {
          break;
        }
      }
    }
    return sessionChanged() ? [] : products;
  }
}
