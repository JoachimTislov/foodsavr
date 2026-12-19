import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/models/receipt_record.dart';
import 'package:foodsavr/services/product_service.dart';
import 'package:foodsavr/widgets/receipt/receipt_details_sheet.dart';
import 'package:mocktail/mocktail.dart';

import '../../support/localized_app.dart';

class _Products extends Mock implements ProductService {}

void main() {
  setUpAll(setUpLocalizedApp);

  ReceiptRecord record({
    String? store,
    DateTime? purchaseDate,
    List<String> productIds = const [],
    int itemCount = 0,
  }) => ReceiptRecord(
    id: 'receipt:test:abc',
    provider: 'test',
    externalId: 'abc',
    occurredAt: DateTime(2026, 3, 10),
    store: store,
    purchaseDate: purchaseDate,
    itemCount: itemCount,
    productIds: productIds,
  );

  testWidgets('renders store name, date and item count', (tester) async {
    final products = _Products();
    when(() => products.getProductById(any())).thenAnswer((_) async => null);

    await pumpLocalized(
      tester,
      Scaffold(
        body: ReceiptDetailsSheet(
          record: record(
            store: 'Rema 1000',
            purchaseDate: DateTime(2026, 3, 10),
            itemCount: 3,
          ),
          products: products,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Rema 1000'), findsOneWidget);
    expect(find.textContaining('3 items'), findsOneWidget);
    expect(find.textContaining('March'), findsOneWidget);
  });

  testWidgets('shows unknown store when store is null', (tester) async {
    final products = _Products();
    when(() => products.getProductById(any())).thenAnswer((_) async => null);

    await pumpLocalized(
      tester,
      Scaffold(
        body: ReceiptDetailsSheet(
          record: record(itemCount: 1),
          products: products,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Unknown store'), findsOneWidget);
  });

  testWidgets('lists resolved product names', (tester) async {
    final products = _Products();
    when(() => products.getProductById('p1')).thenAnswer(
      (_) async => const Product(
        id: 'p1',
        name: 'Milk',
        description: '',
        userId: 'user',
      ),
    );
    when(() => products.getProductById('p2')).thenAnswer(
      (_) async => const Product(
        id: 'p2',
        name: 'Bread',
        description: '',
        userId: 'user',
      ),
    );

    await pumpLocalized(
      tester,
      Scaffold(
        body: ReceiptDetailsSheet(
          record: record(
            store: 'Rema 1000',
            productIds: ['p1', 'p2'],
            itemCount: 2,
          ),
          products: products,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Milk'), findsOneWidget);
    expect(find.text('Bread'), findsOneWidget);
  });

  testWidgets('omits products that fail to resolve', (tester) async {
    final products = _Products();
    when(() => products.getProductById('p1')).thenAnswer(
      (_) async => const Product(
        id: 'p1',
        name: 'Milk',
        description: '',
        userId: 'user',
      ),
    );
    when(() => products.getProductById('p2')).thenThrow(StateError('gone'));

    await pumpLocalized(
      tester,
      Scaffold(
        body: ReceiptDetailsSheet(
          record: record(
            store: 'Rema 1000',
            productIds: ['p1', 'p2'],
            itemCount: 2,
          ),
          products: products,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Milk'), findsOneWidget);
    expect(find.text('Bread'), findsNothing);
  });

  testWidgets('omits products that resolve to null', (tester) async {
    final products = _Products();
    when(() => products.getProductById(any())).thenAnswer((_) async => null);

    await pumpLocalized(
      tester,
      Scaffold(
        body: ReceiptDetailsSheet(
          record: record(store: 'Rema 1000', productIds: ['p1'], itemCount: 1),
          products: products,
        ),
      ),
    );
    await tester.pumpAndSettle();

    // No product names are listed when none resolve.
    expect(find.text('Milk'), findsNothing);
    expect(find.byType(ListView), findsNothing);
  });

  testWidgets('falls back to occurredAt when purchaseDate is null', (
    tester,
  ) async {
    final products = _Products();
    when(() => products.getProductById(any())).thenAnswer((_) async => null);

    await pumpLocalized(
      tester,
      Scaffold(
        body: ReceiptDetailsSheet(
          record: ReceiptRecord(
            id: 'receipt:test:abc',
            provider: 'test',
            externalId: 'abc',
            occurredAt: DateTime(2026, 6, 15),
            itemCount: 1,
            productIds: const [],
          ),
          products: products,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('June'), findsOneWidget);
  });
}
