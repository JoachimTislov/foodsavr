import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/source_adapter.dart';
import 'package:foodsavr/features/third_party_integration/models/connection_model.dart';
import 'package:foodsavr/features/third_party_integration/services/import_service.dart';
import 'package:foodsavr/features/third_party_integration/services/source_adapter_registry.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/services/ingestion_pipeline.dart';
import 'package:foodsavr/services/secure_storage_service.dart';
import 'package:http/http.dart' as http;
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';

class _MockAuthService extends Mock implements IAuthService {}

class _FakePurchaseSource implements SourceAdapter {
  _FakePurchaseSource(this.pages);

  final List<TransactionPage> pages;
  var _index = 0;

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
  Future<TransactionPage> listTransactions({String? since}) async {
    if (_index >= pages.length) return const TransactionPage([]);
    return pages[_index++];
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const catalog = [
    CatalogProduct(
      id: 'cat-milk',
      name: 'Tine Helmelk',
      barcode: '7038010000737',
    ),
    CatalogProduct(id: 'cat-bread', name: 'Grovbrød'),
  ];

  late _MockAuthService auth;
  late SecureStorage storage;
  late Logger logger;

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    auth = _MockAuthService();
    when(() => auth.getUserId()).thenReturn('user-1');
    storage = SecureStorage(const FlutterSecureStorage());
    logger = Logger(level: Level.off);
  });

  ImportService createService(
    List<TransactionPage> pages, {
    IngestionPipeline? pipeline,
  }) => ImportService(
    auth,
    logger,
    storage,
    http.Client(),
    sources: SourceAdapterRegistry([_FakePurchaseSource(pages)]),
    pipeline: pipeline,
  );

  group('ImportService pipeline integration', () {
    test('routes Rema lines through IngestionPipeline and writes only accepted '
        'items when catalog is supplied', () async {
      final written = <Product>[];
      final service = createService([
        const TransactionPage([
          RawTransaction(
            externalId: 'tx-100',
            chain: 'Rema 1000',
            lines: [
              // Exact barcode match -> accepted (1.0)
              RawTransactionLine(
                externalId: 'p-barcode',
                name: 'Rema Melk',
                quantity: 2,
                barcode: '7038010000737',
              ),
              // Exact name match -> accepted (1.0)
              RawTransactionLine(
                externalId: 'p-bread',
                name: 'Grovbrød',
                quantity: 1,
              ),
              // Partial name match -> pending confirmation
              RawTransactionLine(
                externalId: 'p-pending',
                name: 'Helmelk',
                quantity: 1,
              ),
              // Unmatched garbage -> rejected lowConfidence
              RawTransactionLine(
                externalId: 'p-garbage',
                name: 'XXXX 9999',
                quantity: 1,
              ),
              // Invalid zero quantity -> rejected invalidInput
              RawTransactionLine(
                externalId: 'p-returned',
                name: 'Returned',
                quantity: 0,
              ),
              // Invalid blank name -> rejected invalidInput
              RawTransactionLine(
                externalId: 'p-blank',
                name: '   ',
                quantity: 1,
              ),
            ],
          ),
        ]),
      ]);

      final result = await service.importTransactions(
        catalog: catalog,
        saveProduct: (product) async {
          written.add(product);
          return product;
        },
      );

      expect(result.products.map((p) => p.id), ['p-barcode', 'p-bread']);
      expect(written.map((p) => p.id), ['p-barcode', 'p-bread']);
      expect(written.first.name, 'Tine Helmelk');
      expect(written.first.mappedFromProductId, 'cat-milk');
      expect(written.first.barcode, '7038010000737');
      expect(written.first.receiptChain, 'Rema 1000');
      expect(written.first.receiptLineName, 'Rema Melk');
      expect(written.first.expiries.single.quantity, 2);

      // Pending item is retained with full metadata for #193 without writing.
      expect(result.hasPendingConfirmation, isTrue);
      expect(result.pendingItems, hasLength(1));
      expect(result.pendingItems.single.item?.matchedProductId, 'cat-milk');
      expect(result.pendingItems.single.input.metadata.sourceId, 'rema');
      expect(
        result.pendingItems.single.input.metadata.externalTransactionId,
        'tx-100',
      );
      expect(
        result.pendingItems.single.input.metadata.externalLineId,
        'p-pending',
      );

      // Rejected items include both low-confidence and invalid inputs.
      expect(result.rejectedItems, hasLength(3));
      expect(
        result.rejectedItems
            .where(
              (r) => r.rejectionReason == IngestionRejectionReason.invalidInput,
            )
            .map((r) => r.input.metadata.externalLineId),
        ['p-returned', 'p-blank'],
      );
      expect(
        result.rejectedItems
            .where(
              (r) =>
                  r.rejectionReason == IngestionRejectionReason.lowConfidence,
            )
            .map((r) => r.input.metadata.externalLineId),
        ['p-garbage'],
      );
      expect(result.failedItems, 0);
    });

    test(
      'replay skips already-imported transactions via seenTransactions',
      () async {
        const page = TransactionPage([
          RawTransaction(
            externalId: 'tx-replay',
            chain: 'Rema 1000',
            lines: [
              RawTransactionLine(
                externalId: 'p1',
                name: 'Grovbrød',
                quantity: 1,
              ),
            ],
          ),
        ]);
        final seen = <String>{};
        var writes = 0;

        final first = await createService([page]).importTransactions(
          catalog: catalog,
          seenTransactions: seen,
          saveProduct: (product) async {
            writes++;
            return product;
          },
        );
        final second = await createService([page]).importTransactions(
          catalog: catalog,
          seenTransactions: seen,
          saveProduct: (product) async {
            writes++;
            return product;
          },
        );

        expect(first.products, hasLength(1));
        expect(first.skippedTransactions, 0);
        expect(second.products, isEmpty);
        expect(second.skippedTransactions, 1);
        expect(writes, 1);
      },
    );

    test('failed writes report failedItems and leave transaction unmarked '
        'so replay retries cleanly', () async {
      const page = TransactionPage([
        RawTransaction(
          externalId: 'tx-retry',
          chain: 'Rema 1000',
          lines: [
            RawTransactionLine(externalId: 'p1', name: 'Grovbrød', quantity: 1),
            RawTransactionLine(
              externalId: 'p2',
              name: 'Tine Helmelk',
              quantity: 1,
            ),
          ],
        ),
      ]);
      final seen = <String>{};

      var attempt = 0;
      final failed = await createService([page]).importTransactions(
        catalog: catalog,
        seenTransactions: seen,
        saveProduct: (product) async {
          attempt++;
          if (product.id == 'p2') {
            throw Exception('firestore unavailable');
          }
          return product;
        },
      );

      expect(failed.products.map((p) => p.id), ['p1']);
      expect(failed.failedItems, 1);
      expect(seen, isEmpty);
      expect(attempt, 2);

      // Replay succeeds once storage recovers.
      final retried = await createService([page]).importTransactions(
        catalog: catalog,
        seenTransactions: seen,
        saveProduct: (product) async => product,
      );

      expect(retried.products.map((p) => p.id), ['p1', 'p2']);
      expect(retried.failedItems, 0);
      expect(seen, contains('rema:tx-retry'));
    });

    test('getProducts with catalog filters to accepted items only', () async {
      final service = createService([
        const TransactionPage([
          RawTransaction(
            externalId: 'tx-2',
            chain: 'Rema 1000',
            lines: [
              RawTransactionLine(externalId: 'p1', name: 'Grovbrød'),
              RawTransactionLine(externalId: 'p2', name: 'Helmelk'),
            ],
          ),
        ]),
      ]);

      final products = await service.getProducts(catalog: catalog);
      expect(products.map((p) => p.id), ['p1']);
    });
  });
}
