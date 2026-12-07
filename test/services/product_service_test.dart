import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/services/open_food_facts_client.dart';
import 'package:foodsavr/services/product_service.dart';
import 'package:foodsavr/utils/shelf_life.dart';
import 'package:foodsavr/validation/validators/product_model_validator.dart';
import 'package:logger/logger.dart';

import '../support/fake_product_repository.dart';

class _StubOffClient extends OpenFoodFactsClient {
  final OffLookup result;

  _StubOffClient(this.result) : super(Logger(level: Level.off));

  @override
  Future<OffLookup> lookup(
    String barcode, {
    String languageCode = 'nb',
  }) async => result;
}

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
    final expiry = DateTime(2020, 3, 20);
    final result = await service.addOrIncrementByBarcode(
      userId: 'user-1',
      barcode: '999001',
      confirmedExpiry: expiry,
    );

    expect(result.product.expiries.single.registeredAt, now);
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

  test(
    'addOrIncrementByBarcode estimates existing product expiry from the injected clock',
    () async {
      final result = await service.addOrIncrementByBarcode(
        userId: 'user-1',
        barcode: '999001',
      );

      expect(result.matchedExisting, isTrue);
      expect(result.estimatedExpiryDays, 10);
      expect(
        result.product.expiries.single.expirationDate,
        now.add(const Duration(days: 10)),
      );
      expect(result.product.expiries.single.registeredAt, now);
    },
  );

  test(
    'addOrIncrementByBarcode estimates new OFF product expiry from the injected clock',
    () async {
      final serviceWithOff = ProductService(
        repository,
        ProductModelValidator(),
        ShelfLifeService(),
        Logger(level: Level.off),
        offClient: _StubOffClient(
          const OffFound(
            OffProductData(
              name: 'Oat Milk',
              barcode: '0000000999002',
              tags: ['en:milks'],
            ),
          ),
        ),
        clock: Clock(() => now),
      );

      final result = await serviceWithOff.addOrIncrementByBarcode(
        userId: 'user-1',
        barcode: '999002',
      );

      expect(result.matchedExisting, isFalse);
      expect(result.estimatedExpiryDays, 10);
      expect(
        result.product.expiries.single.expirationDate,
        now.add(const Duration(days: 10)),
      );
      expect(result.product.expiries.single.registeredAt, now);
    },
  );
}
