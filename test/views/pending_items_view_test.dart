import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/controllers/pending_items_controller.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/models/receipt_record.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/ingestion_pipeline.dart';
import 'package:foodsavr/services/product_service.dart';
import 'package:foodsavr/services/receipt_ingestion_service.dart';
import 'package:foodsavr/views/pending_items_view.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';
import 'package:receipt_recognition/receipt_recognition.dart';
import 'package:receipt_recognition/src/services/ocr/receipt_text_line.dart';

import '../helpers/fake_receipt_repository.dart';
import '../support/localized_app.dart';

class _Auth extends Mock implements IAuthService {}

class _Ingestion extends Mock implements ReceiptIngestionService {}

class _Products extends Mock implements ProductService {}

class _FakeReceipt extends Fake implements RecognizedReceipt {}

RecognizedPosition _position(String name) => RecognizedPosition(
  product: RecognizedProduct(line: const ReceiptTextLine(), value: name),
  price: RecognizedPrice(line: const ReceiptTextLine(), value: 10),
  timestamp: DateTime(2026, 12, 7),
  operation: Operation.none,
);

void main() {
  late _Ingestion ingestion;
  late PendingItemsController controller;
  late RecognizedReceipt receipt;

  setUpAll(() async {
    await setUpLocalizedApp();
    registerFallbackValue(_FakeReceipt());
  });

  setUp(() async {
    await getIt.reset();
    final auth = _Auth();
    when(auth.getUserId).thenReturn('user');
    final products = _Products();
    when(() => products.getProducts('user')).thenAnswer(
      (_) async => const [
        Product(id: 'bread', name: 'Grovbrød', description: '', userId: 'user'),
        Product(id: 'milk', name: 'Lettmelk', description: '', userId: 'user'),
      ],
    );
    ingestion = _Ingestion();
    final logger = Logger(level: Level.off);
    controller = PendingItemsController(
      ingestion,
      products,
      FakeReceiptRepository(),
      logger,
    );
    getIt
      ..registerSingleton<IAuthService>(auth)
      ..registerSingleton<Logger>(logger)
      ..registerSingleton<ProductService>(products)
      ..registerSingleton<PendingItemsController>(controller);

    receipt = RecognizedReceipt(
      positions: [_position('GROVBRØD HEL'), _position('BANANER')],
      timestamp: DateTime(2026, 12, 7),
      store: const RecognizedStore(value: 'Rema 1000', line: ReceiptTextLine()),
    );
    final id = ReceiptRecord.idFor(receipt);
    final evaluated = IngestionPipeline().ingestBatch(
      [
        for (final (line, name) in ['GROVBRØD HEL', 'BANANER'].indexed)
          IngestionInput(
            id: '$id:$line',
            rawName: name,
            source: IngestionSource.receipt,
          ),
      ],
      catalog: const [CatalogProduct(id: 'bread', name: 'Grovbrød')],
    );
    when(
      () => ingestion.ingestReceiptDetailed(
        any(),
        'user',
        collectionId: any(named: 'collectionId'),
        excluded: any(named: 'excluded'),
        catalog: any(named: 'catalog', that: isNotNull),
      ),
    ).thenAnswer(
      (_) async => ReceiptIngestionResult(
        savedProducts: const [],
        failedItems: 0,
        pendingItems: evaluated.pending,
        rejectedItems: evaluated.rejected,
      ),
    );
    await controller.ingestReceipt(receipt, 'user');
  });

  tearDown(() => getIt.reset());

  /// Answers both save shapes: with and without per-line decisions (#739).
  void answerSave(ReceiptIngestionResult Function() answer) {
    when(
      () => ingestion.ingestReceiptDetailed(
        any(),
        'user',
        collectionId: any(named: 'collectionId'),
        excluded: any(named: 'excluded'),
        lineOverrides: any(named: 'lineOverrides'),
      ),
    ).thenAnswer((_) async => answer());
    when(
      () => ingestion.ingestReceiptDetailed(
        any(),
        'user',
        collectionId: any(named: 'collectionId'),
        excluded: any(named: 'excluded'),
      ),
    ).thenAnswer((_) async => answer());
  }

  Future<void> pump(WidgetTester tester) async {
    await pumpLocalized(tester, const PendingItemsView());
  }

  testWidgets('shows each line with its store, match and count', (
    tester,
  ) async {
    await pump(tester);

    expect(find.text('Rema 1000'), findsOneWidget);
    expect(find.textContaining('2 items to review'), findsOneWidget);
    expect(find.text('GROVBRØD HEL'), findsOneWidget);
    expect(find.textContaining('Similar to Grovbrød'), findsOneWidget);
    expect(find.text('BANANER'), findsOneWidget);
    expect(find.textContaining('No close match'), findsOneWidget);
    // Each kept line offers its target and count (#739): the suggested
    // product by default, a new product when nothing matched, and a stepper.
    expect(find.textContaining('Adds to Grovbrød'), findsOneWidget);
    expect(find.text('New product'), findsOneWidget);
    expect(find.text('Quantity'), findsNWidgets(2));
    expect(find.text('1'), findsNWidgets(2));
    expect(find.text('Add 2 items'), findsOneWidget);
  });

  testWidgets('adds the kept lines and leaves the cleared one out', (
    tester,
  ) async {
    answerSave(
      () => const ReceiptIngestionResult(
        savedProducts: [
          Product(id: 'p1', name: 'GROVBRØD HEL', description: '', userId: ''),
        ],
        failedItems: 0,
      ),
    );
    await pump(tester);

    await tester.tap(find.text('BANANER'));
    await tester.pump();
    await tester.ensureVisible(find.text('Add 1 item'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add 1 item'));
    await tester.pumpAndSettle();

    final captured = verify(
      () => ingestion.ingestReceiptDetailed(
        any(),
        'user',
        collectionId: any(named: 'collectionId'),
        excluded: captureAny(named: 'excluded'),
        lineOverrides: captureAny(named: 'lineOverrides'),
      ),
    ).captured;
    expect(
      (captured[0] as Set<RecognizedPosition>).single.product.formattedValue,
      'BANANER',
    );
    expect(
      (captured[1] as Map<int, PendingLineOverride>)[0],
      const PendingLineOverride(targetProductId: 'bread'),
    );
    expect(find.text('Added 1 item.'), findsOneWidget);
    expect(find.text('Nothing to review'), findsOneWidget);
    expect(controller.countFor('user'), 0);
  });

  testWidgets('picking another product targets it for the save', (
    tester,
  ) async {
    answerSave(
      () => const ReceiptIngestionResult(savedProducts: [], failedItems: 0),
    );
    await pump(tester);

    await tester.tap(find.textContaining('Adds to Grovbrød'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Lettmelk'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Adds to Lettmelk'), findsOneWidget);

    await tester.ensureVisible(find.text('Add 2 items'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add 2 items'));
    await tester.pumpAndSettle();

    final captured =
        verify(
              () => ingestion.ingestReceiptDetailed(
                any(),
                'user',
                collectionId: any(named: 'collectionId'),
                excluded: any(named: 'excluded'),
                lineOverrides: captureAny(named: 'lineOverrides'),
              ),
            ).captured.last
            as Map<int, PendingLineOverride>;
    expect(captured[0]?.targetProductId, 'milk');
    // The line without a suggestion keeps its default: a new product.
    expect(captured.containsKey(1), isFalse);
  });

  testWidgets('choosing a new product over the suggestion targets nothing', (
    tester,
  ) async {
    answerSave(
      () => const ReceiptIngestionResult(savedProducts: [], failedItems: 0),
    );
    await pump(tester);

    await tester.tap(find.textContaining('Adds to Grovbrød'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Create a new product'));
    await tester.pumpAndSettle();
    // Both lines now create a new product: the chosen one and the one
    // without a suggestion.
    expect(find.text('New product'), findsNWidgets(2));

    await tester.ensureVisible(find.text('Add 2 items'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add 2 items'));
    await tester.pumpAndSettle();

    final captured = verify(
      () => ingestion.ingestReceiptDetailed(
        any(),
        'user',
        collectionId: any(named: 'collectionId'),
        excluded: any(named: 'excluded'),
        lineOverrides: captureAny(named: 'lineOverrides'),
      ),
    ).captured;
    // No override means the default write: a new product under the printed
    // line name, not the suggested match.
    expect(captured.single, isNull);
  });

  testWidgets('editing the count sends it with the save', (tester) async {
    answerSave(
      () => const ReceiptIngestionResult(savedProducts: [], failedItems: 0),
    );
    await pump(tester);

    await tester.tap(find.byIcon(Icons.add).first);
    await tester.pump();
    expect(find.text('2'), findsOneWidget);

    await tester.ensureVisible(find.text('Add 2 items'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add 2 items'));
    await tester.pumpAndSettle();

    final captured =
        verify(
              () => ingestion.ingestReceiptDetailed(
                any(),
                'user',
                collectionId: any(named: 'collectionId'),
                excluded: any(named: 'excluded'),
                lineOverrides: captureAny(named: 'lineOverrides'),
              ),
            ).captured.last
            as Map<int, PendingLineOverride>;
    expect(captured[0]?.quantity, 2);
  });

  testWidgets('leaving the review keeps it for later', (tester) async {
    await pump(tester);
    await tester.tap(find.text('BANANER'));
    await tester.pump();

    await pumpLocalized(tester, const SizedBox());
    expect(find.text('GROVBRØD HEL'), findsNothing);
    await pump(tester);

    expect(find.text('GROVBRØD HEL'), findsOneWidget);
    expect(find.text('Add 1 item'), findsOneWidget);
    verifyNever(
      () => ingestion.ingestReceiptDetailed(
        any(),
        'user',
        collectionId: any(named: 'collectionId'),
        excluded: any(named: 'excluded'),
      ),
    );
  });

  testWidgets('clearing every line discards them', (tester) async {
    answerSave(
      () => const ReceiptIngestionResult(savedProducts: [], failedItems: 0),
    );
    await pump(tester);

    await tester.tap(find.text('Clear all'));
    await tester.pump();
    await tester.ensureVisible(find.text('Discard these items'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Discard these items'));
    await tester.pumpAndSettle();

    expect(find.text('Items discarded'), findsOneWidget);
    expect(controller.countFor('user'), 0);
  });

  testWidgets('a failed save keeps the lines and offers a retry', (
    tester,
  ) async {
    answerSave(() => throw StateError('offline'));
    await pump(tester);

    await tester.ensureVisible(find.text('Add 2 items'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add 2 items'));
    await tester.pumpAndSettle();

    expect(find.textContaining('could not be saved'), findsOneWidget);
    expect(find.text('GROVBRØD HEL'), findsOneWidget);
    expect(controller.countFor('user'), 2);

    answerSave(
      () => const ReceiptIngestionResult(savedProducts: [], failedItems: 0),
    );
    await tester.ensureVisible(find.text('Try Again'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Try Again'));
    await tester.pumpAndSettle();

    expect(controller.countFor('user'), 0);
  });
}
