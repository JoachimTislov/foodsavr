import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/services/product_service.dart';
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
    tags: ['en:milks'],
  );

  late DateTime now;
  late FakeProductRepository repository;
  late ProductService service;

  setUp(() {
    now = DateTime(2020, 3, 10, 12);
    repository = FakeProductRepository([milk]);
    service = ProductService(
      repository,
      ProductModelValidator(),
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

  test(
    'getExpired and getExpiringSoon classify dates by the injected clock',
    () async {
      repository.products
        ..clear()
        ..addAll([
          milk.copyWith(
            id: 'expired',
            expiries: [
              ExpiryEntry(quantity: 1, expirationDate: DateTime(2020, 3, 9)),
            ],
          ),
          milk.copyWith(
            id: 'today',
            expiries: [
              ExpiryEntry(quantity: 1, expirationDate: DateTime(2020, 3, 10)),
            ],
          ),
          milk.copyWith(
            id: 'soon',
            expiries: [
              ExpiryEntry(quantity: 1, expirationDate: DateTime(2020, 3, 13)),
            ],
          ),
          milk.copyWith(
            id: 'later',
            expiries: [
              ExpiryEntry(quantity: 1, expirationDate: DateTime(2020, 3, 25)),
            ],
          ),
        ]);

      final expired = await service.getExpired('user-1');
      final upcoming = await service.getExpiringSoon(
        'user-1',
        expiringSoonDays: 5,
      );

      expect(expired.map((p) => p.id), ['expired']);
      expect(upcoming.map((p) => p.id), ['today', 'soon']);
    },
  );
}
