import 'package:foodsavr/features/third_party_integration/interfaces/i_import_service.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/source_adapter.dart';
import 'package:foodsavr/features/third_party_integration/services/source_adapter_registry.dart';
import 'package:foodsavr/features/third_party_integration/services/store_credentials.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/domains/intake/api.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/services/ingestion_pipeline.dart';
import 'package:foodsavr/services/product_enrichment_fallback_service.dart';
import 'package:foodsavr/services/product_service.dart';
import 'package:foodsavr/services/secure_storage_service.dart';
import 'package:http/http.dart' as http;
import 'package:injectable/injectable.dart';
import 'package:logger/logger.dart';

@lazySingleton
class ImportService implements IImportService {
  final IAuthService _authService;
  final Logger _logger;
  final SecureStorage _storage;
  final StoreCredentials? _credentials;
  final SourceAdapterRegistry _sources;
  final IngestionPipeline _pipeline;
  final IntakeReceiptLineTracker? _receiptLines;
  final ProductService? _products;
  final ProductEnrichmentFallbackService? _enrichmentFallback;

  /// Product id kept when the catalog write succeeded and the batch did not,
  /// so the next import of that line resumes the batch.
  final Map<String, String> _resumedProductIds = {};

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
    IntakeReceiptLineTracker? receiptLines,
    ProductService? products,
    ProductEnrichmentFallbackService? enrichmentFallback,
  }) : _credentials = credentials,
       _sources = sources ?? SourceAdapterRegistry(const []),
       _pipeline = pipeline ?? IngestionPipeline(),
       _receiptLines = receiptLines,
       _products = products,
       _enrichmentFallback = enrichmentFallback;

  /// Lines being written, per shared `seenTransactions` set, so overlapping
  /// imports that share the set write each line once.
  static final Expando<Set<String>> _inFlightLines = Expando();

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
  /// Pass [seenTransactions] to guard against replaying writes across calls.
  /// Each saved line records `"<txKey>:<lineId>"` (suffixed `#<n>` for a
  /// repeated line id), where `txKey` is `"<sourceId>:<normalizedChain>:<transactionExternalId>"`
  /// (or `"<sourceId>:<transactionExternalId>"` when `chain` is empty), so a
  /// retry after a partial failure writes only the unsaved lines; a transaction
  /// with no failed, pending, or low-confidence lines also records `txKey` and
  /// is skipped whole. Lines are claimed while being written, so overlapping
  /// imports sharing the set write each line once.
  /// Without [saveProduct] nothing is recorded. Written products get an empty
  /// id so the writer assigns a per-purchase document id.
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
          final normalizedChain = transaction.chain.trim().toLowerCase();
          final txKey = normalizedChain.isEmpty
              ? '${source.id}:${transaction.externalId}'
              : '${source.id}:$normalizedChain:${transaction.externalId}';
          if (!seenInRun.add(txKey) ||
              (seenTransactions?.contains(txKey) ?? false)) {
            skippedTransactions++;
            continue;
          }

          // Each line gets a replay key that is stable across retries and
          // distinct per purchase line: the product code, suffixed by its
          // occurrence when the transaction repeats it.
          final occurrences = <String, int>{};
          final inputs = <IngestionInput>[];
          for (final line in transaction.lines) {
            final occurrence = occurrences.update(
              line.externalId,
              (n) => n + 1,
              ifAbsent: () => 1,
            );
            final lineKey = occurrence == 1
                ? '$txKey:${line.externalId}'
                : '$txKey:${line.externalId}#$occurrence';
            // A line saved by an earlier, partly failed run is not replayed.
            if (seenTransactions?.contains(lineKey) ?? false) continue;
            inputs.add(
              IngestionInput(
                id: lineKey,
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
            );
          }

          final batch = _pipeline.ingestBatch(inputs, catalog: catalogList);

          var txFailed = 0;
          var txWithheld = 0;
          var txDeferred = 0;
          for (final evaluated in batch.items) {
            final shouldMaterialize = gated
                ? evaluated.isAccepted
                : !evaluated.isInvalid;
            if (!shouldMaterialize) {
              evaluations.add(evaluated);
              if (evaluated.isPending) pending.add(evaluated);
              if (evaluated.isRejected) rejected.add(evaluated);
              // A valid line held back (pending or low confidence) keeps the
              // transaction open, so a later run can still process it.
              if (!evaluated.isInvalid) txWithheld++;
              continue;
            }

            final enriched = await _enrichIfMissing(evaluated);
            evaluations.add(enriched);

            if (saveProduct == null) {
              // Preview: keep the store product code as the id (the
              // getProducts contract) and record no replay history.
              products.add(
                _pipeline
                    .toProduct(
                      enriched,
                      userId: userId,
                      now: registeredAt,
                      id: enriched.input.metadata.externalLineId ?? '',
                    )
                    .product,
              );
              continue;
            }

            if (sessionChanged()) {
              return const ImportIngestionResult(
                products: [],
                sessionInvalidated: true,
              );
            }
            // The writer assigns the document id: a product code is shared
            // by every purchase of that product, across users and receipts.
            final draft = _pipeline.toProduct(
              enriched,
              userId: userId,
              now: registeredAt,
            );
            final product = draft.product;
            // Claim the line synchronously before the write so an
            // overlapping import sharing [seenTransactions] does not write it
            // too; the claim is released after the write, and only a
            // successful write records the line as seen.
            final lineKey = evaluated.input.id;
            final claims = seenTransactions == null
                ? null
                : (_inFlightLines[seenTransactions] ??= <String>{});
            if (seenTransactions?.contains(lineKey) ?? false) continue;
            if (claims != null && !claims.add(lineKey)) {
              txDeferred++;
              continue;
            }
            try {
              final stock = _products;
              final resumedId = _resumedProductIds[lineKey];
              final Product savedProduct;
              if (resumedId != null) {
                savedProduct = product.copyWith(id: resumedId);
              } else {
                savedProduct = await saveProduct(product);
                if (stock != null) {
                  _resumedProductIds[lineKey] = savedProduct.id;
                }
              }
              if (stock != null) {
                final batch = draft.batch;
                await stock.addExpiry(
                  savedProduct.id,
                  batch.expirationDate,
                  quantity: batch.quantity,
                  estimated: batch.estimated,
                  unmatched: batch.unmatched,
                  registeredAt: batch.registeredAt,
                );
                _resumedProductIds.remove(lineKey);
              }
              products.add(savedProduct);
              seenTransactions?.add(lineKey);
              // A saved loyalty line is an open receipt line of this session
              // (S4): the tracker holds it for a later scan to match, never
              // the stored product.
              final lineName =
                  evaluated.input.metadata.rawLineName ??
                  evaluated.input.rawName.trim();
              if (lineName.isNotEmpty) {
                _receiptLines?.track(
                  productId: savedProduct.id,
                  lineName: lineName,
                  units: evaluated.inventoryQuantity,
                  chain: evaluated.input.metadata.storeChain,
                );
              }
            } catch (e) {
              failedItems++;
              txFailed++;
              _logger.e(
                'Failed to save imported item "${evaluated.input.rawName}": $e',
              );
            } finally {
              claims?.remove(lineKey);
            }
          }

          // The whole transaction is skipped on later runs once nothing in
          // it is left to write, confirm, or re-evaluate. A line another
          // import is still writing keeps the transaction open in case that
          // write fails.
          if (saveProduct != null &&
              txFailed == 0 &&
              txWithheld == 0 &&
              txDeferred == 0) {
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

  Future<IngestedItem> _enrichIfMissing(IngestedItem evaluated) async {
    final fallback = _enrichmentFallback;
    if (fallback == null || evaluated.shelfLifeDays != null) {
      return evaluated;
    }
    final barcode = evaluated.item?.barcode ?? evaluated.input.barcode;
    if (barcode == null || barcode.trim().isEmpty) return evaluated;
    final hint = await fallback.lookupIfNeeded(
      barcode: barcode,
      hasOpenOrLocalHint: false,
      sourceId: evaluated.input.metadata.sourceId ?? 'trumf',
    );
    if (hint == null) return evaluated;
    final days = ProductEnrichmentFallbackService.inferDaysFromHint(hint);
    if (days == null) return evaluated;
    final updatedItem = evaluated.item?.copyWith(inferredShelfLifeDays: days);
    return IngestedItem(
      input: evaluated.input,
      item: updatedItem,
      match: evaluated.match,
      decision: evaluated.decision,
      outcome: evaluated.outcome,
      rejectionReason: evaluated.rejectionReason,
      shelfLifeDays: days,
      inferredCategory:
          evaluated.inferredCategory ?? foodCategoryFromKey(hint.category),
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

  /// Plausible matches kept out of inventory, awaiting user confirmation
  /// (#193). Empty without a catalog, where valid lines are materialized.
  final List<IngestedItem> pendingItems;

  /// Items kept out of inventory: invalid, or (with a catalog) held back
  /// below the confirmation threshold. Lines materialized without a catalog
  /// keep their decision in [evaluations] only.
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
