import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/domains/catalog/api.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/services/product_service.dart';
import 'package:foodsavr/validation/validators/product_model_validator.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';

import '../support/fake_product_repository.dart';

class _Auth extends Mock implements IAuthService {}

class _Catalog extends Mock implements CatalogApi {}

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

  group('getProductById owners-catalog fallback (#1216)', () {
    late _Auth auth;
    late _Catalog catalog;
    late ProductService fallbackService;

    setUp(() {
      registerFallbackValue(const OwnerId('fallback'));
      auth = _Auth();
      catalog = _Catalog();
      when(() => auth.getUserId()).thenReturn('user-1');
      fallbackService = ProductService(
        repository,
        ProductModelValidator(),
        Logger(level: Level.off),
        clock: Clock(() => now),
        catalog: catalog,
        auth: auth,
      );
    });

    test(
      'falls back to owners/{uid}/catalog when products/{id} is missing',
      () async {
        const entry = CatalogEntry(
          id: 'cat-1',
          ownerId: OwnerId('user-1'),
          name: 'Snyte papir',
          barcode: '1234567890123',
          category: 'pantry',
        );
        when(
          () => catalog.getPersonal(const OwnerId('user-1'), 'cat-1'),
        ).thenAnswer((_) async => entry);

        final product = await fallbackService.getProductById('cat-1');

        expect(product, isNotNull);
        expect(product!.id, 'cat-1');
        expect(product.name, 'Snyte papir');
        expect(product.userId, 'user-1');
        expect(product.barcode, '1234567890123');
        expect(product.registryType, 'personal');
      },
    );

    test('returns the shared products doc when it exists', () async {
      final product = await fallbackService.getProductById('p1');
      expect(product, isNotNull);
      expect(product!.id, 'p1');
      verifyNever(() => catalog.getPersonal(any(), any()));
    });

    test('returns null when neither location has the product', () async {
      when(
        () => catalog.getPersonal(any(), any()),
      ).thenAnswer((_) async => null);
      expect(await fallbackService.getProductById('missing'), isNull);
    });

    test('returns null without a catalog or a signed-in user', () async {
      final bare = ProductService(
        repository,
        ProductModelValidator(),
        Logger(level: Level.off),
        clock: Clock(() => now),
      );
      expect(await bare.getProductById('missing'), isNull);
    });
  });
}
