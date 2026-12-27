import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/domains/catalog/api.dart';
import 'package:foodsavr/domains/catalog/testing.dart';
import 'package:foodsavr/domains/inventory/api.dart';
import 'package:foodsavr/domains/inventory/testing.dart';
import 'package:foodsavr/domains/shopping_lists/api.dart';
import 'package:foodsavr/domains/shopping_lists/testing.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/models/collection_model.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/collection_service.dart';
import 'package:foodsavr/services/owned_stock.dart';
import 'package:foodsavr/utils/collection_types.dart';
import 'package:foodsavr/utils/user_error.dart';
import 'package:foodsavr/views/catalog_product_detail_view.dart';
import 'package:mocktail/mocktail.dart';

import '../support/localized_app.dart';

class _Auth extends Mock implements IAuthService {}

class _Collections extends Mock implements CollectionService {}

class _Errors extends Mock implements UserErrors {}

void main() {
  late FakeCatalogApi catalog;
  late FakeInventoryApi inventory;
  late FakeShoppingListsApi shopping;
  late _Auth auth;
  late _Collections collections;

  const milk = CatalogEntry(
    id: '7038010000843',
    ownerId: OwnerId('global'),
    name: 'TINE Lettmelk 1 l',
    barcode: '7038010000843',
    brand: 'TINE',
    category: 'dairy',
    defaultShelfLifeDays: 7,
    unit: 'l',
    source: 'openfoodfacts',
  );

  setUpAll(() {
    registerFallbackValue(CollectionType.shoppingList);
    return setUpLocalizedApp();
  });

  setUp(() async {
    await getIt.reset();
    catalog = FakeCatalogApi(globalEntries: [milk]);
    inventory = FakeInventoryApi();
    shopping = FakeShoppingListsApi();
    auth = _Auth();
    collections = _Collections();
    when(auth.getUserId).thenReturn('user');
    when(
      () => collections.getInventoriesByProductId(any(), any()),
    ).thenAnswer((_) async => []);
    when(
      () => collections.getCollectionsForUser(
        any(),
        type: CollectionType.shoppingList,
      ),
    ).thenAnswer(
      (_) async => [
        const Collection(
          id: 'shop',
          name: 'Shopping',
          productIds: [],
          userId: 'user',
          type: CollectionType.shoppingList,
        ),
      ],
    );
    getIt
      ..registerSingleton<CatalogApi>(catalog)
      ..registerSingleton<IAuthService>(auth)
      ..registerSingleton<InventoryApi>(inventory)
      ..registerSingleton<InventoryEntryApi>(inventory)
      ..registerSingleton<OwnedStock>(OwnedStock(inventory))
      ..registerSingleton<ShoppingListsApi>(shopping)
      ..registerSingleton<CollectionService>(collections)
      ..registerSingleton<UserErrors>(_Errors());
  });

  tearDown(getIt.reset);

  testWidgets('shows read-only facts and add actions when not owned', (
    tester,
  ) async {
    await pumpLocalized(tester, const CatalogProductDetailView(entry: milk));

    expect(find.text('TINE Lettmelk 1 l'), findsOneWidget);
    expect(find.text('7038010000843'), findsWidgets);
    expect(find.text('Add to inventory'), findsOneWidget);
    expect(find.text('Shopping list'), findsOneWidget);
    expect(find.textContaining('Not currently tracked'), findsOneWidget);
  });

  testWidgets('owned catalog product links back to household stock', (
    tester,
  ) async {
    await inventory.addEntry(
      const OwnerId('user'),
      product: milk.toSnapshot(),
      quantity: 2,
      operationId: const OperationId('own-milk'),
    );
    await pumpLocalized(tester, const CatalogProductDetailView(entry: milk));

    expect(find.textContaining('2 pc currently'), findsOneWidget);
    expect(find.textContaining('Open personal product'), findsOneWidget);
  });

  testWidgets('shopping list action writes a list entry', (tester) async {
    await pumpLocalized(tester, const CatalogProductDetailView(entry: milk));
    await tester.tap(find.text('Shopping list'));
    await tester.pumpAndSettle();

    final entries = await shopping.listEntries(const OwnerId('user'));
    expect(entries, hasLength(1));
    expect(entries.single.product.name, milk.name);
  });
}
