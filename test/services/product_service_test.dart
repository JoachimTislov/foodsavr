import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/services/product_service.dart';
import 'package:foodsavr/utils/shelf_life.dart';
import 'package:foodsavr/validation/validators/product_model_validator.dart';
import 'package:logger/logger.dart';

import '../support/fake_product_repository.dart';

void main() {
  const milk = Product(
    id: 'p1',
    name: 'Milk',
    description: '',
    userId: 'user-1',
    barcode: '0000000999001',
  );

  late DateTime now;
  late FakeProductRepository repository;
  late ProductService service;

  setUp(() {
    now = DateTime(2026, 3, 10, 12);
    repository = FakeProductRepository([milk]);
    service = ProductService(
      repository,
      ProductModelValidator(),
      ShelfLifeService(),
      Logger(level: Level.off),
      clock: Clock(() => now),
    );
  });

  test('the product cache expires by the injected clock', () async {
    await service.getProducts('user-1');
    repository.products.add(milk.copyWith(id: 'p2'));

    now = now.add(const Duration(minutes: 1, seconds: 59));
    expect(await service.getProducts('user-1'), hasLength(1));

    now = now.add(const Duration(seconds: 1));
    expect(await service.getProducts('user-1'), hasLength(2));
  });

  test('a scanned expiry is registered at the injected time', () async {
    final expiry = DateTime(2026, 3, 20);
    final result = await service.addOrIncrementByBarcode(
      userId: 'user-1',
      barcode: '999001',
      confirmedExpiry: expiry,
    );

    expect(result.product.expiries.single.registeredAt, now);
  });
}
