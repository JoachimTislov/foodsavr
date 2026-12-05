import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/interfaces/i_product_repository.dart';
import 'package:foodsavr/models/inventory_command.dart';
import 'package:foodsavr/models/collection_model.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/services/open_food_facts_client.dart';
import 'package:foodsavr/services/product_service.dart';
import 'package:foodsavr/utils/shelf_life.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';
import 'package:foodsavr/interfaces/i_validator.dart';
import 'package:foodsavr/validation/validation_result.dart'; // Added ValidationResult import

class _MockShelfLifeService extends Mock implements ShelfLifeService {}

class _MockIValidatorProduct extends Mock implements IValidator<Product> {}

class _FakeProduct extends Fake implements Product {}

class _NotFoundOffClient extends Fake implements OpenFoodFactsClient {
  @override
  Future<OffLookup> lookup(
    String barcode, {
    String languageCode = 'nb',
  }) async => const OffNotFound();
}

class _FakeProductRepository implements IProductRepository {
  @override
  Future<void> revertImport(
    String userId,
    String importEventId,
    List<String> productIds, {
    void Function()? onRejected,
  }) => throw UnimplementedError();

  @override
  Future<void> updateStock(
    String userId,
    Product product,
    List<InventoryCommand> commands, {
    void Function()? onRejected,
  }) => throw UnimplementedError();

  final List<Product> _products;
  Product? updatedProduct;
  Product? addedProduct;

  _FakeProductRepository(this._products);

  @override
  Future<Product> add(Product entity) async {
    _products.add(entity);
    addedProduct = entity;
    return entity;
  }

  @override
  Future<void> deleteCollection(Collection source, {String? destinationId}) =>
      throw UnimplementedError();

  @override
  Future<void> delete(String id) async {
    _products.removeWhere((product) => product.id == id);
  }

  @override
  Future<Product?> get(String id) async {
    for (final product in _products) {
      if (product.id == id) return product;
    }
    return null;
  }

  @override
  Future<List<Product>> getGlobalProducts() async =>
      _products.where((product) => product.isGlobal).toList();

  @override
  Future<List<Product>> getPersonalProducts(String userId) async => _products
      .where(
        (product) =>
            product.userId == userId && product.registryType == 'personal',
      )
      .toList();

  @override
  Future<List<Product>> getProducts(String userId) async =>
      _products.where((product) => product.userId == userId).toList();

  @override
  Future<void> update(Product entity) async {
    updatedProduct = entity;
    final index = _products.indexWhere((product) => product.id == entity.id);
    if (index >= 0) _products[index] = entity;
  }
}

void main() {
  late _MockIValidatorProduct mockProductValidator;

  setUpAll(() {
    registerFallbackValue(_FakeProduct());
  });

  setUp(() {
    mockProductValidator = _MockIValidatorProduct();
    // Stub the validate method to return success by default
    when(
      () => mockProductValidator.validate(any()),
    ).thenReturn(ValidationResult.success());
  });

  group('ProductService barcode scan handling', () {
    test('a repeated scan estimates from confirmed product history', () async {
      final repository = _FakeProductRepository([
        Product(
          id: 'milk',
          name: 'Milk',
          description: '',
          userId: 'user-1',
          barcode: '7038010000065',
          expiries: [
            ExpiryEntry(
              quantity: 1,
              registeredAt: DateTime(2025, 1, 1),
              expirationDate: DateTime(2025, 1, 7),
            ),
          ],
        ),
      ]);
      final service = ProductService(
        repository,
        mockProductValidator,
        ShelfLifeService(),
        Logger(level: Level.off),
      );
      await service.addOrIncrementByBarcode(
        userId: 'user-1',
        barcode: '7038010000065',
      );
      final added = repository.updatedProduct!.expiries.last;
      final registered = added.registeredAt!;
      expect(
        added.expirationDate,
        DateTime(registered.year, registered.month, registered.day + 6),
      );
      expect(added.estimated, isTrue);
      expect(added.estimatedFromHistory, isTrue);
    });
    test('increments non-expiring quantity for existing barcode', () async {
      final repository = _FakeProductRepository([
        Product(
          id: '1',
          name: 'Milk',
          description: 'Dairy',
          userId: 'user-1',
          nonExpiringQuantity: 2,
          barcode: '1234567890',
        ),
      ]);
      final mockShelfLifeService = _MockShelfLifeService();
      when(
        () => mockShelfLifeService.estimateExpiration(any()),
      ).thenReturn(null);
      final service = ProductService(
        repository,
        mockProductValidator,
        mockShelfLifeService,
        Logger(level: Level.off),
      );

      final result = await service.addOrIncrementByBarcode(
        userId: 'user-1',
        barcode: '1234567890',
      );

      expect(result.matchedExisting, isTrue);
      expect(repository.updatedProduct, isNotNull);
      expect(repository.updatedProduct?.nonExpiringQuantity, 3);
      expect(repository.addedProduct, isNull);
    });

    test('creates product for unknown barcode', () async {
      final repository = _FakeProductRepository([]);
      final mockShelfLifeService = _MockShelfLifeService();
      when(
        () => mockShelfLifeService.estimateExpiration(any()),
      ).thenReturn(null);
      final service = ProductService(
        repository,
        mockProductValidator,
        mockShelfLifeService,
        Logger(level: Level.off),
        offClient: _NotFoundOffClient(),
      );

      final result = await service.addOrIncrementByBarcode(
        userId: 'user-1',
        barcode: '999001',
      );

      expect(result.matchedExisting, isFalse);
      expect(result.notFound, isTrue);
      expect(result.product.barcode, '0000000999001');
      expect(repository.addedProduct, isNull);
      expect(repository.updatedProduct, isNull);
    });

    test('throws ArgumentError for empty or whitespace barcode', () async {
      final repository = _FakeProductRepository([]);
      final mockShelfLifeService = _MockShelfLifeService();
      when(
        () => mockShelfLifeService.estimateExpiration(any()),
      ).thenReturn(null);
      final service = ProductService(
        repository,
        mockProductValidator,
        mockShelfLifeService,
        Logger(level: Level.off),
      );

      await expectLater(
        service.addOrIncrementByBarcode(userId: 'user-1', barcode: '   '),
        throwsA(
          isA<ArgumentError>().having(
            (e) => e.message,
            'message',
            'Barcode cannot be empty',
          ),
        ),
      );
    });
  });
}
