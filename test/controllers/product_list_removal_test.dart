import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/contracts/product_snapshot.dart';
import 'package:foodsavr/controllers/product_list_controller.dart';
import 'package:foodsavr/domains/inventory/testing.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/services/collection_service.dart';
import 'package:foodsavr/services/owned_stock.dart';
import 'package:foodsavr/services/product_service.dart';
import 'package:mocktail/mocktail.dart';

class _Auth extends Mock implements IAuthService {}

class _Products extends Mock implements ProductService {}

class _Collections extends Mock implements CollectionService {}

void main() {
  test('a local delete drops the product without another load', () async {
    final inventory = FakeInventoryApi();
    await inventory.addEntry(
      const OwnerId('user'),
      product: const ProductSnapshot(
        productId: ProductId('milk'),
        name: 'Milk',
      ),
      quantity: 1,
      operationId: const OperationId('seed'),
    );
    final stock = OwnedStock(inventory);
    final auth = _Auth();
    when(auth.getUserId).thenReturn('user');
    final collections = _Collections();
    when(
      () => collections.getCollectionsForUser('user'),
    ).thenAnswer((_) async => []);
    final controller = ProductListController(
      productService: _Products(),
      stock: stock,
      collectionService: collections,
      authService: auth,
    );
    await controller.load();
    expect(controller.products.map((product) => product.id), ['milk']);

    await stock.remove('user', 'milk');

    expect(controller.products, isEmpty);
    controller.dispose();
  });
}
