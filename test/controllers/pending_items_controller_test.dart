import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/controllers/pending_items_controller.dart';
import 'package:foodsavr/controllers/preferences_controller.dart';
import 'package:foodsavr/interfaces/i_receipt_repository.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/models/receipt_record.dart';
import 'package:foodsavr/services/collection_service.dart';
import 'package:foodsavr/services/product_service.dart';
import 'package:foodsavr/services/receipt_ingestion_service.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';
import 'package:receipt_recognition/receipt_recognition.dart';
import 'package:receipt_recognition/src/services/ocr/receipt_text_line.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

class _Products extends Mock implements ProductService {}

class _Collections extends Mock implements CollectionService {}

class _Preferences extends Mock implements PreferencesController {}

class _FakeProduct extends Fake implements Product {}

class _Receipts implements IReceiptRepository {
  final Map<String, ReceiptRecord> records = {};
  bool failExists = false;

  @override
  Future<bool> exists(String userId, String receiptId) async {
    if (failExists) throw StateError('offline');
    return records.containsKey(receiptId);
  }

  @override
  Future<bool> create(String userId, ReceiptRecord record) async =>
      records.putIfAbsent(record.id, () => record) == record;

  @override
  Future<List<ReceiptRecord>> partsOf(String userId, String receiptId) async =>
      [
        for (final record in records.values)
          if (record.receiptId == receiptId) record,
      ];

  @override
  Future<List<ReceiptRecord>> list(String userId) async =>
      records.values.toList();
}

RecognizedPosition _position(String name) => RecognizedPosition(
  product: RecognizedProduct(line: const ReceiptTextLine(), value: name),
  price: RecognizedPrice(line: const ReceiptTextLine(), value: 10),
  timestamp: DateTime(2026, 12, 7),
  operation: Operation.none,
);

const _owned = [
  Product(id: 'milk', name: 'Lettmelk', description: '', userId: 'user'),
  Product(id: 'bread', name: 'Grovbrød', description: '', userId: 'user'),
];

