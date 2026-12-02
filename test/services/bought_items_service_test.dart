import 'package:flutter_test/flutter_test.dart';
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

import '../support/fake_product_repository.dart';

class _Collections extends Mock implements CollectionService {}

void main() {
  const milk = Product(
    id: 'milk',
    name: 'Milk',
    description: '',
    userId: 'user',
    category: 'dairy',
    nonExpiringQuantity: 3,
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
  late _Collections collections;
  late BoughtItemsService service;
  void Function()? reject;
  Object? failure;

  setUp(() {
    repository = FakeProductRepository([milk]);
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
        ShelfLifeService(),
        Logger(level: Level.off),
      ),
      ShelfLifeService(),
    );
  });

  Future<void> move(Product item, {void Function()? onRejected}) =>
      service.moveToInventory(
        list: list,
        inventoryId: 'inventory',
        item: item,
        onRejected: onRejected,
      );

  int daysAhead(DateTime date) => date.difference(DateTime.now()).inHours ~/ 24;

  test('undated quantity gets the estimated date', () async {
    final expected = ShelfLifeService().estimateExpiration(milk)!;

    await move(milk);

    final stored = repository.products.single;
    expect(stored.nonExpiringQuantity, 0);
    expect(stored.expiries.single.quantity, 3);
    expect(
      daysAhead(stored.expiries.single.expirationDate),
      daysAhead(expected),
    );
  });

  test('a free-text item becomes a dated product', () async {
    await move(textRow);

    final created = repository.added.single;
    expect(created.name, 'Milk');
    expect(created.expiries.single.quantity, 2);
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
}
