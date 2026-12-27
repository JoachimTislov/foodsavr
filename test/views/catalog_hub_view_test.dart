import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/domains/catalog/api.dart';
import 'package:foodsavr/domains/catalog/testing.dart';
import 'package:foodsavr/domains/inventory/api.dart';
import 'package:foodsavr/domains/inventory/testing.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/views/catalog_hub_view.dart';
import 'package:mocktail/mocktail.dart';

import '../support/localized_app.dart';

class _Auth extends Mock implements IAuthService {}

void main() {
  late FakeCatalogApi catalog;
  late FakeInventoryApi inventory;
  late _Auth auth;

  const milk = CatalogEntry(
    id: '7038010000843',
    ownerId: OwnerId('global'),
    name: 'TINE Lettmelk 1 l',
    barcode: '7038010000843',
    brand: 'TINE',
    category: 'dairy',
  );
  const oats = CatalogEntry(
    id: '7394376616013',
    ownerId: OwnerId('global'),
    name: 'Oatly Havredrikk 1 l',
    barcode: '7394376616013',
    brand: 'Oatly',
    category: 'pantry',
  );

  setUpAll(setUpLocalizedApp);

  setUp(() async {
    await getIt.reset();
    catalog = FakeCatalogApi(globalEntries: [milk, oats]);
    inventory = FakeInventoryApi();
    auth = _Auth();
    when(auth.getUserId).thenReturn('user');
    getIt
      ..registerSingleton<CatalogApi>(catalog)
      ..registerSingleton<IAuthService>(auth)
      ..registerSingleton<InventoryEntryApi>(inventory);
  });

  tearDown(getIt.reset);

  testWidgets('lists shared products and household ownership', (tester) async {
    await inventory.addEntry(
      const OwnerId('user'),
      product: milk.toSnapshot(),
      quantity: 2,
      operationId: const OperationId('own-milk'),
    );
    await pumpLocalized(
      tester,
      CatalogHubView(catalog: catalog, entries: inventory),
    );

    expect(find.text('TINE Lettmelk 1 l'), findsOneWidget);
    expect(find.text('Oatly Havredrikk 1 l'), findsOneWidget);
    expect(find.text('In inventory'), findsOneWidget);
  });

  testWidgets('empty search offers a personal item', (tester) async {
    await pumpLocalized(
      tester,
      CatalogHubView(catalog: catalog, entries: inventory),
    );

    await tester.enterText(find.byType(TextField), '7038019999999');
    await tester.pumpAndSettle();

    expect(find.text('No matching product'), findsOneWidget);
    expect(find.text('Create personal item'), findsOneWidget);
  });
}
