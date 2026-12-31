import 'dart:async';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/i_import_service.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/source_adapter.dart';
import 'package:foodsavr/features/third_party_integration/models/connection_model.dart';
import 'package:foodsavr/features/third_party_integration/services/import_service.dart';
import 'package:foodsavr/features/third_party_integration/services/source_adapter_registry.dart';
import 'package:foodsavr/domains/intake/src/session_receipt_line_tracker.dart';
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
    SessionReceiptLineTracker? receiptLines,
  }) => ImportService(
    auth,
    logger,
    storage,
    http.Client(),
    sources: SourceAdapterRegistry([_FakePurchaseSource(pages)]),
    pipeline: pipeline,
    receiptLines: receiptLines,
  );

  group('ImportService pipeline integration', () {
    test('routes Rema lines through IngestionPipeline and writes only accepted '
        'items when catalog is supplied', () async {
      final written = <Product>[];
      final receiptLines = SessionReceiptLineTracker();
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
      ], receiptLines: receiptLines);

      final result = await service.importTransactions(
        catalog: catalog,
        // Mirrors the real writer: it assigns the document id.
        saveProduct: (product) async {
          written.add(product);
          return product.copyWith(id: 'doc-${written.length}');
        },
      );

      // The writer assigns document ids: a store product code is shared by
      // every purchase of that product.
      expect(written.map((p) => p.id), ['', '']);
      expect(written.map((p) => p.name), ['Tine Helmelk', 'Grovbrød']);
      expect(result.products, hasLength(2));
      expect(written.first.name, 'Tine Helmelk');
      expect(written.first.mappedFromProductId, 'cat-milk');
      expect(written.first.barcode, '7038010000737');
      expect(written.first.toJson().containsKey('expiries'), isFalse);
      // The saved loyalty lines are open receipt lines of the session (S4):
      // the tracker holds their chain and label, never the stored product.
      expect(receiptLines.entryFor('doc-1')?.chain, 'Rema 1000');
      expect(receiptLines.entryFor('doc-1')?.lineName, 'Rema Melk');
      expect(receiptLines.entryFor('doc-2')?.lineName, 'Grovbrød');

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

    test('a retry after a partial write failure writes only the unsaved '
        'line', () async {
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
      final writes = <String>[];

      final failed = await createService([page]).importTransactions(
        catalog: catalog,
        seenTransactions: seen,
        saveProduct: (product) async {
          writes.add(product.name);
          if (product.name == 'Tine Helmelk') {
            throw Exception('firestore unavailable');
          }
          return product;
        },
      );

      expect(failed.products.map((p) => p.name), ['Grovbrød']);
      expect(failed.failedItems, 1);
      expect(seen, {'rema:rema 1000:tx-retry:p1'});

      // Replay once storage recovers: only p2 is written.
      final retried = await createService([page]).importTransactions(
        catalog: catalog,
        seenTransactions: seen,
        saveProduct: (product) async {
          writes.add(product.name);
          return product;
        },
      );

      expect(retried.products.map((p) => p.name), ['Tine Helmelk']);
      expect(retried.failedItems, 0);
      expect(writes, ['Grovbrød', 'Tine Helmelk', 'Tine Helmelk']);
      expect(writes.where((name) => name == 'Grovbrød'), hasLength(1));
      expect(
        seen,
        containsAll([
          'rema:rema 1000:tx-retry',
          'rema:rema 1000:tx-retry:p1',
          'rema:rema 1000:tx-retry:p2',
        ]),
      );
    });

    test('a low-confidence line keeps its transaction retryable, and a later '
        'retry writes only that line', () async {
      const page = TransactionPage([
        RawTransaction(
          externalId: 'tx-held',
          chain: 'Rema 1000',
          lines: [
            RawTransactionLine(externalId: 'p1', name: 'Grovbrød', quantity: 1),
            RawTransactionLine(
              externalId: 'p2',
              name: 'XXXX 9999',
              quantity: 1,
            ),
          ],
        ),
      ]);
      final seen = <String>{};
      final writes = <String>[];
      Future<Product> save(Product product) async {
        writes.add(product.name);
        return product;
      }

      final first = await createService([page]).importTransactions(
        catalog: catalog,
        seenTransactions: seen,
        saveProduct: save,
      );

      expect(first.products.map((p) => p.name), ['Grovbrød']);
      expect(
        first.rejectedItems.single.rejectionReason,
        IngestionRejectionReason.lowConfidence,
      );
      expect(seen, {'rema:rema 1000:tx-held:p1'});

      // The catalog now knows the held line, so a retry accepts it.
      final retried = await createService([page]).importTransactions(
        catalog: [
          ...catalog,
          const CatalogProduct(id: 'cat-x', name: 'XXXX 9999'),
        ],
        seenTransactions: seen,
        saveProduct: save,
      );

      expect(retried.skippedTransactions, 0);
      expect(retried.products.map((p) => p.name), ['XXXX 9999']);
      expect(writes, ['Grovbrød', 'XXXX 9999']);
      expect(seen, {
        'rema:rema 1000:tx-held',
        'rema:rema 1000:tx-held:p1',
        'rema:rema 1000:tx-held:p2',
      });

      final third = await createService([page]).importTransactions(
        catalog: catalog,
        seenTransactions: seen,
        saveProduct: save,
      );
      expect(third.skippedTransactions, 1);
      expect(writes, hasLength(2));
    });

    test('a product code repeated in one transaction is written per line, '
        'and purchases in different transactions stay separate', () async {
      const page = TransactionPage([
        RawTransaction(
          externalId: 'tx-a',
          chain: 'Rema 1000',
          lines: [
            RawTransactionLine(externalId: 'p1', name: 'Grovbrød'),
            RawTransactionLine(externalId: 'p1', name: 'Grovbrød'),
          ],
        ),
        RawTransaction(
          externalId: 'tx-b',
          chain: 'Rema 1000',
          lines: [RawTransactionLine(externalId: 'p1', name: 'Grovbrød')],
        ),
      ]);
      final seen = <String>{};
      final written = <Product>[];

      await createService([page]).importTransactions(
        catalog: catalog,
        seenTransactions: seen,
        saveProduct: (product) async {
          written.add(product);
          return product;
        },
      );

      expect(written, hasLength(3));
      expect(written.map((p) => p.id), everyElement(isEmpty));
      expect(
        seen,
        containsAll([
          'rema:rema 1000:tx-a:p1',
          'rema:rema 1000:tx-a:p1#2',
          'rema:rema 1000:tx-b:p1',
        ]),
      );
    });

    test('overlapping imports sharing seenTransactions write each line '
        'once', () async {
      const page = TransactionPage([
        RawTransaction(
          externalId: 'tx-race',
          chain: 'Rema 1000',
          lines: [RawTransactionLine(externalId: 'p1', name: 'Grovbrød')],
        ),
      ]);
      final seen = <String>{};
      final gate = Completer<void>();
      var writes = 0;
      Future<Product> save(Product product) async {
        writes++;
        await gate.future;
        return product;
      }

      final first = createService([page]).importTransactions(
        catalog: catalog,
        seenTransactions: seen,
        saveProduct: save,
      );
      final second = createService([page]).importTransactions(
        catalog: catalog,
        seenTransactions: seen,
        saveProduct: save,
      );
      await pumpEventQueue();
      gate.complete();
      final results = await Future.wait([first, second]);

      expect(writes, 1);
      expect(results.expand((r) => r.products), hasLength(1));
      expect(
        seen,
        containsAll(['rema:rema 1000:tx-race:p1', 'rema:rema 1000:tx-race']),
      );
    });

    test(
      'a write that fails while another import waits stays retryable',
      () async {
        const page = TransactionPage([
          RawTransaction(
            externalId: 'tx-race-fail',
            chain: 'Rema 1000',
            lines: [RawTransactionLine(externalId: 'p1', name: 'Grovbrød')],
          ),
        ]);
        final seen = <String>{};
        final gate = Completer<void>();
        var writes = 0;
        Future<Product> failing(Product product) async {
          writes++;
          await gate.future;
          throw Exception('firestore unavailable');
        }

        final first = createService([page]).importTransactions(
          catalog: catalog,
          seenTransactions: seen,
          saveProduct: failing,
        );
        final second = createService([page]).importTransactions(
          catalog: catalog,
          seenTransactions: seen,
          saveProduct: failing,
        );
        await pumpEventQueue();
        gate.complete();
        await Future.wait([first, second]);

        expect(writes, 1);
        expect(seen, isEmpty);

        final retried = await createService([page]).importTransactions(
          catalog: catalog,
          seenTransactions: seen,
          saveProduct: (product) async => product,
        );
        expect(retried.products, hasLength(1));
      },
    );

    test('a preview without saveProduct records no replay history', () async {
      const page = TransactionPage([
        RawTransaction(
          externalId: 'tx-preview',
          chain: 'Rema 1000',
          lines: [RawTransactionLine(externalId: 'p1', name: 'Grovbrød')],
        ),
      ]);
      final seen = <String>{};

      final preview = await createService([
        page,
      ]).importTransactions(catalog: catalog, seenTransactions: seen);
      expect(preview.products.map((p) => p.id), ['p1']);
      expect(seen, isEmpty);

      var writes = 0;
      final imported = await createService([page]).importTransactions(
        catalog: catalog,
        seenTransactions: seen,
        saveProduct: (product) async {
          writes++;
          return product;
        },
      );
      expect(writes, 1);
      expect(imported.products, hasLength(1));
    });

    test('without a catalog, materialized lines are not reported as '
        'pending or rejected', () async {
      final result = await createService([
        const TransactionPage([
          RawTransaction(
            externalId: 'tx-legacy',
            chain: 'Rema 1000',
            lines: [
              RawTransactionLine(externalId: 'p1', name: 'XXXX 9999'),
              RawTransactionLine(
                externalId: 'p2',
                name: 'Returned',
                quantity: 0,
              ),
            ],
          ),
        ]),
      ]).importTransactions();

      expect(result.products, hasLength(1));
      expect(result.evaluations, hasLength(2));
      expect(result.evaluations.first.decision, ConfidenceDecision.hold);
      expect(result.pendingItems, isEmpty);
      expect(result.rejectedItems.map((r) => r.input.metadata.externalLineId), [
        'p2',
      ]);
    });

    test('a Rema pack size does not replace the purchased count', () async {
      final result = await createService([
        const TransactionPage([
          RawTransaction(
            externalId: 'tx-eggs',
            chain: 'Rema 1000',
            lines: [
              RawTransactionLine(
                externalId: 'p-eggs',
                name: 'Eggs 12 PK',
                quantity: 2,
              ),
            ],
          ),
        ]),
      ]).importTransactions();

      expect(result.products.single.toJson().containsKey('expiries'), isFalse);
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

    test('the IImportService contract is getProducts only, callable through '
        'the interface', () async {
      TransactionPage page() => const TransactionPage([
        RawTransaction(
          externalId: 'tx-3',
          chain: 'Rema 1000',
          lines: [
            RawTransactionLine(externalId: 'p1', name: 'Grovbrød'),
            RawTransactionLine(externalId: 'p2', name: 'Helmelk'),
          ],
        ),
      ]);

      final IImportService service = createService([page()]);
      final products = await service.getProducts(catalog: catalog);
      expect(products.map((p) => p.id), ['p1']);

      final IImportService unfilteredService = createService([page()]);
      final unfiltered = await unfilteredService.getProducts();
      expect(unfiltered.map((p) => p.id), ['p1', 'p2']);
    });
  });
}
