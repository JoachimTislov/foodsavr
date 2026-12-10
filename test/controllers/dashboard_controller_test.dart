import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:foodsavr/controllers/collection_preferences_controller.dart';
import 'package:foodsavr/controllers/dashboard_controller.dart';
import 'package:foodsavr/controllers/preferences_controller.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/models/collection_model.dart';
import 'package:foodsavr/models/dashboard_insights.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/models/receipt_record.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/contracts/product_snapshot.dart';
import 'package:foodsavr/domains/inventory/testing.dart';
import 'package:foodsavr/services/collection_service.dart';
import 'package:foodsavr/services/owned_stock.dart';
import 'package:foodsavr/services/product_service.dart';
import 'package:foodsavr/utils/collection_types.dart';
import 'package:foodsavr/models/user_preferences_model.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';

import '../helpers/fake_receipt_repository.dart';
import '../helpers/fake_waste_insight_generator.dart';
import '../helpers/in_memory_preferences_repository.dart';

class MockAuthService extends Mock implements IAuthService {}

class MockProductService extends Mock implements ProductService {}

class MockCollectionService extends Mock implements CollectionService {}

class MockUser extends Mock implements User {}

Product _productExpiringIn(String id, int days) {
  final now = DateTime.now();
  return Product(
    id: id,
    name: 'Product $id',
    description: '',
    userId: 'user_1',
    expiries: [
      ExpiryEntry(
        quantity: 1,
        expirationDate: DateTime(now.year, now.month, now.day + days),
      ),
    ],
  );
}

