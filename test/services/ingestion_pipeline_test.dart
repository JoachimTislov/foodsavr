import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/domains/intake/src/session_receipt_line_tracker.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/services/ingestion_pipeline.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/source_adapter.dart';
import 'package:foodsavr/features/third_party_integration/models/connection_model.dart';
import 'package:foodsavr/features/third_party_integration/services/import_service.dart';
import 'package:foodsavr/features/third_party_integration/services/source_adapter_registry.dart';
import 'package:foodsavr/controllers/collection_preferences_controller.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/interfaces/i_receipt_repository.dart';
import 'package:foodsavr/models/receipt_record.dart';
import 'package:foodsavr/services/collection_service.dart';
import 'package:foodsavr/services/product_service.dart';
import 'package:foodsavr/services/receipt_ingestion_service.dart';
import 'package:foodsavr/services/secure_storage_service.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';
import 'package:receipt_recognition/receipt_recognition.dart';
import 'package:receipt_recognition/src/services/ocr/receipt_text_line.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

class _MockProductService extends Mock implements ProductService {}

class _MockCollectionService extends Mock implements CollectionService {}

class _MockPreferences extends Mock
    implements CollectionPreferencesController {}

class _MockAuthService extends Mock implements IAuthService {}

class _FakeProduct extends Fake implements Product {}

class _InMemoryReceipts implements IReceiptRepository {
  final Map<String, ReceiptRecord> records = {};

  @override
  Future<bool> exists(String userId, String receiptId) async =>
      records.containsKey('$userId/$receiptId');

  @override
  Future<bool> create(String userId, ReceiptRecord record) async {
    final key = '$userId/${record.id}';
    if (records.containsKey(key)) return false;
    records[key] = record;
    return true;
  }

  @override
  Future<List<ReceiptRecord>> partsOf(String userId, String receiptId) async =>
      [
        for (final entry in records.entries)
          if (entry.key.startsWith('$userId/') &&
              entry.value.receiptId == receiptId)
            entry.value,
      ];

  @override
  Future<List<ReceiptRecord>> list(String userId) async =>
      records.values.toList();
}

class _StaticPurchaseAdapter implements SourceAdapter {
  _StaticPurchaseAdapter(this.transactions);

  final List<RawTransaction> transactions;

  @override
  String get id => 'rema';

  @override
  String get displayName => 'Rema';

  @override
  String get logoPath => 'assets/logos/rema.svg';

  @override
  Set<SourceCapability> get capabilities => const {
    SourceCapability.purchaseHistory,
  };

  @override
  Future<Connection?> connection() async =>
      Connection(sourceId: id, connected: true);

  @override
  bool get usesWebView => false;

  @override
  Future<void> connect() async {}

  @override
  void cancelConnect() {}

  @override
  Future<void> disconnect({String? account}) async {}

  @override
  Future<TransactionPage> listTransactions({String? since}) async =>
      TransactionPage(transactions);
}