void main() {
  late _Products products;
  late _Receipts receipts;
  late PendingItemsController controller;
  late List<Product> written;
  late List<(String, int)> stocked;
  late Set<String> failing;
  late RecognizedReceipt receipt;

  setUpAll(() {
    registerFallbackValue(_FakeProduct());
    registerFallbackValue(DateTime(2026));
  });

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    products = _Products();
    receipts = _Receipts();
    written = [];
    stocked = [];
    failing = {};
    final collections = _Collections();
    final preferences = _Preferences();
    when(
      () => products.getProducts('user'),
    ).thenAnswer((_) async => List.of(_owned));
    when(() => products.addProduct(any())).thenAnswer((invocation) async {
      final product = invocation.positionalArguments.first as Product;
      if (failing.contains(product.receiptLineName)) {
        throw StateError('write failed');
      }
      final saved = product.copyWith(id: 'p${written.length}');
      written.add(saved);
      return saved;
    });
    when(
      () => products.addExpiry(
        any(),
        any(),
        quantity: any(named: 'quantity'),
        estimated: any(named: 'estimated'),
        registeredAt: any(named: 'registeredAt'),
      ),
    ).thenAnswer((invocation) async {
      final id = invocation.positionalArguments.first as String;
      final quantity = invocation.namedArguments[#quantity] as int;
      stocked.add((id, quantity));
      return _owned.firstWhere((p) => p.id == id);
    });
    when(
      () => collections.addProductsToCollection(any(), any()),
    ).thenAnswer((_) async {});
    when(
      () => preferences.resolveDefaultInventoryId(userId: 'user'),
    ).thenAnswer((_) async => 'inv');
    final logger = Logger(level: Level.off);
    controller = PendingItemsController(
      ReceiptIngestionService(
        products,
        collections,
        preferences,
        receipts,
        logger,
      ),
      products,
      receipts,
      logger,
    );
    receipt = RecognizedReceipt(
      positions: [
        _position('LETTMELK'),
        _position('GROVBRØD HEL'),
        _position('BANANER'),
      ],
      timestamp: DateTime(2026, 12, 7),
      store: const RecognizedStore(value: 'Rema 1000', line: ReceiptTextLine()),
    );
  });

  List<String?> writtenLines() =>
      written.map((p) => p.receiptLineName).toList();

  test('an ingest adds accepted lines and queues the uncertain ones', () async {
    final (:result, :review) = await controller.ingestReceipt(receipt, 'user');

    expect(writtenLines(), ['LETTMELK']);
    expect(result.savedProducts, hasLength(1));
    expect(review!.storeChain, 'Rema 1000');
    expect(review.items.map((i) => i.evaluated.input.rawName), [
      'GROVBRØD HEL',
      'BANANER',
    ]);
    final [bread, bananas] = review.items;
    expect(bread.hasSuggestion, isTrue);
    expect(bread.evaluated.match.product!.name, 'Grovbrød');
    expect(bananas.hasSuggestion, isFalse);
    expect(controller.countFor('user'), 2);
    expect(controller.reviewsFor('other'), isEmpty);
  });

  test('saving adds kept lines once and leaves discarded ones out', () async {
    final review = (await controller.ingestReceipt(receipt, 'user')).review!;
    final saved = <Product>[];
    final again = (await controller.ingestReceipt(
      receipt,
      'user',
      onSaved: saved.addAll,
    )).review!;
    expect(controller.reviewsFor('user'), [again]);
    expect(review, isNot(again));

    controller.setKeep(again, again.items.last, false);
    final outcome = await controller.save(again);

    expect(outcome.done, isTrue);
    expect(writtenLines(), ['LETTMELK']);
    expect(stocked, [('bread', 1)]);
    expect(saved.map((p) => p.id), ['bread']);
    expect(controller.reviewsFor('user'), isEmpty);

    // The receipt is complete: scanning it again adds nothing.
    final (:result, review: none) = await controller.ingestReceipt(
      receipt,
      'user',
    );
    expect(result.alreadyAdded, isTrue);
    expect(none, isNull);
    expect(writtenLines(), hasLength(1));
    expect(stocked, hasLength(1));
  });

  test('discarding every line leaves inventory unchanged', () async {
    final review = (await controller.ingestReceipt(receipt, 'user')).review!;
    controller.setAll(review, false);
    expect(review.keptCount, 0);

    final outcome = await controller.save(review);

    expect(outcome.done, isTrue);
    expect(outcome.saved, isEmpty);
    expect(writtenLines(), ['LETTMELK']);
    expect(controller.reviewsFor('user'), isEmpty);
  });

  test(
    'a failed write keeps only the unsaved line, and a retry adds it',
    () async {
      final review = (await controller.ingestReceipt(receipt, 'user')).review!;
      failing.add('BANANER');

      final first = await controller.save(review);

      expect(first.done, isFalse);
      expect(review.status, PendingSaveStatus.failed);
      expect(review.failedItems, 1);
      expect(review.items.map((i) => i.evaluated.input.rawName), ['BANANER']);
      expect(controller.reviewsFor('user'), [review]);

      failing.clear();
      final retry = await controller.save(review);

      expect(retry.done, isTrue);
      expect(writtenLines(), ['LETTMELK', 'BANANER']);
      expect(stocked, [('bread', 1)]);
      expect(controller.reviewsFor('user'), isEmpty);
    },
  );

  test('an unreachable store keeps the whole review for a retry', () async {
    final review = (await controller.ingestReceipt(receipt, 'user')).review!;
    controller.setKeep(review, review.items.first, false);
    receipts.failExists = true;

    final outcome = await controller.save(review);

    expect(outcome.done, isFalse);
    expect(review.status, PendingSaveStatus.failed);
    expect(review.failedItems, 0);
    expect(review.items, hasLength(2));
    expect(review.items.first.keep, isFalse);
    expect(writtenLines(), ['LETTMELK']);
  });

  for (final (label, answer) in [
    ('an unreadable product list', () => throw StateError('offline')),
    ('no products yet', () async => <Product>[]),
  ]) {
    test('with $label every line is added as before', () async {
      when(() => products.getProducts('user')).thenAnswer((_) => answer());

      final (:result, :review) = await controller.ingestReceipt(
        receipt,
        'user',
      );

      expect(review, isNull);
      expect(result.savedProducts, hasLength(3));
      expect(controller.countFor('user'), 0);
    });
  }

  test('a second tap while saving writes nothing twice', () async {
    final review = (await controller.ingestReceipt(receipt, 'user')).review!;

    final first = controller.save(review);
    final second = await controller.save(review);
    await first;

    expect(second.done, isFalse);
    expect(writtenLines(), ['LETTMELK', 'BANANER']);
    expect(stocked, [('bread', 1)]);
  });

  test('a kept suggestion adds stock to the suggested product', () async {
    final review = (await controller.ingestReceipt(receipt, 'user')).review!;
    final bread = review.items.first;
    expect(bread.useSuggestion, isTrue);
    controller.setKeep(review, review.items.last, false);

    final outcome = await controller.save(review);

    expect(outcome.done, isTrue);
    expect(stocked, [('bread', 1)]);
    expect(writtenLines(), ['LETTMELK']);
  });

  test('a declined suggestion adds the line as printed', () async {
    final review = (await controller.ingestReceipt(receipt, 'user')).review!;
    final [bread, bananas] = review.items;
    expect(bananas.useSuggestion, isFalse);
    controller.setUseSuggestion(review, bread, false);
    expect(bread.useSuggestion, isFalse);
    // A line without a suggestion cannot apply one.
    controller.setUseSuggestion(review, bananas, true);
    expect(bananas.useSuggestion, isFalse);

    await controller.save(review);

    expect(stocked, isEmpty);
    expect(writtenLines(), ['LETTMELK', 'GROVBRØD HEL', 'BANANER']);
  });

  test('clearing every line and rescanning holds nothing again', () async {
    final review = (await controller.ingestReceipt(receipt, 'user')).review!;
    controller.setAll(review, false);
    await controller.save(review);

    final (:result, review: again) = await controller.ingestReceipt(
      receipt,
      'user',
    );

    expect(again, isNull);
    expect(result.alreadyAdded, isTrue);
    expect(controller.countFor('user'), 0);
    expect(writtenLines(), ['LETTMELK']);
    expect(stocked, isEmpty);
  });
}
