import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/domains/inventory/api.dart';
import 'package:foodsavr/domains/catalog/testing.dart';
import 'package:foodsavr/domains/inventory/testing.dart';
import 'package:foodsavr/models/collection_model.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/models/shopping_text_item.dart';
import 'package:foodsavr/services/bought_items_service.dart';
import 'package:foodsavr/services/collection_service.dart';
import 'package:foodsavr/services/product_service.dart';
import 'package:foodsavr/utils/collection_types.dart';
import 'package:foodsavr/utils/shelf_life.dart';
import 'package:foodsavr/validation/validators/product_model_validator.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';

import '../helpers/feature_modules.dart';
import '../helpers/in_memory_preferences_repository.dart';
import '../support/fake_product_repository.dart';

class _Collections extends Mock implements CollectionService {}

void main() {
  const milk = Product(
    id: 'milk',
    name: 'Milk',
    description: '',
    userId: 'user',
    category: 'dairy',
  );
  const list = Collection(
    id: 'list',
    name: 'Weekend',
    userId: 'user',
    type: CollectionType.shoppingList,
    productIds: ['milk'],
    textItems: {'text_1': ShoppingTextItem(name: 'Milk', quantity: 2)},
  );
  const textRow = Product(
    id: 'text_1',
    name: 'Milk',
    description: '',
    userId: 'user',
  );

  late FakeProductRepository repository;
  late FakeInventoryApi inventory;
  late _Collections collections;
  late BoughtItemsService service;
  void Function()? reject;
  Object? failure;

  setUp(() async {
    repository = FakeProductRepository([milk]);
    inventory = FakeInventoryApi();
    await inventory.addEntry(
      const OwnerId('user'),
      product: milk.snapshot,
      quantity: 3,
      operationId: const OperationId('open'),
    );
    collections = _Collections();
    reject = null;
    failure = null;
    Future<void> answer(Invocation invocation) async {
      if (failure != null) throw failure!;
      reject = invocation.namedArguments[#onRejected] as void Function()?;
    }

    when(
      () => collections.moveProduct(
        any(),
        any(),
        any(),
        onRejected: any(named: 'onRejected'),
      ),
    ).thenAnswer(answer);
    when(
      () => collections.stockTextItem(
        any(),
        any(),
        any(),
        any(),
        onRejected: any(named: 'onRejected'),
      ),
    ).thenAnswer(answer);
    service = BoughtItemsService(
      collections,
      ProductService(
        repository,
        ProductModelValidator(),
        Logger(level: Level.off),
      ),
      ShelfLifeService(),
      entries: inventory,
    );
  });

  Future<void> move(Product item, {void Function()? onRejected}) =>
      service.moveToInventory(
        list: list,
        inventoryId: 'inventory',
        item: item,
        onRejected: onRejected,
      );

  test('undated quantity gets the estimated date', () async {
    // Dairy category alias `en:milks` is 10 days in the core shelf-life table.
    final today = DateTime.now();

    await move(milk);

    expect(
      repository.products.single.toJson().containsKey('expiries'),
      isFalse,
    );
    final dated = (await inventory.listEntries(const OwnerId('user'))).single;
    expect(dated.quantity, 3);
    expect(dated.estimated, isTrue);
    expect(
      dated.expiryDate,
      utcCalendarDay(today.add(const Duration(days: 10))),
    );
  });

  test('undated quantity stays undated while expiry tracking is off', () async {
    final preferences = signedInPreferences(InMemoryPreferencesRepository());
    addTearDown(preferences.dispose);
    final modules = bundledResolver(
      preferences,
      off: {'module_expiry_tracking'},
    );
    addTearDown(modules.dispose);
    service = BoughtItemsService(
      collections,
      ProductService(
        repository,
        ProductModelValidator(),
        Logger(level: Level.off),
      ),
      ShelfLifeService(),
      entries: inventory,
      modules: modules,
    );

    await move(milk);

    final dated = (await inventory.listEntries(const OwnerId('user'))).single;
    expect(dated.quantity, 3);
    expect(dated.expiryDate, isNull);
    expect(dated.estimated, isFalse);
  });

  test(
    'move to inventory writes nothing while shopping lists are off',
    () async {
      final preferences = signedInPreferences(InMemoryPreferencesRepository());
      addTearDown(preferences.dispose);
      final modules = bundledResolver(
        preferences,
        off: {'module_shopping_lists'},
      );
      addTearDown(modules.dispose);
      service = BoughtItemsService(
        collections,
        ProductService(
          repository,
          ProductModelValidator(),
          Logger(level: Level.off),
        ),
        ShelfLifeService(),
        entries: inventory,
        modules: modules,
      );

      await move(milk);

      verifyNever(
        () => collections.moveProduct(
          any(),
          any(),
          any(),
          onRejected: any(named: 'onRejected'),
        ),
      );
      expect(
        (await inventory.listEntries(const OwnerId('user'))).single.quantity,
        3,
      );
    },
  );

  test('a free-text item stays undated while expiry tracking is off', () async {
    final preferences = signedInPreferences(InMemoryPreferencesRepository());
    addTearDown(preferences.dispose);
    final modules = bundledResolver(
      preferences,
      off: {'module_expiry_tracking'},
    );
    addTearDown(modules.dispose);
    service = BoughtItemsService(
      collections,
      ProductService(
        repository,
        ProductModelValidator(),
        Logger(level: Level.off),
      ),
      ShelfLifeService(),
      entries: inventory,
      modules: modules,
    );

    await move(textRow);

    final created = repository.added.single;
    final placed = (await inventory.listEntries(
      const OwnerId('user'),
    )).singleWhere((entry) => entry.product.productId.value == created.id);
    expect(placed.quantity, 2);
    expect(placed.expiryDate, isNull);
  });

  test('a free-text item becomes a dated product', () async {
    await move(textRow);

    final created = repository.added.single;
    expect(created.name, 'Milk');
    expect(created.toJson().containsKey('expiries'), isFalse);
    final placed = (await inventory.listEntries(
      const OwnerId('user'),
    )).singleWhere((entry) => entry.product.productId.value == created.id);
    expect(placed.quantity, 2);
  });

  test('a failed move restores the product', () async {
    failure = StateError('denied');

    await expectLater(move(milk), throwsStateError);

    expect(repository.products.single, milk);
  });

  test('a failed free-text move leaves no stray product', () async {
    failure = StateError('denied');

    await expectLater(move(textRow), throwsStateError);

    expect(repository.products, [milk]);
  });

  for (final item in [milk, textRow]) {
    test('a later rejection of ${item.id} is undone and reported', () async {
      var reported = false;
      await move(item, onRejected: () => reported = true);

      reject!();
      await pumpEventQueue();

      expect(repository.products, [milk]);
      expect(reported, isTrue);
    });
  }

  group('with CatalogApi registered (#797)', () {
    late FakeCatalogApi catalog;
    late BoughtItemsService catalogService;

    setUp(() {
      catalog = FakeCatalogApi();
      catalogService = BoughtItemsService(
        collections,
        ProductService(
          repository,
          ProductModelValidator(),
          Logger(level: Level.off),
        ),
        ShelfLifeService(),
        entries: inventory,
        catalog: catalog,
      );
    });

    test(
      'free-text move creates personal CatalogEntry + InventoryEntry with locationId and zero legacy products writes',
      () async {
        await catalogService.moveToInventory(
          list: list,
          inventoryId: 'inventory',
          item: textRow,
        );

        expect(repository.added, isEmpty);
        final personal = await catalog.listPersonal(const OwnerId('user'));
        expect(personal, hasLength(1));
        expect(personal.single.name, 'Milk');

        final placed = (await inventory.listEntries(const OwnerId('user')))
            .singleWhere(
              (entry) => entry.product.productId.value == personal.single.id,
            );
        expect(placed.quantity, 2);
        expect(placed.locationId, 'inventory');
        expect(placed.estimated, isTrue);
      },
    );

    test(
      'failed free-text move rolls back personal CatalogEntry and InventoryEntry',
      () async {
        failure = StateError('denied');

        await expectLater(
          catalogService.moveToInventory(
            list: list,
            inventoryId: 'inventory',
            item: textRow,
          ),
          throwsStateError,
        );

        expect(repository.added, isEmpty);
        expect(await catalog.listPersonal(const OwnerId('user')), isEmpty);
        final entries = await inventory.listEntries(const OwnerId('user'));
        expect(entries, hasLength(1));
        expect(entries.single.product.productId.value, 'milk');
      },
    );

    test(
      'rejected free-text move rolls back personal CatalogEntry and InventoryEntry',
      () async {
        var reported = false;
        await catalogService.moveToInventory(
          list: list,
          inventoryId: 'inventory',
          item: textRow,
          onRejected: () => reported = true,
        );

        reject!();
        await pumpEventQueue();

        expect(reported, isTrue);
        expect(await catalog.listPersonal(const OwnerId('user')), isEmpty);
        final entries = await inventory.listEntries(const OwnerId('user'));
        expect(entries, hasLength(1));
        expect(entries.single.product.productId.value, 'milk');
      },
    );
  });
}
