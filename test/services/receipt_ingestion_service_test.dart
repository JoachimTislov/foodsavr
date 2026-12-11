import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:foodsavr/services/receipt_barcode_mapping.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/controllers/collection_preferences_controller.dart';
import 'package:foodsavr/domains/intake/src/session_receipt_line_tracker.dart';
import 'package:foodsavr/interfaces/i_receipt_repository.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/models/receipt_record.dart';
import 'package:foodsavr/services/collection_service.dart';
import 'package:foodsavr/services/ingestion_pipeline.dart';
import 'package:foodsavr/services/product_service.dart';
import 'package:foodsavr/services/receipt_ingestion_service.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';
import 'package:receipt_recognition/receipt_recognition.dart';
import 'package:receipt_recognition/src/models/recognized_unit.dart';
import 'package:receipt_recognition/src/services/ocr/receipt_text_line.dart';

class _MockProductService extends Mock implements ProductService {}

class _MockCollectionService extends Mock implements CollectionService {}

class _MockPreferences extends Mock
    implements CollectionPreferencesController {}

class _FakeProduct extends Fake implements Product {}

class _InMemoryReceiptRepository implements IReceiptRepository {
  final Map<String, ReceiptRecord> records = {};
  bool failExists = false;
  bool failPartsOf = false;
  bool failCreate = false;

  @override
  Future<bool> exists(String userId, String receiptId) async {
    if (failExists) throw Exception('exists query failed');
    return records.containsKey('$userId/$receiptId');
  }

  @override
  Future<bool> create(String userId, ReceiptRecord record) async {
    if (failCreate) throw Exception('create failed');
    final key = '$userId/${record.id}';
    if (records.containsKey(key)) return false;
    records[key] = record;
    return true;
  }

  @override
  Future<List<ReceiptRecord>> partsOf(String userId, String receiptId) async {
    if (failPartsOf) throw Exception('parts query failed');
    return [
      for (final entry in records.entries)
        if (entry.key.startsWith('$userId/') &&
            entry.value.receiptId == receiptId)
          entry.value,
    ];
  }

  @override
  Future<List<ReceiptRecord>> list(String userId) async =>
      ReceiptRecord.consolidate([
        for (final entry in records.entries)
          if (entry.key.startsWith('$userId/')) entry.value,
      ]);
}

class _FailingReceiptRepository implements IReceiptRepository {
  @override
  Future<bool> exists(String userId, String receiptId) async =>
      throw Exception('permission-denied');

  @override
  Future<bool> create(String userId, ReceiptRecord record) async =>
      throw Exception('permission-denied');

  @override
  Future<List<ReceiptRecord>> partsOf(String userId, String receiptId) async =>
      throw Exception('permission-denied');

  @override
  Future<List<ReceiptRecord>> list(String userId) async =>
      throw Exception('permission-denied');
}

class _FailingWriteReceiptRepository extends _InMemoryReceiptRepository {
  @override
  Future<bool> create(String userId, ReceiptRecord record) async =>
      throw Exception('permission-denied');
}

RecognizedPosition _position(String name, {double price = 1.0}) {
  return RecognizedPosition(
    product: RecognizedProduct(line: const ReceiptTextLine(), value: name),
    price: RecognizedPrice(line: const ReceiptTextLine(), value: price),
    timestamp: DateTime.now(),
    operation: Operation.none,
  );
}

RecognizedReceipt _receipt(List<RecognizedPosition> positions) {
  return RecognizedReceipt(
    positions: positions,
    timestamp: DateTime.now(),
    store: const RecognizedStore(value: 'Rema 1000', line: ReceiptTextLine()),
  );
}

