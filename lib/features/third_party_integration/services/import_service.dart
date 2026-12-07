import 'package:foodsavr/features/third_party_integration/interfaces/i_import_service.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/source_adapter.dart';
import 'package:foodsavr/features/third_party_integration/services/source_adapter_registry.dart';
import 'package:foodsavr/features/third_party_integration/services/store_credentials.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/services/ingestion_pipeline.dart';
import 'package:foodsavr/services/secure_storage_service.dart';
import 'package:http/http.dart' as http;
import 'package:injectable/injectable.dart';
import 'package:logger/logger.dart';

@LazySingleton(as: IImportService)
class ImportService implements IImportService {
  final IAuthService _authService;
  final Logger _logger;
  final SecureStorage _storage;
  final StoreCredentials? _credentials;
  final SourceAdapterRegistry _sources;
  final IngestionPipeline _pipeline;

  /// Only [sources], [storage], [credentials] and [pipeline] are read beyond
  /// auth and logging; [client] stays for existing callers. Without a registry
  /// nothing is imported.
  ImportService(
    this._authService,
    this._logger,
    this._storage,
    http.Client client, {
    StoreCredentials? credentials,
    SourceAdapterRegistry? sources,
    IngestionPipeline? pipeline,
  }) : _credentials = credentials,
       _sources = sources ?? SourceAdapterRegistry(const []),
       _pipeline = pipeline ?? IngestionPipeline();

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
  /// Every transaction line flows through [IngestionPipeline]. When [catalog]
  /// is supplied, only [IngestionOutcome.accepted] items are returned; when
  /// omitted, all valid items are normalized and shelf-life inferred through
  /// the pipeline and returned for backward compatibility.
  ///
  /// Sources the user has not connected are skipped (a source that becomes
  /// unconnected between pages keeps its earlier pages); any other
  /// [SourceException] stops the import. The import is bound to the signed-in
  /// account and session it started with; if either changes before it finishes,
  /// the result is discarded and an empty list is returned.
  @override
  Future<List<Product>> getProducts({Iterable<CatalogProduct>? catalog}) async {
    final result = await importTransactions(catalog: catalog);
    return result.products;
  }