void main() {
  late MockAuthService mockAuthService;
  late MockProductService mockProductService;
  late MockCollectionService mockCollectionService;
  late StreamController<User?> authChanges;
  late PreferencesController preferenceStore;
  late CollectionPreferencesController preferences;
  late DashboardController controller;

  setUp(() {
    mockAuthService = MockAuthService();
    mockProductService = MockProductService();
    mockCollectionService = MockCollectionService();
    authChanges = StreamController<User?>.broadcast();
    when(
      () => mockProductService.getExpired(any()),
    ).thenAnswer((_) async => []);
    when(
      () => mockProductService.getProducts(any()),
    ).thenAnswer((_) async => []);
    when(
      () => mockAuthService.authStateChanges,
    ).thenAnswer((_) => authChanges.stream);
    preferenceStore = PreferencesController(
      mockAuthService,
      InMemoryPreferencesRepository(),
      Logger(level: Level.off),
    );
    preferences = CollectionPreferencesController(
      preferenceStore,
      mockCollectionService,
      Logger(level: Level.off),
    );
    controller = DashboardController(
      mockAuthService,
      mockProductService,
      mockCollectionService,
      preferences,
      FakeReceiptRepository(),
      FakeWasteInsightGenerator(),
      Logger(level: Level.off),
    );
  });

  tearDown(() async {
    controller.dispose();
    preferences.dispose();
    preferenceStore.dispose();
    await authChanges.close();
  });

  test('reads inventory stock and drops a local delete', () async {
    final inventory = FakeInventoryApi();
    await inventory.addEntry(
      const OwnerId('user_1'),
      product: const ProductSnapshot(
        productId: ProductId('milk'),
        name: 'Milk',
      ),
      quantity: 1,
      operationId: const OperationId('seed'),
      expiryDate: DateTime.now().add(const Duration(days: 1)),
    );
    final stock = OwnedStock(inventory);
    final dash = DashboardController(
      mockAuthService,
      mockProductService,
      mockCollectionService,
      preferences,
      FakeReceiptRepository(),
      FakeWasteInsightGenerator(),
      Logger(level: Level.off),
      stock: stock,
    );
    addTearDown(dash.dispose);
    when(() => mockAuthService.getUserId()).thenReturn('user_1');
    when(
      () => mockCollectionService.getCollectionsForUser('user_1'),
    ).thenAnswer((_) async => []);

    await dash.load();

    expect(dash.expiringSoon.map((product) => product.id), ['milk']);
    verifyNever(() => mockProductService.getProducts(any()));
    verifyNever(() => mockProductService.getExpired(any()));

    await stock.remove('user_1', 'milk');

    expect(dash.expiringSoon, isEmpty);
  });

  group('DashboardController', () {
    test(
      'keeps products with both expired and upcoming entries in both lists',
      () async {
        final mixed = _productExpiringIn('mixed', -1).copyWith(
          expiries: [
            ..._productExpiringIn('past', -1).expiries,
            ..._productExpiringIn('tomorrow', 1).expiries,
          ],
        );
        when(() => mockAuthService.getUserId()).thenReturn('user_1');
        when(
          () => mockProductService.getExpired('user_1'),
        ).thenAnswer((_) async => [_productExpiringIn('ten', -10), mixed]);
        when(
          () => mockProductService.getExpiringSoon(
            'user_1',
            expiringSoonDays: any(named: 'expiringSoonDays'),
          ),
        ).thenAnswer((_) async => [mixed, _productExpiringIn('three', 3)]);
        when(
          () => mockCollectionService.getCollectionsForUser('user_1'),
        ).thenAnswer((_) async => []);

        await controller.load();

        expect(controller.expired.map((p) => p.id), ['ten', 'mixed']);
        expect(controller.expiringSoon.map((p) => p.id), ['mixed', 'three']);
      },
    );

    test('initial state is empty', () {
      expect(controller.expiringSoon, isEmpty);
      expect(controller.inventories, isEmpty);
    });

    test('load clears state and notifies when user is null', () async {
      when(() => mockAuthService.getUserId()).thenReturn(null);
      var notified = false;
      controller.addListener(() => notified = true);
      await controller.load();
      expect(notified, true);
      expect(controller.expiringSoon, isEmpty);
      expect(controller.inventories, isEmpty);
      verifyNever(
        () => mockProductService.getExpiringSoon(
          any(),
          expiringSoonDays: any(named: 'expiringSoonDays'),
        ),
      );
    });

    test('load fetches with current user and notifies', () async {
      const userId = 'user_1';
      when(() => mockAuthService.getUserId()).thenReturn(userId);
      when(
        () => mockProductService.getExpiringSoon(userId, expiringSoonDays: 6),
      ).thenAnswer((_) async => []);
      when(
        () => mockCollectionService.getCollectionsForUser(userId),
      ).thenAnswer((_) async => []);

      var notified = false;
      controller.addListener(() => notified = true);
      await controller.load();
      expect(notified, true);
      verify(
        () => mockProductService.getExpiringSoon(userId, expiringSoonDays: 6),
      ).called(1);
      verify(
        () => mockCollectionService.getCollectionsForUser(userId),
      ).called(1);
    });

    test('load uses the current user on every refresh', () async {
      when(() => mockAuthService.getUserId()).thenReturn('user_1');
      when(
        () => mockProductService.getExpiringSoon('user_1', expiringSoonDays: 6),
      ).thenAnswer((_) async => []);
      when(
        () => mockCollectionService.getCollectionsForUser('user_1'),
      ).thenAnswer((_) async => []);
      await controller.load();

      when(() => mockAuthService.getUserId()).thenReturn('user_2');
      when(
        () => mockProductService.getExpiringSoon('user_2', expiringSoonDays: 6),
      ).thenAnswer((_) async => []);
      when(
        () => mockCollectionService.getCollectionsForUser('user_2'),
      ).thenAnswer((_) async => []);
      await controller.load();

      verify(
        () => mockProductService.getExpiringSoon('user_1', expiringSoonDays: 6),
      ).called(1);
      verify(
        () => mockProductService.getExpiringSoon('user_2', expiringSoonDays: 6),
      ).called(1);
    });

    test(
      'load discards results when a newer load or sign-out intervened',
      () async {
        final firstLoadProducts = Completer<List<Product>>();
        final firstLoadCollections = Completer<List<Collection>>();
        when(() => mockAuthService.getUserId()).thenReturn('user_1');
        when(
          () =>
              mockProductService.getExpiringSoon('user_1', expiringSoonDays: 6),
        ).thenAnswer((_) => firstLoadProducts.future);
        when(
          () => mockCollectionService.getCollectionsForUser('user_1'),
        ).thenAnswer((_) => firstLoadCollections.future);
        final firstLoad = controller.load();

        when(() => mockAuthService.getUserId()).thenReturn(null);
        await controller.load();
        expect(controller.expiringSoon, isEmpty);
        expect(controller.inventories, isEmpty);

        firstLoadProducts.complete(const []);
        firstLoadCollections.complete(const []);
        await firstLoad;

        expect(controller.expiringSoon, isEmpty);
        expect(controller.inventories, isEmpty);
      },
    );

    test('load uses the expiring-soon window from the preferences', () async {
      final user = MockUser();
      when(() => user.uid).thenReturn('user_1');
      when(() => mockAuthService.getUserId()).thenReturn('user_1');
      authChanges.add(user);
      await Future<void>.delayed(Duration.zero);
      await preferences.setExpiringSoonDays(10);
      when(
        () =>
            mockProductService.getExpiringSoon('user_1', expiringSoonDays: 10),
      ).thenAnswer((_) async => []);
      when(
        () => mockCollectionService.getCollectionsForUser('user_1'),
      ).thenAnswer((_) async => []);

      await controller.load();

      verify(
        () =>
            mockProductService.getExpiringSoon('user_1', expiringSoonDays: 10),
      ).called(1);
    });

    test(
      'reloads when the expiring-soon window changes after a load',
      () async {
        final user = MockUser();
        when(() => user.uid).thenReturn('user_1');
        when(() => mockAuthService.getUserId()).thenReturn('user_1');
        authChanges.add(user);
        await Future<void>.delayed(Duration.zero);
        when(
          () => mockProductService.getExpiringSoon(
            'user_1',
            expiringSoonDays: any(named: 'expiringSoonDays'),
          ),
        ).thenAnswer((_) async => []);
        when(
          () => mockCollectionService.getCollectionsForUser('user_1'),
        ).thenAnswer((_) async => []);
        await controller.load();

        await preferences.setExpiringSoonDays(3);
        await Future<void>.delayed(Duration.zero);

        verify(
          () =>
              mockProductService.getExpiringSoon('user_1', expiringSoonDays: 3),
        ).called(1);
      },
    );

    test('refresh reloads the preferences before the dashboard', () async {
      final user = MockUser();
      when(() => user.uid).thenReturn('user_1');
      when(() => mockAuthService.getUserId()).thenReturn('user_1');
      final repository = InMemoryPreferencesRepository();
      preferenceStore = PreferencesController(
        mockAuthService,
        repository,
        Logger(level: Level.off),
      );
      preferences = CollectionPreferencesController(
        preferenceStore,
        mockCollectionService,
        Logger(level: Level.off),
      );
      controller = DashboardController(
        mockAuthService,
        mockProductService,
        mockCollectionService,
        preferences,
        FakeReceiptRepository(),
        FakeWasteInsightGenerator(),
        Logger(level: Level.off),
      );
      await Future<void>.delayed(Duration.zero);
      // Another device changed the window in the backend.
      repository.remote['user_1'] = const UserPreferences(expiringSoonDays: 12);
      when(
        () => mockProductService.getExpiringSoon(
          'user_1',
          expiringSoonDays: any(named: 'expiringSoonDays'),
        ),
      ).thenAnswer((_) async => []);
      when(
        () => mockCollectionService.getCollectionsForUser('user_1'),
      ).thenAnswer((_) async => []);

      await controller.refresh();

      verify(
        () =>
            mockProductService.getExpiringSoon('user_1', expiringSoonDays: 12),
      ).called(1);
    });

    test(
      'does not load on a preference change before the first load',
      () async {
        final user = MockUser();
        when(() => user.uid).thenReturn('user_1');
        when(() => mockAuthService.getUserId()).thenReturn('user_1');
        authChanges.add(user);
        await Future<void>.delayed(Duration.zero);

        await preferences.setExpiringSoonDays(3);

        verifyNever(
          () => mockProductService.getExpiringSoon(
            any(),
            expiringSoonDays: any(named: 'expiringSoonDays'),
          ),
        );
      },
    );

    group('empty account', () {
      setUp(() {
        when(() => mockAuthService.getUserId()).thenReturn('user_1');
        when(
          () => mockProductService.getExpiringSoon(
            'user_1',
            expiringSoonDays: any(named: 'expiringSoonDays'),
          ),
        ).thenAnswer((_) async => []);
      });

      void stubCollections(List<Collection> collections) => when(
        () => mockCollectionService.getCollectionsForUser('user_1'),
      ).thenAnswer((_) async => collections);

      Collection collection(CollectionType type) => Collection(
        id: type.name,
        name: type.name,
        productIds: const [],
        userId: 'user_1',
        type: type,
      );

      test('is empty without collections and products', () async {
        stubCollections(const []);

        await controller.load();

        expect(controller.isEmptyAccount, isTrue);
        expect(controller.inventories, isEmpty);
      });

      test('is not empty with only a shopping list', () async {
        stubCollections([collection(CollectionType.shoppingList)]);

        await controller.load();

        expect(controller.isEmptyAccount, isFalse);
        expect(controller.inventories, isEmpty);
      });

      test('is not empty with only a product', () async {
        stubCollections(const []);
        when(
          () => mockProductService.getProducts('user_1'),
        ).thenAnswer((_) async => [_productExpiringIn('milk', 30)]);

        await controller.load();

        expect(controller.isEmptyAccount, isFalse);
      });

      test('splits inventories from shopping lists with counts', () async {
        final collections = [
          collection(CollectionType.inventory),
          collection(CollectionType.shoppingList),
        ];
        stubCollections(collections);
        when(
          () => mockCollectionService.resolveCounts('user_1', collections),
        ).thenAnswer((_) async => {'inventory': 2, 'shoppingList': 5});

        await controller.load();

        expect(controller.inventories.map((c) => c.id), ['inventory']);
        expect(controller.shoppingLists.map((c) => c.id), ['shoppingList']);
        expect(controller.productCounts, {'inventory': 2, 'shoppingList': 5});

        when(() => mockAuthService.getUserId()).thenReturn(null);
        await controller.load();
        expect(controller.shoppingLists, isEmpty);
        expect(controller.productCounts, isEmpty);
      });

      test('loads without counts when they cannot be resolved', () async {
        final collections = [collection(CollectionType.shoppingList)];
        stubCollections(collections);
        when(
          () => mockCollectionService.resolveCounts('user_1', collections),
        ).thenThrow(StateError('offline'));

        await controller.load();

        expect(controller.shoppingLists, hasLength(1));
        expect(controller.productCounts, isEmpty);
      });

      test('follows the last inventory being deleted and sign-out', () async {
        stubCollections([collection(CollectionType.inventory)]);
        await controller.load();
        expect(controller.inventories, hasLength(1));
        expect(controller.isEmptyAccount, isFalse);

        stubCollections(const []);
        await controller.load();
        expect(controller.inventories, isEmpty);
        expect(controller.isEmptyAccount, isTrue);

        when(() => mockAuthService.getUserId()).thenReturn(null);
        await controller.load();
        expect(controller.isEmptyAccount, isFalse);
      });
    });

    group('insights', () {
      Collection shoppingList(
        String id, {
        List<String> productIds = const [],
      }) => Collection(
        id: id,
        name: id,
        productIds: productIds,
        userId: 'user_1',
        type: CollectionType.shoppingList,
      );

      ReceiptRecord receipt(String id, int items, int daysAgo) => ReceiptRecord(
        id: id,
        provider: null,
        externalId: id,
        occurredAt: DateTime.now().subtract(Duration(days: daysAgo)),
        itemCount: items,
        productIds: const [],
      );

      Future<void> loadWith({
        List<Product> products = const [],
        List<Product> expired = const [],
        List<Product> expiringSoon = const [],
        List<Collection> collections = const [],
        Map<String, int> counts = const {},
        FakeReceiptRepository? receipts,
      }) async {
        controller.dispose();
        controller = DashboardController(
          mockAuthService,
          mockProductService,
          mockCollectionService,
          preferences,
          receipts ?? FakeReceiptRepository(),
          FakeWasteInsightGenerator(),
          Logger(level: Level.off),
        );
        when(() => mockAuthService.getUserId()).thenReturn('user_1');
        when(
          () => mockProductService.getProducts('user_1'),
        ).thenAnswer((_) async => products);
        when(
          () => mockProductService.getExpired('user_1'),
        ).thenAnswer((_) async => expired);
        when(
          () => mockProductService.getExpiringSoon(
            'user_1',
            expiringSoonDays: any(named: 'expiringSoonDays'),
          ),
        ).thenAnswer((_) async => expiringSoon);
        when(
          () => mockCollectionService.getCollectionsForUser('user_1'),
        ).thenAnswer((_) async => collections);
        when(
          () => mockCollectionService.resolveCounts('user_1', collections),
        ).thenAnswer((_) async => counts);
        await controller.load();
      }

      test('an empty account offers every enriching action', () async {
        await loadWith();

        final insights = controller.insights;
        expect(insights.productCount, 0);
        expect(insights.hasExpiries, isFalse);
        expect(insights.emptyActions, DashboardAction.values.toSet());
      });

      test('counts products, expiries, shopping items and receipts', () async {
        final soon = _productExpiringIn('soon', 2);
        final old = _productExpiringIn('old', -4);
        final lists = [shoppingList('a'), shoppingList('b')];
        await loadWith(
          products: [soon, old, _productExpiringIn('later', 40)],
          expired: [old],
          expiringSoon: [soon],
          collections: lists,
          counts: {'a': 3, 'b': 4},
          receipts: FakeReceiptRepository(
            records: [
              receipt('r1', 5, 2),
              receipt('r2', 7, 29),
              receipt('r3', 9, 60),
            ],
          ),
        );

        final insights = controller.insights;
        expect(insights.productCount, 3);
        expect(insights.expiringSoonCount, 1);
        expect(insights.expiredCount, 1);
        expect(insights.hasExpiries, isTrue);
        expect(insights.shoppingListCount, 2);
        expect(insights.shoppingListItemCount, 7);
        expect(insights.receiptCount, 3);
        expect(insights.recentReceiptItemCount, 12);
        expect(insights.emptyActions, isEmpty);
      });

      test('falls back to the list contents without resolved counts', () async {
        final lists = [
          shoppingList('a', productIds: ['x', 'y']),
        ];
        await loadWith(collections: lists);

        expect(controller.insights.shoppingListItemCount, 2);
      });

      test('products without expiries still offer to add an expiry', () async {
        await loadWith(
          products: const [
            Product(id: 'p', name: 'Rice', description: '', userId: 'user_1'),
          ],
        );

        expect(controller.insights.productCount, 1);
        expect(controller.insights.emptyActions, {
          DashboardAction.addExpiry,
          DashboardAction.scanReceipt,
          DashboardAction.createShoppingList,
        });
      });

      test(
        'a failing receipt store only empties the receipt insight',
        () async {
          await loadWith(
            products: [_productExpiringIn('milk', 3)],
            receipts: FakeReceiptRepository(failing: true),
          );

          expect(controller.insights.productCount, 1);
          expect(controller.insights.receiptCount, 0);
        },
      );

      test('sign-out clears the insights', () async {
        await loadWith(products: [_productExpiringIn('milk', 3)]);
        when(() => mockAuthService.getUserId()).thenReturn(null);

        await controller.load();

        expect(controller.insights.productCount, 0);
      });
    });
  });
}
