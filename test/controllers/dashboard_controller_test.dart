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
import 'package:foodsavr/models/stocked_product.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/contracts/product_snapshot.dart';
import 'package:foodsavr/domains/inventory/testing.dart';
import 'package:foodsavr/services/collection_service.dart';
import 'package:foodsavr/services/owned_stock.dart';
import 'package:foodsavr/utils/collection_types.dart';
import 'package:foodsavr/models/user_preferences_model.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';

import '../helpers/fake_receipt_repository.dart';
import '../helpers/fake_waste_insight_generator.dart';
import '../helpers/in_memory_preferences_repository.dart';

class MockAuthService extends Mock implements IAuthService {}

class MockCollectionService extends Mock implements CollectionService {}

class MockUser extends Mock implements User {}

class _SpyOwnedStock extends OwnedStock {
  _SpyOwnedStock(super.entries);

  final List<String?> requestedUsers = [];
  Future<List<StockedProduct>> Function(String? userId, bool forceRefresh)?
  onList;

  @override
  Future<List<StockedProduct>> list(
    String? userId, {
    bool forceRefresh = false,
  }) {
    requestedUsers.add(userId);
    final custom = onList;
    if (custom != null) return custom(userId, forceRefresh);
    return super.list(userId, forceRefresh: forceRefresh);
  }
}

Product _product(String id) =>
    Product(id: id, name: 'Product $id', description: '', userId: 'user_1');

Future<OwnedStock> _stocked(Map<String, int> daysById) async {
  final inventory = FakeInventoryApi();
  for (final entry in daysById.entries) {
    await inventory.addEntry(
      const OwnerId('user_1'),
      product: ProductSnapshot(
        productId: ProductId(entry.key),
        name: 'Product ${entry.key}',
      ),
      quantity: 1,
      operationId: OperationId('seed-${entry.key}'),
      expiryDate: DateTime.now().add(Duration(days: entry.value)),
    );
  }
  return OwnedStock(inventory);
}

