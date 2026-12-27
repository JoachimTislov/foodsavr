import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/domain_event.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/contracts/stock_line.dart';
import 'package:foodsavr/domains/catalog/api.dart';
import 'package:foodsavr/domains/history/api.dart';
import 'package:foodsavr/domains/history/testing.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/collection_service.dart';
import 'package:foodsavr/services/owned_stock.dart';
import 'package:foodsavr/views/product_detail_view.dart';
import 'package:mocktail/mocktail.dart';

import '../support/add_product_harness.dart';
import '../support/localized_app.dart';

void main() {
  late AddProductHarness harness;

  setUpAll(setUpLocalizedApp);

  setUp(() async {
    harness = AddProductHarness();
    await harness.register();
    when(
      () => getIt<CollectionService>().getInventoriesByProductId(any(), any()),
    ).thenAnswer((_) async => []);
  });

  tearDown(getIt.reset);

  testWidgets('shows household batches, history, and a GTIN catalog link', (
    tester,
  ) async {
    harness.useTallWindow(tester);
    const catalogProduct = Product(
      id: 'milk',
      name: 'Milk',
      description: '',
      userId: 'user',
      barcode: '7038010000843',
    );
    harness.repository.products.add(catalogProduct);
    harness.catalog.globalEntries.add(
      const CatalogEntry(
        id: '7038010000843',
        ownerId: OwnerId('global'),
        name: 'Milk',
        barcode: '7038010000843',
        brand: 'TINE',
      ),
    );
    await harness.inventory.addEntry(
      const OwnerId('user'),
      product: catalogProduct.snapshot,
      quantity: 1,
      operationId: const OperationId('batch-1'),
      expiryDate: DateTime.utc(2030, 1, 1),
    );
    final history = FakeHistoryApi();
    await history.record(
      StockAdded(
        eventId: 'evt-1',
        ownerId: const OwnerId('user'),
        occurredAt: DateTime.utc(2026, 12, 1),
        operationId: const OperationId('batch-1'),
        lines: [StockLine(product: catalogProduct.snapshot, quantity: 1)],
      ),
    );
    getIt.registerSingleton<HistoryApi>(history);

    final product = (await getIt<OwnedStock>().list(
      'user',
      forceRefresh: true,
    )).single;
    await pumpLocalized(tester, ProductDetailView(product: product));

    expect(find.text('Stock & expiry batches'), findsOneWidget);
    expect(find.textContaining('Batch 1'), findsOneWidget);
    expect(find.text('History'), findsOneWidget);
    expect(find.text('Open in catalog'), findsOneWidget);
  });
}