void main() {
  late _MockProductService productService;
  late _MockCollectionService collectionService;
  late _MockPreferences preferences;
  late _InMemoryReceiptRepository receipts;
  late SessionReceiptLineTracker receiptLines;
  late ReceiptIngestionService service;
  late List<Product> created;
  late List<({String productId, DateTime date, int quantity, bool estimated})>
  batches;
  var nextId = 0;

  setUpAll(() {
    registerFallbackValue(_FakeProduct());
  });

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    nextId = 0;
    created = [];
    batches = [];
    productService = _MockProductService();
    collectionService = _MockCollectionService();
    preferences = _MockPreferences();
    receipts = _InMemoryReceiptRepository();
    receiptLines = SessionReceiptLineTracker();
    service = ReceiptIngestionService(
      productService,
      collectionService,
      preferences,
      receipts,
      Logger(),
      receiptLines: receiptLines,
    );
    // Mirrors ProductRepository: an empty id is replaced by a generated one.
    when(() => productService.addProduct(any())).thenAnswer((invocation) async {
      final product = invocation.positionalArguments[0] as Product;
      final saved = product.id.isEmpty
          ? product.copyWith(id: 'generated-${nextId++}')
          : product;
      created.add(saved);
      return saved;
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
    ).thenAnswer((invocation) async {
      final productId = invocation.positionalArguments[0] as String;
      batches.add((
        productId: productId,
        date: invocation.positionalArguments[1] as DateTime,
        quantity: invocation.namedArguments[#quantity]! as int,
        estimated: invocation.namedArguments[#estimated]! as bool,
      ));
      return Product(
        id: productId,
        name: '',
        description: '',
        userId: 'user-1',
      );
    });
    when(
      () => collectionService.addProductsToCollection(any(), any()),
    ).thenAnswer((_) async {});
    when(
      () => preferences.resolveDefaultInventoryId(userId: any(named: 'userId')),
    ).thenAnswer((_) async => 'default-inv');
  });

  test(
    'a remembered barcode applies only to the same user, chain and receipt text',
    () async {
      await ReceiptBarcodeMapping().remember(
        'user-1',
        'Rema 1000',
        ' MLK ',
        '7038010000065',
      );
      final sameChain = _receipt([_position('Mlk'), _position('Milk')]);
      await service.ingestReceipt(sameChain, 'user-1');
      await service.ingestReceipt(
        RecognizedReceipt(
          positions: [_position('Mlk')],
          timestamp: DateTime.now(),
          store: const RecognizedStore(
            value: 'Other store',
            line: ReceiptTextLine(),
          ),
        ),
        'user-1',
      );
      await service.ingestReceipt(sameChain, 'user-2');
      expect(created.map((p) => p.barcode), [
        '7038010000065',
        null,
        null,
        null,
        null,
      ]);
      expect(created.first.name, 'Mlk');
    },
  );

  test('returns created products when every line item is saved', () async {
    final products = await service.ingestReceipt(
      _receipt([_position('Milk'), _position('Bread')]),
      'user-1',
    );

    expect(products.length, 2);
  });

  test('throws when saving a line item fails', () async {
    when(
      () => productService.addProduct(any()),
    ).thenThrow(Exception('storage write failed'));

    expect(
      () => service.ingestReceipt(
        _receipt([_position('Milk'), _position('Bread')]),
        'user-1',
      ),
      throwsStateError,
    );
  });

  test('creates products with an empty id for the repository to assign', () {
    final receipt = _receipt([_position('Milk')]);
    return service.ingestReceipt(receipt, 'user-1').then((_) {
      final captured = verify(
        () => productService.addProduct(captureAny()),
      ).captured.cast<Product>();
      expect(captured.single.id, isEmpty);
    });
  });

  group('placement', () {
    test('adds every created product id to the explicit collection', () async {
      final result = await service.ingestReceiptDetailed(
        _receipt([_position('Milk'), _position('Bread'), _position('Soap')]),
        'user-1',
        collectionId: 'inv-1',
      );

      expect(result.collectionId, 'inv-1');
      final added =
          verify(
                () => collectionService.addProductsToCollection(
                  'inv-1',
                  captureAny(),
                ),
              ).captured.single
              as List<String>;
      expect(added, created.map((p) => p.id).toList());
      expect(added.length, 3);
      verifyNever(
        () =>
            preferences.resolveDefaultInventoryId(userId: any(named: 'userId')),
      );
    });

    test('falls back to the default inventory without a collection', () async {
      final result = await service.ingestReceiptDetailed(
        _receipt([_position('Milk')]),
        'user-1',
      );

      expect(result.collectionId, 'default-inv');
      verify(
        () => collectionService.addProductsToCollection('default-inv', [
          'generated-0',
        ]),
      ).called(1);
    });

    test('keeps products standalone when the user has no inventory', () async {
      when(
        () =>
            preferences.resolveDefaultInventoryId(userId: any(named: 'userId')),
      ).thenAnswer((_) async => null);

      final result = await service.ingestReceiptDetailed(
        _receipt([_position('Milk')]),
        'user-1',
      );

      expect(result.collectionId, isNull);
      expect(result.savedProducts.length, 1);
      verifyNever(
        () => collectionService.addProductsToCollection(any(), any()),
      );
    });
  });

  group('expiry', () {
    test(
      'known categories get an estimated expiry, others stay open',
      () async {
        final before = DateTime.now();
        await service.ingestReceiptDetailed(
          _receipt([
            _position('Melk 1L'),
            _position('Brød'),
            _position('Soap'),
          ]),
          'user-1',
          collectionId: 'inv-1',
        );

        final milk = created.firstWhere((p) => p.name == 'Melk 1L');
        final bread = created.firstWhere((p) => p.name == 'Brød');
        final soap = created.firstWhere((p) => p.name == 'Soap');

        final milkBatch = batches.singleWhere(
          (batch) => batch.productId == milk.id,
        );
        final breadBatch = batches.singleWhere(
          (batch) => batch.productId == bread.id,
        );
        final soapBatch = batches.singleWhere(
          (batch) => batch.productId == soap.id,
        );
        expect(milkBatch.quantity, 1);
        expect(
          milkBatch.date.difference(before).inDays,
          inInclusiveRange(6, 7),
        );
        expect(
          breadBatch.date.difference(before).inDays,
          inInclusiveRange(3, 4),
        );
        expect(soapBatch.estimated, isTrue);
        expect(soapBatch.quantity, 1);
      },
    );
  });

  group('idempotency', () {
    test('the same receipt twice adds the items once', () async {
      final receipt = _receipt([_position('Milk'), _position('Bread')]);

      final first = await service.ingestReceiptDetailed(
        receipt,
        'user-1',
        collectionId: 'inv-1',
      );
      final second = await service.ingestReceiptDetailed(
        receipt,
        'user-1',
        collectionId: 'inv-1',
      );

      expect(first.alreadyAdded, isFalse);
      expect(second.alreadyAdded, isTrue);
      expect(second.savedProducts, isEmpty);
      expect(created.length, 2);
      verify(
        () => collectionService.addProductsToCollection('inv-1', any()),
      ).called(1);
      expect(receipts.records.length, 1);
    });

    test('a rescan with the same lines is the same receipt', () async {
      await service.ingestReceipt(
        _receipt([_position('Milk'), _position('Bread')]),
        'user-1',
      );
      final again = await service.ingestReceiptDetailed(
        _receipt([_position('Milk'), _position('Bread')]),
        'user-1',
      );

      expect(again.alreadyAdded, isTrue);
      expect(created.length, 2);
    });

    test('ingestReceipt does not throw for an already added receipt', () async {
      final receipt = _receipt([_position('Milk')]);
      await service.ingestReceipt(receipt, 'user-1');

      expect(await service.ingestReceipt(receipt, 'user-1'), isEmpty);
    });

    test('a different receipt is added', () async {
      await service.ingestReceipt(_receipt([_position('Milk')]), 'user-1');
      final other = await service.ingestReceiptDetailed(
        _receipt([_position('Milk'), _position('Eggs')]),
        'user-1',
      );

      expect(other.alreadyAdded, isFalse);
      expect(created.length, 3);
    });

    test('another user can add the same receipt', () async {
      final receipt = _receipt([_position('Milk')]);
      await service.ingestReceipt(receipt, 'user-1');
      final other = await service.ingestReceiptDetailed(receipt, 'user-2');

      expect(other.alreadyAdded, isFalse);
    });

    test('withheld lines stay open and a retry writes only them', () async {
      final receipt = _receipt([_position('Milk'), _position('Bread')]);
      const milkOnly = [CatalogProduct(id: 'cat-milk', name: 'Milk')];

      final first = await service.ingestReceiptDetailed(
        receipt,
        'user-1',
        collectionId: 'inv-1',
        catalog: milkOnly,
      );

      expect(first.savedProducts.map((p) => p.name), ['Milk']);
      expect(first.rejectedItems.single.input.rawName, 'Bread');
      expect(receipts.records.values.single.isPart, isTrue);
      expect(receipts.records.values.single.lines, [0]);

      // The catalog now knows Bread: only the withheld line is written.
      final retried = await service.ingestReceiptDetailed(
        receipt,
        'user-1',
        collectionId: 'inv-1',
        catalog: [
          ...milkOnly,
          const CatalogProduct(id: 'cat-bread', name: 'Bread'),
        ],
      );

      expect(retried.alreadyAdded, isFalse);
      expect(retried.savedProducts.map((p) => p.name), ['Bread']);
      expect(retried.evaluations.map((e) => e.input.rawName), ['Bread']);
      expect(created.map((p) => p.name), ['Milk', 'Bread']);
      expect(
        receipts.records.values.where((r) => !r.isPart).single.id,
        ReceiptRecord.idFor(receipt),
      );

      final third = await service.ingestReceiptDetailed(
        receipt,
        'user-1',
        catalog: milkOnly,
      );
      expect(third.alreadyAdded, isTrue);
      expect(created, hasLength(2));
    });

    test('a pending line can be confirmed later without rewriting saved '
        'lines', () async {
      final receipt = _receipt([_position('Milk'), _position('Helmelk')]);
      const catalog = [
        CatalogProduct(id: 'cat-milk', name: 'Milk'),
        CatalogProduct(id: 'cat-tine', name: 'Tine Helmelk'),
      ];

      final first = await service.ingestReceiptDetailed(
        receipt,
        'user-1',
        catalog: catalog,
      );
      expect(first.savedProducts.map((p) => p.name), ['Milk']);
      expect(first.pendingItems.single.input.rawName, 'Helmelk');

      // Confirming writes every valid line not yet saved.
      final confirmed = await service.ingestReceiptDetailed(receipt, 'user-1');

      expect(
        confirmed.savedProducts.map(
          (p) => receiptLines.entryFor(p.id)?.lineName,
        ),
        ['Helmelk'],
      );
      expect(created, hasLength(2));
      final completed =
          receipts.records['user-1/${ReceiptRecord.idFor(receipt)}'];
      expect(completed, isNotNull);
      expect(completed!.isPart, isFalse);
      expect(completed.productIds, created.map((p) => p.id).toList());
      expect(completed.itemCount, 2);
      expect(completed.lines, [0, 1]);
      expect(
        (await service.ingestReceiptDetailed(receipt, 'user-1')).alreadyAdded,
        isTrue,
      );
    });

    test('a failed line write is retried without duplicating saved '
        'lines', () async {
      var failBread = true;
      when(() => productService.addProduct(any())).thenAnswer((
        invocation,
      ) async {
        final product = invocation.positionalArguments[0] as Product;
        if (failBread && product.name == 'Bread') {
          throw Exception('storage write failed');
        }
        final saved = product.copyWith(id: 'generated-${nextId++}');
        created.add(saved);
        return saved;
      });
      final receipt = _receipt([_position('Milk'), _position('Bread')]);

      final first = await service.ingestReceiptDetailed(receipt, 'user-1');
      expect(first.failedItems, 1);

      failBread = false;
      final retried = await service.ingestReceiptDetailed(receipt, 'user-1');

      expect(retried.savedProducts.map((p) => p.name), ['Bread']);
      expect(created.map((p) => p.name), ['Milk', 'Bread']);
      final completed =
          receipts.records['user-1/${ReceiptRecord.idFor(receipt)}'];
      expect(completed, isNotNull);
      expect(completed!.productIds, created.map((p) => p.id).toList());
      expect(completed.itemCount, 2);
      expect(completed.lines, [0, 1]);

      final history = await receipts.list('user-1');
      expect(history, hasLength(1));
      expect(history.single.id, ReceiptRecord.idFor(receipt));
      expect(history.single.productIds, created.map((p) => p.id).toList());
      expect(history.single.itemCount, 2);
    });

    test(
      'stops retry without writing products when partial progress lookup fails',
      () async {
        var nextId = 0;
        final created = <Product>[];
        when(() => productService.addProduct(any())).thenAnswer((
          invocation,
        ) async {
          final product = invocation.positionalArguments.first as Product;
          if (product.name == 'Bread') {
            throw Exception('storage write failed');
          }
          final saved = product.copyWith(id: 'generated-${nextId++}');
          created.add(saved);
          return saved;
        });
        final receipt = _receipt([_position('Milk'), _position('Bread')]);

        final first = await service.ingestReceiptDetailed(receipt, 'user-1');
        expect(first.savedProducts.map((p) => p.name), ['Milk']);
        expect(first.failedItems, 1);

        clearInteractions(productService);
        clearInteractions(collectionService);
        receipts.failPartsOf = true;

        await expectLater(
          service.ingestReceiptDetailed(receipt, 'user-1'),
          throwsA(isA<Exception>()),
        );

        verifyNever(() => productService.addProduct(any()));
        verifyNever(
          () => collectionService.addProductsToCollection(any(), any()),
        );
        expect(created.map((p) => p.name), ['Milk']);
      },
    );

    test('stops retry without writing products when existence check fails and '
        'writes only outstanding lines once reads recover', () async {
      var nextId = 0;
      var failBread = true;
      final created = <Product>[];
      when(() => productService.addProduct(any())).thenAnswer((
        invocation,
      ) async {
        final product = invocation.positionalArguments.first as Product;
        if (failBread && product.name == 'Bread') {
          throw Exception('storage write failed');
        }
        final saved = product.copyWith(id: 'generated-${nextId++}');
        created.add(saved);
        return saved;
      });
      final receipt = _receipt([_position('Milk'), _position('Bread')]);

      final first = await service.ingestReceiptDetailed(receipt, 'user-1');
      expect(first.savedProducts.map((p) => p.name), ['Milk']);
      expect(first.failedItems, 1);

      clearInteractions(productService);
      clearInteractions(collectionService);
      receipts.failExists = true;

      await expectLater(
        service.ingestReceiptDetailed(receipt, 'user-1'),
        throwsA(isA<Exception>()),
      );

      verifyNever(() => productService.addProduct(any()));
      verifyNever(
        () => collectionService.addProductsToCollection(any(), any()),
      );
      expect(created.map((p) => p.name), ['Milk']);

      receipts.failExists = false;
      failBread = false;
      final retried = await service.ingestReceiptDetailed(receipt, 'user-1');

      expect(retried.savedProducts.map((p) => p.name), ['Bread']);
      expect(created.map((p) => p.name), ['Milk', 'Bread']);
      expect(
        receipts.records['user-1/${ReceiptRecord.idFor(receipt)}']?.lines,
        [0, 1],
      );
    });

    test('a failed ingest records nothing so the user can retry', () async {
      when(
        () => productService.addProduct(any()),
      ).thenThrow(Exception('storage write failed'));
      final receipt = _receipt([_position('Milk')]);

      await expectLater(
        service.ingestReceipt(receipt, 'user-1'),
        throwsStateError,
      );

      expect(receipts.records, isEmpty);
    });
  });

  group('record unavailable', () {
    test(
      'still places the items when recording the receipt fails after writes',
      () async {
        final failingWrite = ReceiptIngestionService(
          productService,
          collectionService,
          preferences,
          _FailingWriteReceiptRepository(),
          Logger(level: Level.off),
        );

        final result = await failingWrite.ingestReceiptDetailed(
          _receipt([_position('Milk'), _position('Bread')]),
          'user-1',
          collectionId: 'inv-1',
        );

        expect(result.alreadyAdded, isFalse);
        expect(result.savedProducts.length, 2);
        verify(
          () => collectionService.addProductsToCollection('inv-1', [
            'generated-0',
            'generated-1',
          ]),
        ).called(1);
      },
    );

    test(
      'stops without writing products when prior receipt progress cannot be read',
      () async {
        final failingRead = ReceiptIngestionService(
          productService,
          collectionService,
          preferences,
          _FailingReceiptRepository(),
          Logger(level: Level.off),
        );

        await expectLater(
          failingRead.ingestReceiptDetailed(
            _receipt([_position('Milk'), _position('Bread')]),
            'user-1',
            collectionId: 'inv-1',
          ),
          throwsA(isA<Exception>()),
        );

        verifyNever(() => productService.addProduct(any()));
        verifyNever(
          () => collectionService.addProductsToCollection(any(), any()),
        );
      },
    );
  });

  group('ReceiptRecord keys', () {
    test('follows ADR 0005: receipt:<store>:<hash>', () {
      final key = ReceiptRecord.idFor(_receipt([_position('Milk')]));

      expect(key, matches(RegExp(r'^receipt:rema-1000:[0-9a-f]{32}$')));
    });

    test('uses app when no store was recognized', () {
      final key = ReceiptRecord.idFor(
        RecognizedReceipt(
          positions: [_position('Milk')],
          timestamp: DateTime.now(),
        ),
      );

      expect(key, startsWith('receipt:app:'));
    });

    test('differs when the positions differ', () {
      expect(
        ReceiptRecord.idFor(_receipt([_position('Milk')])),
        isNot(ReceiptRecord.idFor(_receipt([_position('Bread')]))),
      );
    });
  });

  group('legacy path without a catalog', () {
    RecognizedPosition withUnitQuantity(
      String name,
      int quantity,
    ) => RecognizedPosition(
      product: RecognizedProduct(line: const ReceiptTextLine(), value: name),
      price: RecognizedPrice(line: const ReceiptTextLine(), value: 1.0),
      timestamp: DateTime.now(),
      operation: Operation.none,
      unit: RecognizedUnit.fromNumbers(quantity, 1.0, const ReceiptTextLine()),
    );

    test('a non-positive OCR unit quantity still saves one item', () async {
      final result = await service.ingestReceiptDetailed(
        _receipt([withUnitQuantity('Grovbrød', 0)]),
        'user-1',
      );

      expect(result.savedProducts, hasLength(1));
      expect(
        batches
            .singleWhere(
              (batch) => batch.productId == result.savedProducts.single.id,
            )
            .quantity,
        1,
      );
    });

    test('a recognized unit quantity is the stored count', () async {
      final result = await service.ingestReceiptDetailed(
        _receipt([withUnitQuantity('Eggs 12 PK', 2)]),
        'user-1',
      );

      expect(
        batches
            .singleWhere(
              (batch) => batch.productId == result.savedProducts.single.id,
            )
            .quantity,
        2,
      );
    });

    test('a label count prefix applies without a unit quantity', () async {
      final result = await service.ingestReceiptDetailed(
        _receipt([_position('2 STK TINE HELMELK 1L')]),
        'user-1',
      );

      expect(
        batches
            .singleWhere(
              (batch) => batch.productId == result.savedProducts.single.id,
            )
            .quantity,
        2,
      );
    });

    test('saved low-confidence lines are not reported as rejected', () async {
      final result = await service.ingestReceiptDetailed(
        _receipt([_position('XXXX 0000 1234'), _position('   ')]),
        'user-1',
      );

      expect(result.savedProducts, hasLength(1));
      expect(result.evaluations, hasLength(2));
      expect(result.evaluations.first.decision, ConfidenceDecision.hold);
      expect(result.pendingItems, isEmpty);
      expect(result.rejectedItems, hasLength(1));
      expect(result.rejectedItems.single.isInvalid, isTrue);
    });
  });

  group('unified ingestion pipeline gating', () {
    const catalog = [
      CatalogProduct(
        id: 'cat-milk',
        name: 'Tine Helmelk',
        barcode: '7038010000737',
      ),
      CatalogProduct(id: 'cat-bread', name: 'Grovbrød'),
    ];

    test(
      'writes only accepted items and surfaces pending and rejected items',
      () async {
        final receipt = _receipt([
          _position('2 STK TINE HELMELK', price: 42.0),
          _position('Helmelk', price: 21.0),
          _position('XXXX 0000 1234', price: 9.0),
          _position('   ', price: 0.0),
        ]);

        final result = await service.ingestReceiptDetailed(
          receipt,
          'user-1',
          collectionId: 'inv-1',
          catalog: catalog,
        );

        expect(result.savedProducts, hasLength(1));
        expect(result.savedProducts.single.name, 'Tine Helmelk');
        expect(result.savedProducts.single.mappedFromProductId, 'cat-milk');
        expect(
          batches
              .singleWhere(
                (batch) => batch.productId == result.savedProducts.single.id,
              )
              .quantity,
          2,
        );

        expect(result.hasPendingConfirmation, isTrue);
        expect(result.pendingItems, hasLength(1));
        expect(result.pendingItems.single.item?.matchedProductId, 'cat-milk');
        expect(result.pendingItems.single.decision, ConfidenceDecision.confirm);

        expect(result.rejectedItems, hasLength(2));
        expect(result.rejectedItems.map((e) => e.rejectionReason).toList(), [
          IngestionRejectionReason.lowConfidence,
          IngestionRejectionReason.invalidInput,
        ]);
        expect(result.evaluations, hasLength(4));
        verify(
          () => collectionService.addProductsToCollection('inv-1', [
            'generated-0',
          ]),
        ).called(1);
      },
    );

    test(
      'remembered barcode short-circuits receipt match to accepted (1.0)',
      () async {
        await ReceiptBarcodeMapping().remember(
          'user-1',
          'Rema 1000',
          'TINE H-MLK',
          '7038010000737',
        );

        final result = await service.ingestReceiptDetailed(
          _receipt([_position('TINE H-MLK')]),
          'user-1',
          collectionId: 'inv-1',
          catalog: catalog,
        );

        expect(result.savedProducts, hasLength(1));
        expect(result.savedProducts.single.name, 'Tine Helmelk');
        expect(result.savedProducts.single.barcode, '7038010000737');
        expect(result.evaluations.single.match.confidence, 1.0);
        expect(result.evaluations.single.isAccepted, isTrue);
      },
    );

    test('all-pending receipt writes nothing, does not throw, and leaves '
        'receipt unrecorded', () async {
      final receipt = _receipt([_position('Helmelk')]);

      final saved = await service.ingestReceipt(
        receipt,
        'user-1',
        collectionId: 'inv-1',
        catalog: catalog,
      );

      expect(saved, isEmpty);
      expect(receipts.records, isEmpty);
      verifyNever(() => productService.addProduct(any()));
      verifyNever(
        () => collectionService.addProductsToCollection(any(), any()),
      );
    });
  });

  group('concurrent ingests', () {
    test('two concurrent ingests of one receipt write it once', () async {
      final receipt = _receipt([_position('Milk'), _position('Bread')]);

      final results = await Future.wait([
        service.ingestReceiptDetailed(receipt, 'user-1'),
        service.ingestReceiptDetailed(receipt, 'user-1'),
      ]);

      expect(created.map((p) => p.name), ['Milk', 'Bread']);
      expect(results.map((r) => r.alreadyAdded), [false, true]);
      expect(receipts.records, hasLength(1));
    });

    test('a failed ingest does not block the next one', () async {
      final receipt = _receipt([_position('Milk')]);
      receipts.failExists = true;
      await expectLater(
        service.ingestReceiptDetailed(receipt, 'user-1'),
        throwsException,
      );
      receipts.failExists = false;

      final retry = await service.ingestReceiptDetailed(receipt, 'user-1');

      expect(retry.savedProducts.map((p) => p.name), ['Milk']);
    });
  });

  group('confirming reviewed lines', () {
    const catalog = [CatalogProduct(id: 'cat-tine', name: 'Tine Helmelk')];

    test('discarding every line records the receipt as handled', () async {
      final receipt = _receipt([_position('Helmelk')]);
      await service.ingestReceiptDetailed(receipt, 'user-1', catalog: catalog);
      expect(receipts.records, isEmpty);

      final cleared = await service.ingestReceiptDetailed(
        receipt,
        'user-1',
        excluded: {...receipt.positions},
      );

      expect(cleared.savedProducts, isEmpty);
      expect(cleared.failedItems, 0);
      final record = receipts.records['user-1/${ReceiptRecord.idFor(receipt)}'];
      expect(record!.productIds, isEmpty);
      final rescan = await service.ingestReceiptDetailed(
        receipt,
        'user-1',
        catalog: catalog,
      );
      expect(rescan.alreadyAdded, isTrue);
      expect(rescan.pendingItems, isEmpty);
      verifyNever(() => productService.addProduct(any()));
    });

    test('a failed record of a discard-only save is reported', () async {
      final receipt = _receipt([_position('Helmelk')]);
      receipts.failCreate = true;

      await expectLater(
        service.ingestReceiptDetailed(
          receipt,
          'user-1',
          excluded: {...receipt.positions},
        ),
        throwsException,
      );
      expect(receipts.records, isEmpty);
    });

    test(
      'discarding the rest of a partly added receipt completes it',
      () async {
        final receipt = _receipt([
          _position('Tine Helmelk'),
          _position('Eggs'),
        ]);
        final first = await service.ingestReceiptDetailed(
          receipt,
          'user-1',
          catalog: catalog,
        );
        expect(first.savedProducts, hasLength(1));

        await service.ingestReceiptDetailed(
          receipt,
          'user-1',
          excluded: {receipt.positions[1]},
        );

        final record =
            receipts.records['user-1/${ReceiptRecord.idFor(receipt)}'];
        expect(record!.isPart, isFalse);
        expect(record.productIds, ['generated-0']);
        expect(record.lines, [0]);
      },
    );
  });

  group('line overrides (#739)', () {
    /// The (product id, date, quantity, estimated) of every stock write to an
    /// existing product.
    final stockWrites = <(String, DateTime, int, bool)>[];

    setUp(() {
      stockWrites.clear();
      when(
        () => productService.addExpiry(
          any(),
          any(),
          quantity: any(named: 'quantity'),
          estimated: any(named: 'estimated'),
          unmatched: any(named: 'unmatched'),
          registeredAt: any(named: 'registeredAt'),
        ),
      ).thenAnswer((invocation) async {
        final productId = invocation.positionalArguments[0] as String;
        final date = invocation.positionalArguments[1] as DateTime;
        stockWrites.add((
          productId,
          date,
          invocation.namedArguments[#quantity]! as int,
          invocation.namedArguments[#estimated]! as bool,
        ));
        return Product(
          id: productId,
          name: 'Existing $productId',
          description: '',
          userId: 'user-1',
        );
      });
    });

    test(
      'a target override adds stock to the existing product instead of a new one',
      () async {
        final receipt = _receipt([_position('Helmelk')]);

        final result = await service.ingestReceiptDetailed(
          receipt,
          'user-1',
          lineOverrides: {
            0: const PendingLineOverride(targetProductId: 'existing-1'),
          },
        );

        expect(result.failedItems, 0);
        expect(stockWrites, hasLength(1));
        expect(stockWrites.single.$1, 'existing-1');
        expect(stockWrites.single.$3, 1);
        expect(stockWrites.single.$4, isTrue);
        verifyNever(() => productService.addProduct(any()));
        expect(result.savedProducts.single.id, 'existing-1');
        // The line is saved, but the pre-existing target is never listed as
        // the receipt's product: a revert deletes the recorded ids.
        final record =
            receipts.records['user-1/${ReceiptRecord.idFor(receipt)}'];
        expect(record!.productIds, isEmpty);
        expect(record.lines, [0]);
        verifyNever(
          () => collectionService.addProductsToCollection(any(), any()),
        );
        // The line stays matchable for a later scan under the target.
        expect(receiptLines.entryFor('existing-1')?.lineName, 'Helmelk');
      },
    );

    test('a quantity override sets the count of the created product', () async {
      final result = await service.ingestReceiptDetailed(
        _receipt([_position('Helmelk'), _position('Yoghurt')]),
        'user-1',
        lineOverrides: {1: const PendingLineOverride(quantity: 3)},
      );

      expect(result.savedProducts, hasLength(2));
      expect(stockWrites.last.$3, 3);
      expect(stockWrites.first.$3, isNot(3));
    });

    test(
      'a target and quantity override combine into one stock write',
      () async {
        await service.ingestReceiptDetailed(
          _receipt([_position('Helmelk')]),
          'user-1',
          lineOverrides: {
            0: const PendingLineOverride(
              targetProductId: 'existing-2',
              quantity: 4,
            ),
          },
        );

        expect(stockWrites, hasLength(1));
        expect(stockWrites.single.$1, 'existing-2');
        expect(stockWrites.single.$3, 4);
        verifyNever(() => productService.addProduct(any()));
      },
    );

    test(
      'a missing target product fails that line and records the rest',
      () async {
        when(
          () => productService.addExpiry(
            any(),
            any(),
            quantity: any(named: 'quantity'),
            estimated: any(named: 'estimated'),
            unmatched: any(named: 'unmatched'),
            registeredAt: any(named: 'registeredAt'),
          ),
        ).thenAnswer((invocation) async {
          final productId = invocation.positionalArguments[0] as String;
          if (productId == 'gone') throw Exception('product missing');
          stockWrites.add((
            productId,
            invocation.positionalArguments[1] as DateTime,
            invocation.namedArguments[#quantity]! as int,
            invocation.namedArguments[#estimated]! as bool,
          ));
          return Product(
            id: productId,
            name: '',
            description: '',
            userId: 'user-1',
          );
        });

        final result = await service.ingestReceiptDetailed(
          _receipt([_position('Helmelk'), _position('Yoghurt')]),
          'user-1',
          lineOverrides: {
            0: const PendingLineOverride(targetProductId: 'gone'),
          },
        );

        expect(result.failedItems, 1);
        expect(result.savedProducts.single.name, 'Yoghurt');
        // The unsaved line keeps the receipt open as a part.
        final record = receipts.records.values.single;
        expect(record.isPart, isTrue);
        expect(record.lines, [1]);
      },
    );

    test('overrides leave calls without them unchanged', () async {
      final receipt = _receipt([_position('Helmelk')]);
      final without = await service.ingestReceiptDetailed(
        receipt,
        'user-1',
        excluded: {receipt.positions.first},
      );

      expect(without.savedProducts, isEmpty);
      expect(stockWrites, isEmpty);
      final rescan = await service.ingestReceiptDetailed(
        receipt,
        'user-1',
        catalog: const [CatalogProduct(id: 'c', name: 'Tine')],
      );
      expect(rescan.alreadyAdded, isTrue);
      expect(rescan.pendingItems, isEmpty);
    });
  });
}