void main() {
  late MockAuthService mockAuthService;
  late MockCollectionService mockCollectionService;
  late FakeInventoryApi defaultInventory;
  late _SpyOwnedStock defaultStock;
  late StreamController<User?> authChanges;
  late PreferencesController preferenceStore;
  late CollectionPreferencesController preferences;
  late DashboardController controller;

  setUp(() {
    mockAuthService = MockAuthService();
    mockCollectionService = MockCollectionService();
    defaultInventory = FakeInventoryApi();
    defaultStock = _SpyOwnedStock(defaultInventory);
    authChanges = StreamController<User?>.broadcast();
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
      mockCollectionService,
      preferences,
      FakeReceiptRepository(),
      FakeWasteInsightGenerator(),
      Logger(level: Level.off),
      defaultStock,
    );
  });

  tearDown(() async {
    controller.dispose();
    preferences.dispose();
    preferenceStore.dispose();
    await authChanges.close();
  });

  /// The store reads the user when it is created. Stub the id first.
  void signInPreferences() {
    preferenceStore.dispose();
    preferences.dispose();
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
  }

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
      mockCollectionService,
      preferences,
      FakeReceiptRepository(),
      FakeWasteInsightGenerator(),
      Logger(level: Level.off),
      stock,
    );
    addTearDown(dash.dispose);
    when(() => mockAuthService.getUserId()).thenReturn('user_1');
    when(
      () => mockCollectionService.getCollectionsForUser('user_1'),
    ).thenAnswer((_) async => []);

    await dash.load();

    expect(dash.expiringSoon.map((product) => product.id), ['milk']);

    await stock.remove('user_1', 'milk');

    expect(dash.expiringSoon, isEmpty);
  });

  group('DashboardController', () {
    test(
      'keeps products with both expired and upcoming entries in both lists',
      () async {
        final inventory = FakeInventoryApi();
        const owner = OwnerId('user_1');
        Future<void> seed(String id, String operation, int days) =>
            inventory.addEntry(
              owner,
              product: ProductSnapshot(
                productId: ProductId(id),
                name: 'Product $id',
              ),
              quantity: 1,
              operationId: OperationId(operation),
              expiryDate: DateTime.now().add(Duration(days: days)),
            );
        await seed('ten', 'ten', -10);
        await seed('mixed', 'mixed-old', -1);
        await seed('mixed', 'mixed-new', 1);
        await seed('three', 'three', 3);
        controller.dispose();
        controller = DashboardController(
          mockAuthService,
          mockCollectionService,
          preferences,
          FakeReceiptRepository(),
          FakeWasteInsightGenerator(),
          Logger(level: Level.off),
          OwnedStock(inventory),
        );
        when(() => mockAuthService.getUserId()).thenReturn('user_1');
        when(
          () => mockCollectionService.getCollectionsForUser('user_1'),
        ).thenAnswer((_) async => []);

        await controller.load();

        // 'ten' expired 10 days ago and is beyond the 7-day cutoff.
        expect(controller.expired.map((p) => p.id), ['mixed']);
        expect(controller.expiringSoon.map((p) => p.id), ['mixed', 'three']);
      },
    );

    test('initial state is empty', () {
      expect(controller.expiringSoon, isEmpty);
      expect(controller.inventories, isEmpty);
    });

    test(
      'the expired banner shows with expired products until dismissed',
      () async {
        when(() => mockAuthService.getUserId()).thenReturn('user_1');
        when(
          () => mockCollectionService.getCollectionsForUser('user_1'),
        ).thenAnswer((_) async => []);
        final inventory = FakeInventoryApi();
        await inventory.addEntry(
          const OwnerId('user_1'),
          product: const ProductSnapshot(
            productId: ProductId('ten'),
            name: 'Product ten',
          ),
          quantity: 1,
          operationId: const OperationId('seed-ten'),
          // Within the 7-day cutoff, so the product stays in the expired list.
          expiryDate: DateTime.now().subtract(const Duration(days: 1)),
        );
        defaultStock = _SpyOwnedStock(inventory);
        controller.dispose();
        controller = DashboardController(
          mockAuthService,
          mockCollectionService,
          preferences,
          FakeReceiptRepository(),
          FakeWasteInsightGenerator(),
          Logger(level: Level.off),
          defaultStock,
        );

        expect(controller.expiredBannerVisible, isFalse);

        await controller.load();
        expect(controller.expired, isNotEmpty);
        expect(controller.expiredBannerVisible, isTrue);

        var notified = 0;
        controller.addListener(() => notified++);
        controller.dismissExpiredBanner();
        expect(controller.expiredBannerVisible, isFalse);
        expect(notified, 1);

        // Dismissing again is a no-op.
        controller.dismissExpiredBanner();
        expect(notified, 1);
      },
    );

    test(
      'hides products expired more than 7 days from the expired list',
      () async {
        final inventory = FakeInventoryApi();
        const owner = OwnerId('user_1');
        Future<void> seed(String id, int days) => inventory.addEntry(
          owner,
          product: ProductSnapshot(
            productId: ProductId(id),
            name: 'Product $id',
          ),
          quantity: 1,
          operationId: OperationId('seed-$id'),
          expiryDate: DateTime.now().add(Duration(days: days)),
        );
        await seed('seven', -7);
        await seed('eight', -8);
        await seed('one', -1);
        controller.dispose();
        controller = DashboardController(
          mockAuthService,
          mockCollectionService,
          preferences,
          FakeReceiptRepository(),
          FakeWasteInsightGenerator(),
          Logger(level: Level.off),
          OwnedStock(inventory),
        );
        when(() => mockAuthService.getUserId()).thenReturn('user_1');
        when(
          () => mockCollectionService.getCollectionsForUser('user_1'),
        ).thenAnswer((_) async => []);

        await controller.load();

        expect(controller.expired.map((p) => p.id), ['seven', 'one']);
        expect(controller.insights.expiredCount, 2);
      },
    );

    test('load clears state and notifies when user is null', () async {
      when(() => mockAuthService.getUserId()).thenReturn(null);
      var notified = false;
      controller.addListener(() => notified = true);
      await controller.load();
      expect(notified, true);
      expect(controller.expiringSoon, isEmpty);
      expect(controller.inventories, isEmpty);
      expect(defaultStock.requestedUsers, isEmpty);
    });

    test('load fetches with current user and notifies', () async {
      const userId = 'user_1';
      when(() => mockAuthService.getUserId()).thenReturn(userId);
      when(
        () => mockCollectionService.getCollectionsForUser(userId),
      ).thenAnswer((_) async => []);

      var notified = false;
      controller.addListener(() => notified = true);
      await controller.load();
      expect(notified, true);
      expect(defaultStock.requestedUsers, [userId]);
      verify(
        () => mockCollectionService.getCollectionsForUser(userId),
      ).called(1);
    });

    test('load uses the current user on every refresh', () async {
      when(() => mockAuthService.getUserId()).thenReturn('user_1');
      when(
        () => mockCollectionService.getCollectionsForUser('user_1'),
      ).thenAnswer((_) async => []);
      await controller.load();

      when(() => mockAuthService.getUserId()).thenReturn('user_2');
      when(
        () => mockCollectionService.getCollectionsForUser('user_2'),
      ).thenAnswer((_) async => []);
      await controller.load();

      expect(defaultStock.requestedUsers, ['user_1', 'user_2']);
    });

    test(
      'load discards results when a newer load or sign-out intervened',
      () async {
        final firstLoadProducts = Completer<List<StockedProduct>>();
        final firstLoadCollections = Completer<List<Collection>>();
        when(() => mockAuthService.getUserId()).thenReturn('user_1');
        defaultStock.onList = (_, _) => firstLoadProducts.future;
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
      when(() => mockAuthService.getUserId()).thenReturn('user_1');
      controller.dispose();
      signInPreferences();
      when(
        () => mockCollectionService.getCollectionsForUser('user_1'),
      ).thenAnswer((_) async => []);
      await preferences.setExpiringSoonDays(10);
      final stock = await _stocked({'week': 8});
      controller = DashboardController(
        mockAuthService,
        mockCollectionService,
        preferences,
        FakeReceiptRepository(),
        FakeWasteInsightGenerator(),
        Logger(level: Level.off),
        stock,
      );

      await controller.load();

      expect(controller.expiringSoon.map((product) => product.id), ['week']);
    });

    test(
      'reloads when the expiring-soon window changes after a load',
      () async {
        when(() => mockAuthService.getUserId()).thenReturn('user_1');
        controller.dispose();
        signInPreferences();
        when(
          () => mockCollectionService.getCollectionsForUser('user_1'),
        ).thenAnswer((_) async => []);
        final stock = await _stocked({'mid': 5});
        controller = DashboardController(
          mockAuthService,
          mockCollectionService,
          preferences,
          FakeReceiptRepository(),
          FakeWasteInsightGenerator(),
          Logger(level: Level.off),
          stock,
        );
        await controller.load();
        expect(controller.expiringSoon.map((product) => product.id), ['mid']);

        await preferences.setExpiringSoonDays(3);
        for (var i = 0; i < 8; i++) {
          await Future<void>.delayed(Duration.zero);
        }

        expect(controller.expiringSoon, isEmpty);
      },
    );

    test('refresh reloads the preferences before the dashboard', () async {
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
      final stock = await _stocked({'week': 8});
      controller = DashboardController(
        mockAuthService,
        mockCollectionService,
        preferences,
        FakeReceiptRepository(),
        FakeWasteInsightGenerator(),
        Logger(level: Level.off),
        stock,
      );
      await Future<void>.delayed(Duration.zero);
      // Another device changed the window in the backend.
      repository.remote['user_1'] = const UserPreferences(expiringSoonDays: 12);
      when(
        () => mockCollectionService.getCollectionsForUser('user_1'),
      ).thenAnswer((_) async => []);

      await controller.refresh();

      expect(controller.expiringSoon.map((product) => product.id), ['week']);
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

        expect(defaultStock.requestedUsers, isEmpty);
      },
    );

    group('empty account', () {
      setUp(() {
        when(() => mockAuthService.getUserId()).thenReturn('user_1');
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
        await defaultInventory.addEntry(
          const OwnerId('user_1'),
          product: _product('milk').snapshot,
          quantity: 1,
          operationId: const OperationId('only-milk'),
        );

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
        OwnedStock? stock,
        List<Collection> collections = const [],
        Map<String, int> counts = const {},
        FakeReceiptRepository? receipts,
      }) async {
        final resolvedStock = stock ?? OwnedStock(FakeInventoryApi());
        if (stock == null && products.isNotEmpty) {
          final inv = FakeInventoryApi();
          for (var i = 0; i < products.length; i++) {
            await inv.addEntry(
              const OwnerId('user_1'),
              product: products[i].snapshot,
              quantity: 1,
              operationId: OperationId('seed-$i'),
            );
          }
          controller.dispose();
          controller = DashboardController(
            mockAuthService,
            mockCollectionService,
            preferences,
            receipts ?? FakeReceiptRepository(),
            FakeWasteInsightGenerator(),
            Logger(level: Level.off),
            OwnedStock(inv),
          );
        } else {
          controller.dispose();
          controller = DashboardController(
            mockAuthService,
            mockCollectionService,
            preferences,
            receipts ?? FakeReceiptRepository(),
            FakeWasteInsightGenerator(),
            Logger(level: Level.off),
            resolvedStock,
          );
        }
        when(() => mockAuthService.getUserId()).thenReturn('user_1');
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
        final lists = [shoppingList('a'), shoppingList('b')];
        await loadWith(
          stock: await _stocked({'soon': 2, 'old': -4, 'later': 40}),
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
            products: [_product('milk')],
            receipts: FakeReceiptRepository(failing: true),
          );

          expect(controller.insights.productCount, 1);
          expect(controller.insights.receiptCount, 0);
        },
      );

      test('sign-out clears the insights', () async {
        await loadWith(products: [_product('milk')]);
        when(() => mockAuthService.getUserId()).thenReturn(null);

        await controller.load();

        expect(controller.insights.productCount, 0);
      });
    });
  });
}