RecognizedPosition _position(String name, {double price = 25.0}) =>
    RecognizedPosition(
      product: RecognizedProduct(line: const ReceiptTextLine(), value: name),
      price: RecognizedPrice(line: const ReceiptTextLine(), value: price),
      timestamp: DateTime(2026, 12, 1),
      operation: Operation.none,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const catalog = [
    CatalogProduct(
      id: 'cat-milk',
      name: 'Tine Helmelk',
      barcode: '7038010000737',
    ),
    CatalogProduct(id: 'cat-bread', name: 'Grovbrød'),
    CatalogProduct(id: 'cat-cheese', name: 'Norvegia Gulost'),
  ];

  setUpAll(() {
    registerFallbackValue(_FakeProduct());
  });

  group('IngestionPipeline', () {
    late IngestionPipeline pipeline;

    setUp(() {
      pipeline = IngestionPipeline();
    });

    test('normalizes, matches, infers shelf life, and accepts exact match', () {
      final result = pipeline.ingest(
        const IngestionInput(
          id: 'r1',
          rawName: '2 STK TINE HELMELK',
          source: IngestionSource.receipt,
          metadata: IngestionMetadata(
            sourceId: 'receipt',
            storeChain: 'Rema 1000',
            rawLineName: '2 STK TINE HELMELK',
          ),
        ),
        catalog: catalog,
      );

      expect(result.isAccepted, isTrue);
      expect(result.outcome, IngestionOutcome.accepted);
      expect(result.decision, ConfidenceDecision.autoAdd);
      expect(result.rejectionReason, isNull);
      expect(result.item?.normalizedName, 'tine helmelk');
      expect(result.item?.quantity, 2);
      expect(result.item?.unit, LineItemUnit.piece);
      expect(result.item?.matchedProductId, 'cat-milk');
      expect(result.item?.matchConfidence, 1.0);
      expect(result.shelfLifeDays, 7);
      expect(result.inferredCategory, FoodCategory.dairy);
      expect(result.inventoryQuantity, 2);
    });

    test('flags plausible mid-confidence match as pending confirmation', () {
      final result = pipeline.ingest(
        const IngestionInput(
          id: 'r2',
          rawName: 'Helmelk',
          source: IngestionSource.receipt,
        ),
        catalog: catalog,
      );

      expect(result.isPending, isTrue);
      expect(result.needsConfirmation, isTrue);
      expect(result.requiresReview, isTrue);
      expect(result.outcome, IngestionOutcome.pending);
      expect(result.decision, ConfidenceDecision.confirm);
      expect(result.item?.matchedProductId, 'cat-milk');
      expect(result.item?.matchConfidence, inInclusiveRange(0.55, 0.85));
    });

    test('holds garbage or unmatched line as rejected lowConfidence', () {
      final result = pipeline.ingest(
        const IngestionInput(
          id: 'r3',
          rawName: 'XXXX 0000 1234',
          source: IngestionSource.receipt,
        ),
        catalog: catalog,
      );

      expect(result.isRejected, isTrue);
      expect(result.isInvalid, isFalse);
      expect(result.requiresReview, isTrue);
      expect(result.outcome, IngestionOutcome.rejected);
      expect(result.rejectionReason, IngestionRejectionReason.lowConfidence);
      expect(result.decision, ConfidenceDecision.hold);
      expect(result.item?.matchedProductId, isNull);
    });

    test('rejects invalid inputs cleanly without throwing', () {
      final blank = pipeline.ingest(
        const IngestionInput(
          id: 'bad-1',
          rawName: '   ',
          source: IngestionSource.receipt,
        ),
        catalog: catalog,
      );
      final punctuation = pipeline.ingest(
        const IngestionInput(
          id: 'bad-2',
          rawName: '---!!!',
          source: IngestionSource.receipt,
        ),
        catalog: catalog,
      );
      final zeroQty = pipeline.ingest(
        const IngestionInput(
          id: 'bad-3',
          rawName: 'Tine Helmelk',
          quantity: 0,
          source: IngestionSource.loyaltyApi,
        ),
        catalog: catalog,
      );
      final negativeQty = pipeline.ingest(
        const IngestionInput(
          id: 'bad-4',
          rawName: 'Tine Helmelk',
          quantity: -2,
          source: IngestionSource.barcode,
        ),
        catalog: catalog,
      );

      for (final invalid in [blank, punctuation, zeroQty, negativeQty]) {
        expect(invalid.outcome, IngestionOutcome.rejected);
        expect(invalid.rejectionReason, IngestionRejectionReason.invalidInput);
        expect(invalid.isInvalid, isTrue);
        expect(invalid.requiresReview, isFalse);
        expect(invalid.item, isNull);
      }
    });

    test('exact barcode match short-circuits at confidence 1.0 even with '
        'padded or mismatched name', () {
      final result = pipeline.ingestBarcode(
        barcode: '7038010000737',
        fallbackName: 'Ukjent Strekkode',
        catalog: catalog,
      );

      expect(result.isAccepted, isTrue);
      expect(result.decision, ConfidenceDecision.autoAdd);
      expect(result.match.confidence, 1.0);
      expect(result.item?.matchedProductId, 'cat-milk');
      expect(result.shelfLifeDays, 7);
    });

    test('barcode-only exact match infers shelf life from matched product', () {
      final result = pipeline.ingestBarcode(
        barcode: '7038010000737',
        catalog: catalog,
      );

      expect(result.isAccepted, isTrue);
      expect(result.match.confidence, 1.0);
      expect(result.item?.matchedProductId, 'cat-milk');
      expect(result.inferredCategory, FoodCategory.dairy);
      expect(result.shelfLifeDays, 7);
    });

    test('matches barcodes across 13-digit zero-padding differences', () {
      const paddedCatalog = [
        CatalogProduct(
          id: 'cat-short',
          name: 'Tine Melk',
          barcode: '0000000123456',
        ),
      ];
      final result = pipeline.ingestBarcode(
        barcode: '123456',
        catalog: paddedCatalog,
      );

      expect(result.isAccepted, isTrue);
      expect(result.match.confidence, 1.0);
      expect(result.item?.matchedProductId, 'cat-short');
    });

    test(
      'preserves discrete source quantity when name embeds weight/volume',
      () {
        final result = pipeline.ingest(
          const IngestionInput(
            id: 'w1',
            rawName: 'Norvegia Gulost 500g',
            source: IngestionSource.receipt,
            quantity: 2,
            metadata: IngestionMetadata(sourceQuantity: 2),
          ),
          catalog: catalog,
        );

        expect(result.item?.unit, LineItemUnit.gram);
        expect(result.item?.quantity, 500);
        expect(result.inventoryQuantity, 2);

        final product = pipeline.toProduct(
          result,
          userId: 'u1',
          now: DateTime(2026, 12, 1),
        );
        expect(product.batch.quantity, 2);
      },
    );

    group('inventory count', () {
      int countFor(
        String rawName, {
        double quantity = 1,
        int? sourceQuantity,
        LineItemUnit unit = LineItemUnit.piece,
      }) => pipeline
          .ingest(
            IngestionInput(
              id: rawName,
              rawName: rawName,
              source: IngestionSource.receipt,
              quantity: quantity,
              unit: unit,
              metadata: IngestionMetadata(sourceQuantity: sourceQuantity),
            ),
            catalog: catalog,
          )
          .inventoryQuantity;

      test('a count prefix survives a trailing size', () {
        expect(countFor('2 STK TINE HELMELK 1L'), 2);
        expect(countFor('2 STK TINE HELMELK'), 2);
        expect(countFor('2x GROVBRØD'), 2);
        expect(countFor('GROVBRØD x3'), 3);
      });

      test('a bare leading number is part of the name, not a count', () {
        expect(countFor('7 UP'), 1);
        expect(countFor('7 UP 1,5L'), 1);
        expect(countFor('100% APPELSINJUICE'), 1);
        expect(countFor('500ML COLA'), 1);
        expect(IngestedItem.labelCountPrefix('7 UP'), isNull);
      });

      test('a trailing size does not change the count', () {
        expect(countFor('TINE HELMELK 1L'), 1);
        expect(countFor('NORVEGIA 500g'), 1);
        expect(countFor('EGG 12 PK'), 1);
      });

      test('an explicit source count wins over a trailing pack size', () {
        expect(countFor('Eggs 12 PK', quantity: 2, sourceQuantity: 2), 2);
      });

      test('without a source count, a trailing weight is not a count', () {
        expect(countFor('Norvegia Gulost 500g', quantity: 2), 2);
        expect(countFor('Eggs 12 PK'), 1);
      });

      test('a trailing piece count and measured inputs keep their amount', () {
        expect(countFor('TINE HELMELK 2 STK'), 2);
        expect(
          countFor('Poteter', quantity: 3, unit: LineItemUnit.kilogram),
          3,
        );
      });

      test('a leading weight or volume is not a count', () {
        expect(IngestedItem.labelCountPrefix('500g Norvegia'), isNull);
        expect(IngestedItem.labelCountPrefix('1 L Tine Helmelk'), isNull);
        expect(IngestedItem.labelCountPrefix('2 STK Tine Helmelk'), 2);
      });
    });

    test('a zero count on the label is rejected after normalization', () {
      for (final name in ['0 STK TINE HELMELK', '0 STK TINE HELMELK 1L']) {
        final result = pipeline.ingest(
          IngestionInput(
            id: name,
            rawName: name,
            source: IngestionSource.receipt,
          ),
          catalog: catalog,
        );
        expect(result.isInvalid, isTrue, reason: name);
        expect(result.inventoryQuantity, 0, reason: name);
      }
    });

    test('an exact barcode match infers category and shelf life from the '
        'matched product, not the fallback name', () {
      final result = pipeline.ingestBarcode(
        barcode: '7038010000737',
        fallbackName: 'Brød',
        catalog: catalog,
      );

      expect(result.isAccepted, isTrue);
      expect(result.inferredCategory, FoodCategory.dairy);
      expect(result.shelfLifeDays, 7);
      expect(result.item?.inferredShelfLifeDays, 7);
    });

    test('a metadata shelf-life override is reflected on the item', () {
      final result = pipeline.ingest(
        const IngestionInput(
          id: 'b1',
          rawName: 'Brød',
          source: IngestionSource.freeText,
          metadata: IngestionMetadata(category: 'dairy'),
        ),
      );

      expect(result.shelfLifeDays, isNotNull);
      expect(result.item?.inferredShelfLifeDays, result.shelfLifeDays);
    });

    test('toProduct writes the category field in the single FoodCategory '
        'taxonomy', () {
      final now = DateTime(2026, 12, 1);
      String? categoryFor(String? metadataCategory) => pipeline
          .toProduct(
            pipeline.ingest(
              IngestionInput(
                id: 'c1',
                rawName: 'Zzyzx',
                source: IngestionSource.freeText,
                metadata: IngestionMetadata(category: metadataCategory),
              ),
            ),
            userId: 'u1',
            now: now,
          )
          .product
          .category;

      expect(categoryFor('dairy'), FoodCategory.dairy.name);
      expect(categoryFor('pantry'), FoodCategory.pantry.name);
      // Alias keys resolve through the same taxonomy instead of being
      // stored raw.
      expect(categoryFor('bread'), FoodCategory.bakery.name);
      // Unknown keys pass through unchanged, as ProductCategory.normalize
      // preserves free-form categories for the UI.
      expect(categoryFor('not-a-category'), 'not-a-category');
      expect(categoryFor(null), isNull);
    });

    test('toProduct tolerates a custom inferer without an other default', () {
      final custom = IngestionPipeline.withComponents(
        shelfLife: ShelfLifeInferer(defaults: {FoodCategory.dairy: 7}),
      );
      final evaluated = custom.ingest(
        const IngestionInput(
          id: 'x1',
          rawName: 'Zzyzx',
          source: IngestionSource.freeText,
        ),
      );
      final now = DateTime(2026, 12, 1);

      final estimated = custom.toProduct(evaluated, userId: 'u1', now: now);
      expect(
        estimated.batch.expirationDate,
        now.add(
          Duration(days: ShelfLifeInferer.defaultDays[FoodCategory.other]!),
        ),
      );

      final confirmed = DateTime(2026, 12, 24);
      final withDate = custom.toProduct(
        evaluated,
        userId: 'u1',
        now: now,
        confirmedExpiry: confirmed,
      );
      expect(withDate.batch.expirationDate, confirmed);
    });

    test(
      'receipt provenance stays on the input metadata, never the Product',
      () {
        final now = DateTime(2026, 12, 1);
        final receipt = pipeline.ingest(
          const IngestionInput(
            id: 'r1',
            rawName: 'TINE HELMELK',
            source: IngestionSource.receipt,
            metadata: IngestionMetadata(
              rawLineName: 'TINE HELMELK',
              storeChain: 'Rema 1000',
            ),
          ),
          catalog: catalog,
        );
        expect(receipt.input.metadata.storeChain, 'Rema 1000');
        expect(receipt.input.metadata.rawLineName, 'TINE HELMELK');

        // The stored product carries no receipt-line state (S4); the
        // session-only tracker holds the open line instead.
        final line = pipeline.toProduct(receipt, userId: 'u1', now: now);
        final receiptLines = SessionReceiptLineTracker()
          ..track(
            productId: line.product.id,
            lineName: receipt.input.metadata.rawLineName!,
            units: 1,
            chain: receipt.input.metadata.storeChain,
          );
        expect(receiptLines.openUnitsFor(line.product.id), 1);
        expect(receiptLines.entryFor(line.product.id)?.chain, 'Rema 1000');
        expect(line.batch.unmatched, isTrue);
      },
    );

    test('catalogFromProducts carries barcode and a tracked line keyword', () {
      final products = [
        const Product(
          id: 'u-milk',
          name: 'Tine Helmelk',
          description: '',
          userId: 'u1',
          barcode: '7038010000737',
        ),
      ];
      final receiptLines = SessionReceiptLineTracker()
        ..track(productId: 'u-milk', lineName: 'TINE H-MELK', units: 1);

      final built = IngestionPipeline.catalogFromProducts(
        products,
        receiptLines: receiptLines,
      );
      expect(built.single.id, 'u-milk');
      expect(built.single.barcode, '7038010000737');
      expect(built.single.keywords, ['TINE H-MELK']);
      expect(
        IngestionPipeline.catalogFromProducts(products).single.keywords,
        isEmpty,
      );

      final match = pipeline.ingest(
        const IngestionInput(
          id: 'kw-1',
          rawName: 'TINE H-MELK',
          source: IngestionSource.receipt,
        ),
        catalog: built,
      );
      expect(match.item?.matchedProductId, 'u-milk');
    });

    test('batch partitions accepted, pending, rejected, and invalid items '
        'while preserving order', () {
      final batch = pipeline.ingestBatch(const [
        IngestionInput(
          id: 'a',
          rawName: '2 STK TINE HELMELK',
          source: IngestionSource.receipt,
        ),
        IngestionInput(
          id: 'b',
          rawName: 'Helmelk',
          source: IngestionSource.receipt,
        ),
        IngestionInput(
          id: 'c',
          rawName: 'XXXX 0000',
          source: IngestionSource.receipt,
        ),
        IngestionInput(
          id: 'd',
          rawName: '   ',
          source: IngestionSource.receipt,
        ),
      ], catalog: catalog);

      expect(batch.items.map((e) => e.input.id), ['a', 'b', 'c', 'd']);
      expect(batch.accepted.map((e) => e.input.id), ['a']);
      expect(batch.pending.map((e) => e.input.id), ['b']);
      expect(batch.rejected.map((e) => e.input.id), ['c', 'd']);
      expect(batch.invalid.map((e) => e.input.id), ['d']);
      expect(batch.reviewRequired.map((e) => e.input.id), ['b', 'c']);
      expect(batch.hasPending, isTrue);
    });
  });

  group('cross-source equivalence (receipt, Rema import)', () {
    late IngestionPipeline pipeline;
    late _MockProductService productService;
    late _MockCollectionService collectionService;
    late _MockPreferences preferences;
    late _InMemoryReceipts receipts;
    late SessionReceiptLineTracker receiptLines;
    late ReceiptIngestionService receiptService;

    setUp(() {
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      FlutterSecureStorage.setMockInitialValues({});
      pipeline = IngestionPipeline();
      productService = _MockProductService();
      collectionService = _MockCollectionService();
      preferences = _MockPreferences();
      receipts = _InMemoryReceipts();
      receiptLines = SessionReceiptLineTracker();
      when(() => productService.addProduct(any())).thenAnswer((
        invocation,
      ) async {
        final p = invocation.positionalArguments.first as Product;
        return p.copyWith(id: 'saved-${p.name}');
      });
      when(
        () => productService.addExpiry(
          any(),
          any(),
          quantity: any(named: 'quantity'),
          estimated: any(named: 'estimated'),
          unmatched: any(named: 'unmatched'),
          registeredAt: any(named: 'registeredAt'),
        ),
      ).thenAnswer(
        (invocation) async => Product(
          id: invocation.positionalArguments.first as String,
          name: '',
          description: '',
          userId: 'u1',
        ),
      );
      when(
        () => collectionService.addProductsToCollection(any(), any()),
      ).thenAnswer((_) async {});
      when(
        () =>
            preferences.resolveDefaultInventoryId(userId: any(named: 'userId')),
      ).thenAnswer((_) async => 'inv-1');

      receiptService = ReceiptIngestionService(
        productService,
        collectionService,
        preferences,
        receipts,
        Logger(level: Level.off),
        pipeline: pipeline,
        receiptLines: receiptLines,
      );
    });

    Future<ImportService> createImportService(List<RawTransaction> txs) async {
      final auth = _MockAuthService();
      when(() => auth.getUserId()).thenReturn('u1');
      final storage = SecureStorage(const FlutterSecureStorage());
      return ImportService(
        auth,
        Logger(level: Level.off),
        storage,
        http.Client(),
        sources: SourceAdapterRegistry([_StaticPurchaseAdapter(txs)]),
        pipeline: pipeline,
      );
    }

    for (final testCase in [
      (
        label: 'high-confidence accepted item',
        rawName: '2 STK TINE HELMELK',
        expectedOutcome: IngestionOutcome.accepted,
        expectedDecision: ConfidenceDecision.autoAdd,
        expectedMatchId: 'cat-milk',
      ),
      (
        label: 'mid-confidence pending item',
        rawName: 'Helmelk',
        expectedOutcome: IngestionOutcome.pending,
        expectedDecision: ConfidenceDecision.confirm,
        expectedMatchId: 'cat-milk',
      ),
      (
        label: 'low-confidence rejected item',
        rawName: 'XXXX 0000 1234',
        expectedOutcome: IngestionOutcome.rejected,
        expectedDecision: ConfidenceDecision.hold,
        expectedMatchId: null,
      ),
    ]) {
      test('produces equivalent matching and confidence across receipt and '
          'loyalty sources for ${testCase.label}', () async {
        // 1. Receipt entry point
        final receiptResult = await receiptService.ingestReceiptDetailed(
          RecognizedReceipt(
            positions: [_position(testCase.rawName)],
            timestamp: DateTime(2026, 12, 1),
            store: const RecognizedStore(
              value: 'Rema 1000',
              line: ReceiptTextLine(),
            ),
          ),
          'u1',
          collectionId: 'inv-1',
          catalog: catalog,
        );
        final fromReceipt = receiptResult.evaluations.single;

        // 2. Rema / loyalty API entry point
        final importSvc = await createImportService([
          RawTransaction(
            externalId: 'tx-1',
            chain: 'Rema 1000',
            lines: [
              RawTransactionLine(externalId: 'line-1', name: testCase.rawName),
            ],
          ),
        ]);
        final importResult = await importSvc.importTransactions(
          catalog: catalog,
        );
        final fromRema = importResult.evaluations.single;

        for (final eval in [fromReceipt, fromRema]) {
          expect(eval.outcome, testCase.expectedOutcome);
          expect(eval.decision, testCase.expectedDecision);
          expect(eval.item?.matchedProductId, testCase.expectedMatchId);
        }

        // Exact numerical parity across both sources.
        expect(fromReceipt.item?.normalizedName, fromRema.item?.normalizedName);
        expect(fromReceipt.match.confidence, fromRema.match.confidence);
        expect(fromReceipt.shelfLifeDays, fromRema.shelfLifeDays);
      });
    }

    test('integration: receipt text normalizes to LineItems, auto-adds '
        'high-confidence items, and surfaces pending confirmation without '
        'writing low-confidence items', () async {
      final saved = <Product>[];
      when(() => productService.addProduct(any())).thenAnswer((
        invocation,
      ) async {
        final p = (invocation.positionalArguments.first as Product).copyWith(
          id: 'prod-${saved.length}',
        );
        saved.add(p);
        return p;
      });

      final receipt = RecognizedReceipt(
        positions: [
          _position('2 STK TINE HELMELK', price: 42.0),
          _position('Helmelk', price: 21.0),
          _position('XXXX 0000 1234', price: 9.0),
        ],
        timestamp: DateTime(2026, 12, 1),
        store: const RecognizedStore(
          value: 'Rema 1000',
          line: ReceiptTextLine(),
        ),
      );

      final result = await receiptService.ingestReceiptDetailed(
        receipt,
        'u1',
        collectionId: 'inv-1',
        catalog: catalog,
      );

      // Only the high-confidence accepted item lands in inventory.
      expect(result.savedProducts, hasLength(1));
      expect(result.savedProducts.single.name, 'Tine Helmelk');
      expect(result.savedProducts.single.mappedFromProductId, 'cat-milk');
      verify(
        () => productService.addExpiry(
          'prod-0',
          any(),
          quantity: 2,
          estimated: any(named: 'estimated'),
          unmatched: any(named: 'unmatched'),
          registeredAt: any(named: 'registeredAt'),
        ),
      ).called(1);
      expect(receiptLines.entryFor('prod-0')?.chain, 'Rema 1000');
      expect(receiptLines.entryFor('prod-0')?.lineName, '2 STK TINE HELMELK');
      verify(
        () => collectionService.addProductsToCollection('inv-1', ['prod-0']),
      ).called(1);

      // The mid-confidence item surfaces in pending confirmation for #193.
      expect(result.hasPendingConfirmation, isTrue);
      expect(result.pendingItems, hasLength(1));
      expect(result.pendingItems.single.item?.normalizedName, 'helmelk');
      expect(result.pendingItems.single.item?.matchedProductId, 'cat-milk');
      expect(result.pendingItems.single.decision, ConfidenceDecision.confirm);
      expect(result.pendingItems.single.input.metadata.storeChain, 'Rema 1000');
      expect(result.pendingItems.single.input.price, 21.0);

      // The garbage item is held out of inventory as rejected lowConfidence.
      expect(result.rejectedItems, hasLength(1));
      expect(
        result.rejectedItems.single.rejectionReason,
        IngestionRejectionReason.lowConfidence,
      );
      expect(result.rejectedItems.single.decision, ConfidenceDecision.hold);
    });
  });
}