  /// Fetches purchases from every connected source with purchase history,
  /// converts each line into a [LineItem], and evaluates it through
  /// [IngestionPipeline].
  ///
  /// When [catalog] is supplied, only [IngestionOutcome.accepted] items are
  /// materialized in [ImportIngestionResult.products] (and written via
  /// [saveProduct] when supplied); [ImportIngestionResult.pendingItems] and
  /// [ImportIngestionResult.rejectedItems] are preserved without writing so
  /// they can be reviewed by #193.
  ///
  /// Pass [seenTransactions] to guard against replaying transactions across
  /// calls (`"<sourceId>:<transactionExternalId>"`); a transaction key is
  /// recorded only when its writes succeed without errors, so failed writes
  /// can be retried cleanly.
  Future<ImportIngestionResult> importTransactions({
    Iterable<CatalogProduct>? catalog,
    Future<Product> Function(Product product)? saveProduct,
    Set<String>? seenTransactions,
  }) async {
    final userId = _authService.getUserId();
    if (userId == null) return const ImportIngestionResult(products: []);
    final sessionAccount = _sessionAccount;
    final sessionGeneration = _sessionGeneration;
    bool sessionChanged() =>
        _authService.getUserId() != userId ||
        _sessionAccount != sessionAccount ||
        _sessionGeneration != sessionGeneration;

    final gated = catalog != null;
    final catalogList = catalog == null
        ? const <CatalogProduct>[]
        : (catalog is List<CatalogProduct>
              ? catalog
              : catalog.toList(growable: false));

    final products = <Product>[];
    final evaluations = <IngestedItem>[];
    final pending = <IngestedItem>[];
    final rejected = <IngestedItem>[];
    var failedItems = 0;
    var skippedTransactions = 0;

    final registeredAt = DateTime.now();
    final seenInRun = <String>{};
    for (final source in _sources.withCapability(
      SourceCapability.purchaseHistory,
    )) {
      // Follow the cursors until the source has nothing newer. A repeated
      // cursor or an empty page also ends it, so a source that hands back
      // its latest cursor every time is read once.
      String? cursor;
      final cursors = <String>{};
      while (true) {
        if (sessionChanged()) {
          return const ImportIngestionResult(
            products: [],
            sessionInvalidated: true,
          );
        }
        final TransactionPage page;
        try {
          page = await source.listTransactions(since: cursor);
        } on StoreAccountChanged {
          return const ImportIngestionResult(
            products: [],
            sessionInvalidated: true,
          );
        } on SourceException catch (error) {
          if (sessionChanged()) {
            return const ImportIngestionResult(
              products: [],
              sessionInvalidated: true,
            );
          }
          if (error.kind != SourceErrorKind.notConnected) rethrow;
          break;
        }
        if (sessionChanged()) {
          return const ImportIngestionResult(
            products: [],
            sessionInvalidated: true,
          );
        }
        for (final transaction in page.transactions) {
          final txKey = '${source.id}:${transaction.externalId}';
          if (!seenInRun.add(txKey) ||
              (seenTransactions?.contains(txKey) ?? false)) {
            skippedTransactions++;
            continue;
          }

          final inputs = [
            for (final line in transaction.lines)
              IngestionInput(
                id: '$txKey:${line.externalId}',
                rawName: line.name,
                source: IngestionSource.loyaltyApi,
                quantity: line.quantity.toDouble(),
                barcode: line.barcode,
                registeredAt: registeredAt,
                metadata: IngestionMetadata(
                  sourceId: source.id,
                  storeChain: transaction.chain,
                  rawLineName: line.name.trim().isEmpty ? null : line.name,
                  externalTransactionId: transaction.externalId,
                  externalLineId: line.externalId,
                  sourceQuantity: line.quantity > 0 ? line.quantity : null,
                ),
              ),
          ];

          final batch = _pipeline.ingestBatch(inputs, catalog: catalogList);
          evaluations.addAll(batch.items);
          pending.addAll(batch.pending);
          rejected.addAll(batch.rejected);

          var txSaved = 0;
          var txFailed = 0;
          for (final evaluated in batch.items) {
            final shouldMaterialize = gated
                ? evaluated.isAccepted
                : !evaluated.isInvalid;
            if (!shouldMaterialize) continue;

            final product = _pipeline.toProduct(
              evaluated,
              userId: userId,
              now: registeredAt,
              id: evaluated.input.metadata.externalLineId ?? '',
            );
            if (saveProduct != null) {
              if (sessionChanged()) {
                return const ImportIngestionResult(
                  products: [],
                  sessionInvalidated: true,
                );
              }
              try {
                products.add(await saveProduct(product));
                txSaved++;
              } catch (e) {
                failedItems++;
                txFailed++;
                _logger.e(
                  'Failed to save imported item "${evaluated.input.rawName}": $e',
                );
              }
            } else {
              products.add(product);
              txSaved++;
            }
          }

          if (txFailed == 0 && txSaved > 0) {
            seenTransactions?.add(txKey);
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
    if (sessionChanged()) {
      return const ImportIngestionResult(
        products: [],
        sessionInvalidated: true,
      );
    }
    return ImportIngestionResult(
      products: products,
      evaluations: evaluations,
      pendingItems: pending,
      rejectedItems: rejected,
      failedItems: failedItems,
      skippedTransactions: skippedTransactions,
    );
  }
}

/// Outcome of importing loyalty/third-party purchase transactions through
/// [IngestionPipeline].
class ImportIngestionResult {
  const ImportIngestionResult({
    required this.products,
    this.evaluations = const [],
    this.pendingItems = const [],
    this.rejectedItems = const [],
    this.failedItems = 0,
    this.skippedTransactions = 0,
    this.sessionInvalidated = false,
  });

  /// Materialized (and saved, when a writer callback was provided) products.
  final List<Product> products;

  /// Every transaction line evaluated by [IngestionPipeline], in source order.
  final List<IngestedItem> evaluations;

  /// Plausible matches awaiting user confirmation (#193).
  final List<IngestedItem> pendingItems;

  /// Items rejected as invalid or held back below the confirmation threshold.
  final List<IngestedItem> rejectedItems;

  /// Number of accepted items whose persistence callback failed.
  final int failedItems;

  /// Number of duplicate or previously imported transactions skipped.
  final int skippedTransactions;

  /// True when the signed-in account or session changed mid-import.
  final bool sessionInvalidated;

  /// Whether any imported line item requires user confirmation.
  bool get hasPendingConfirmation => pendingItems.isNotEmpty;
}
