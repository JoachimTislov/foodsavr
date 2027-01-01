import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/contracts/product_snapshot.dart';
import 'package:foodsavr/controllers/personal_products_controller.dart';
import 'package:foodsavr/domains/catalog/api.dart';
import 'package:foodsavr/domains/catalog/testing.dart';
import 'package:foodsavr/domains/inventory/api.dart';
import 'package:foodsavr/domains/inventory/testing.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/services/owned_stock.dart';
import 'package:foodsavr/services/product_service.dart';
import 'package:foodsavr/validation/validators/product_model_validator.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';

import '../support/fake_product_repository.dart';

class _Auth extends Mock implements IAuthService {}

void main() {
  late FakeCatalogApi catalog;
  late FakeInventoryApi inventory;
  late FakeProductRepository repository;
  late PersonalProductsController controller;

  const owner = OwnerId('user');

  setUp(() {
    catalog = FakeCatalogApi();
    inventory = FakeInventoryApi();
    repository = FakeProductRepository();
    final auth = _Auth();
    when(auth.getUserId).thenReturn('user');
    controller = PersonalProductsController(
      catalog: catalog,
      stock: OwnedStock(inventory),
      auth: auth,
      productService: ProductService(
        repository,
        ProductModelValidator(),
        Logger(level: Level.off),
        inventory: inventory,
        entries: inventory,
      ),
    );
    catalog.personal['user'] = {
      'p-milk': const CatalogEntry(
        id: 'p-milk',
        ownerId: owner,
        name: 'Milk',
        barcode: '111',
        category: 'dairy',
      ),
      'p-oats': const CatalogEntry(
        id: 'p-oats',
        ownerId: owner,
        name: 'Oats',
        category: 'pantry',
      ),
    };
  });

  tearDown(() => controller.dispose());

  test(
    'load lists every owned base product, including zero-stock ones',
    () async {
      await inventory.restoreEntry(
        InventoryEntry(
          id: InventoryEntryId('e-1'),
          ownerId: owner,
          product: const ProductSnapshot(
            productId: ProductId('p-milk'),
            name: 'Milk',
            barcode: '111',
            category: 'dairy',
          ),
          quantity: 3,
        ),
      );

      await controller.load();

      expect(
        controller.rows.map((r) => r.id),
        containsAll(['p-milk', 'p-oats']),
      );
      final milk = controller.rows.firstWhere((r) => r.id == 'p-milk');
      final oats = controller.rows.firstWhere((r) => r.id == 'p-oats');
      expect(milk.stockUnits, 3);
      expect(oats.stockUnits, 0);
      // Base-product rows never carry an expiry date.
      expect(controller.stockedFor(oats).expiries, isEmpty);
    },
  );

  test('search and category narrow rows without any expiry status', () async {
    await controller.load();

    controller.searchFor('oats');
    expect(controller.filtered.map((r) => r.id), ['p-oats']);

    controller.searchFor('');
    controller.setCategory('dairy');
    expect(controller.filtered.map((r) => r.id), ['p-milk']);
  });

  test('deleteRow writes only base-product records, never inventory', () async {
    await inventory.restoreEntry(
      InventoryEntry(
        id: InventoryEntryId('e-1'),
        ownerId: owner,
        product: const ProductSnapshot(
          productId: ProductId('p-milk'),
          name: 'Milk',
        ),
        quantity: 3,
      ),
    );
    await controller.load();

    await controller.deleteRow(
      controller.rows.firstWhere((r) => r.id == 'p-milk'),
    );

    expect(catalog.deleted, [(owner, 'p-milk')]);
    expect(controller.rows.map((r) => r.id), isNot(contains('p-milk')));
    // The stock instance is instance lifecycle and stays put.
    expect(await inventory.listEntries(owner), hasLength(1));
  });
}
