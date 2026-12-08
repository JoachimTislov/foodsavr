import 'package:flutter/widgets.dart';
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
      ],
    );
    ingestion = _Ingestion();
    controller = PendingItemsController(
      ingestion,
      products,
      FakeReceiptRepository(),
      Logger(level: Level.off),
    );
    getIt
      ..registerSingleton<IAuthService>(auth)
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

  void answerSave(ReceiptIngestionResult Function() answer) => when(
    () => ingestion.ingestReceiptDetailed(
      any(),
      'user',
      collectionId: any(named: 'collectionId'),
      excluded: any(named: 'excluded'),
      matches: any(named: 'matches'),
    ),
  ).thenAnswer((_) async => answer());

  List<dynamic> captureSave() => verify(
    () => ingestion.ingestReceiptDetailed(
      any(),
      'user',
      collectionId: any(named: 'collectionId'),
      excluded: captureAny(named: 'excluded'),
      matches: captureAny(named: 'matches'),
    ),
  ).captured;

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
    expect(find.textContaining('Quantity 1'), findsNWidgets(2));
    expect(find.text('Add to Grovbrød'), findsOneWidget);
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
    await tester.tap(find.text('Add 1 item'));
    await tester.pumpAndSettle();

    final [excluded as Set<RecognizedPosition>, matches] = captureSave();
    expect(excluded.single.product.formattedValue, 'BANANER');
    expect(matches, {0: 'bread'});
    expect(find.text('Added 1 item.'), findsOneWidget);
    expect(find.text('Nothing to review'), findsOneWidget);
    expect(controller.countFor('user'), 0);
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
        matches: any(named: 'matches'),
      ),
    );
  });

  testWidgets('a declined suggestion adds the line as printed', (tester) async {
    answerSave(
      () => const ReceiptIngestionResult(savedProducts: [], failedItems: 0),
    );
    await pump(tester);

    await tester.tap(find.text('Add to Grovbrød'));
    await tester.pump();
    expect(
      controller.reviewsFor('user').single.items.first.useSuggestion,
      isFalse,
    );
    await tester.tap(find.text('Add 2 items'));
    await tester.pumpAndSettle();

    final [excluded as Set<RecognizedPosition>, matches] = captureSave();
    expect(excluded, isEmpty);
    expect(matches, isEmpty);
  });

  testWidgets('clearing every line discards them', (tester) async {
    answerSave(
      () => const ReceiptIngestionResult(savedProducts: [], failedItems: 0),
    );
    await pump(tester);

    await tester.tap(find.text('Clear all'));
    await tester.pump();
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

    await tester.tap(find.text('Add 2 items'));
    await tester.pumpAndSettle();

    expect(find.textContaining('could not be saved'), findsOneWidget);
    expect(find.text('GROVBRØD HEL'), findsOneWidget);
    expect(controller.countFor('user'), 2);

    answerSave(
      () => const ReceiptIngestionResult(savedProducts: [], failedItems: 0),
    );
    await tester.tap(find.text('Try Again'));
    await tester.pumpAndSettle();

    expect(controller.countFor('user'), 0);
  });
}
