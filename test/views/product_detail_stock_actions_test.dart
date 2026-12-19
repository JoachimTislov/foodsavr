import 'dart:async';
import 'dart:io';

import 'package:firebase_remote_config/firebase_remote_config.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/domains/inventory/api.dart';
import 'package:foodsavr/platform/feature_modules/feature_module_scope.dart';
import 'package:foodsavr/services/feature_module_registry.dart';
import 'package:foodsavr/services/feature_module_remote_config.dart';
import 'package:foodsavr/services/feature_module_resolver.dart';
import 'package:foodsavr/models/inventory_command.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/models/stocked_product.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/collection_service.dart';
import 'package:foodsavr/services/owned_stock.dart';
import 'package:foodsavr/services/product_service.dart';
import 'package:foodsavr/utils/user_error.dart';
import 'package:foodsavr/views/product_detail_view.dart';
import 'package:foodsavr/widgets/common/feature_module_resolver_scope.dart';
import 'package:foodsavr/widgets/product/stock_actions.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';

import '../helpers/feature_modules.dart';
import '../helpers/in_memory_preferences_repository.dart';
import '../support/add_product_harness.dart';
import '../support/localized_app.dart';

class _RemoteConfig extends Mock implements FirebaseRemoteConfig {}

void main() {
  late AddProductHarness harness;
  final soon = DateTime.utc(2030, 1, 1);
  final later = DateTime.utc(2030, 2, 1);

  setUpAll(() async {
    registerFallbackValue(
      RemoteConfigSettings(
        fetchTimeout: Duration.zero,
        minimumFetchInterval: Duration.zero,
      ),
    );
    await setUpLocalizedApp();
  });

  setUp(() async {
    harness = AddProductHarness();
    await harness.register();
    when(
      () => getIt<CollectionService>().getInventoriesByProductId(any(), any()),
    ).thenAnswer((_) async => []);
  });

  tearDown(getIt.reset);

  Future<StockedProduct> seed({
    List<ExpiryEntry> expiries = const [],
    int undated = 0,
  }) async {
    const catalog = Product(
      id: 'milk',
      name: 'Milk',
      description: '',
      userId: 'user',
    );
    harness.repository.products.add(catalog);
    const owner = OwnerId('user');
    if (undated > 0) {
      await harness.inventory.addEntry(
        owner,
        product: catalog.snapshot,
        quantity: undated,
        operationId: const OperationId('undated'),
      );
    }
    for (var i = 0; i < expiries.length; i++) {
      await harness.inventory.addEntry(
        owner,
        product: catalog.snapshot,
        quantity: expiries[i].quantity,
        operationId: OperationId('batch-$i'),
        expiryDate: expiries[i].expirationDate,
      );
    }
    final shown = await getIt<OwnedStock>().list('user', forceRefresh: true);
    return shown.single;
  }

  Future<int> units() async {
    final entries = await harness.inventory.listEntries(const OwnerId('user'));
    var sum = 0;
    for (final entry in entries) {
      sum += entry.quantity;
    }
    return sum;
  }

  testWidgets('Used lowers the soonest expiry and Undo restores it', (
    tester,
  ) async {
    harness.useTallWindow(tester);
    final product = await seed(
      undated: 1,
      expiries: [
        ExpiryEntry(quantity: 1, expirationDate: later),
        ExpiryEntry(quantity: 2, expirationDate: soon),
      ],
    );
    await pumpLocalized(tester, ProductDetailView(product: product));

    await tester.tap(find.text('Used'));
    await tester.pumpAndSettle();
    expect(find.text('How many?'), findsOneWidget);
    // Default stepper value is 1: consumes from the soonest-expiring batch.
    await tester.tap(find.widgetWithText(FilledButton, 'Used').last);
    await tester.pumpAndSettle();

    final afterTake = await harness.inventory.listEntries(
      const OwnerId('user'),
    );
    expect(afterTake.singleWhere((e) => e.expiryDate == soon).quantity, 1);
    expect(afterTake.singleWhere((e) => e.expiryDate == later).quantity, 1);
    expect(afterTake.singleWhere((e) => e.expiryDate == null).quantity, 1);

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();

    final afterUndo = await harness.inventory.listEntries(
      const OwnerId('user'),
    );
    expect(afterUndo.singleWhere((e) => e.expiryDate == soon).quantity, 2);
    expect(await units(), 4);
  });

  testWidgets('throwing away the last unit keeps the product at 0 on reload', (
    tester,
  ) async {
    harness.useTallWindow(tester);
    final product = await seed(undated: 1);
    await pumpLocalized(tester, ProductDetailView(product: product));

    await tester.tap(find.text('Thrown away'));
    await tester.pumpAndSettle();

    expect(await units(), 0);
    expect(find.text('Out of stock'), findsOneWidget);
    expect(
      tester
          .widget<ButtonStyleButton>(
            find.ancestor(
              of: find.text('Thrown away').first,
              matching: find.bySubtype<ButtonStyleButton>(),
            ),
          )
          .enabled,
      isFalse,
    );

    final reloaded = await getIt<OwnedStock>().list('user', forceRefresh: true);
    expect(reloaded, hasLength(1));
    expect(reloaded.single.id, 'milk');
    expect(reloaded.single.quantity, 0);
  });

  test('concurrent actions do not lose a stock update', () async {
    final product = await seed(undated: 2);
    final service = getIt<ProductService>();

    await Future.wait([
      service.takeStock(product.id, type: InventoryCommandType.consumed),
      service.takeStock(product.id, type: InventoryCommandType.consumed),
    ]);

    expect(await units(), 0);
  });

  testWidgets('a card can be swiped or long-pressed', (tester) async {
    final product = await seed(undated: 3);
    var changes = 0;
    await pumpLocalized(
      tester,
      Scaffold(
        body: StockActionGestures(
          actions: StockActions(getIt<ProductService>(), getIt<UserErrors>()),
          product: product,
          onChanged: () => changes++,
          child: const SizedBox(height: 80, child: Text('card')),
        ),
      ),
    );

    await tester.longPress(find.text('card'));
    await tester.pumpAndSettle();
    expect(find.text('Thrown away'), findsOneWidget);
    // More than one unit: each route asks how many.
    Future<void> confirm() async {
      await tester.pumpAndSettle();
      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();
    }

    await tester.tap(find.text('Thrown away'));
    await confirm();
    await tester.drag(find.text('card'), const Offset(500, 0));
    await confirm();
    await tester.drag(find.text('card'), const Offset(-500, 0));
    await confirm();

    expect(await units(), 0);
    expect(changes, 3);
    expect(find.text('card'), findsOneWidget);
  });

  testWidgets(
    'deleting a product from ProductDetailView removes its inventory entries (#346)',
    (tester) async {
      harness.useTallWindow(tester);
      final product = await seed(undated: 2);
      var deleted = false;
      await pumpLocalized(
        tester,
        ProductDetailView(product: product, onDeleted: () => deleted = true),
      );

      await tester.tap(find.byIcon(Icons.delete));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();

      expect(deleted, isTrue);
      expect(
        await harness.inventory.listEntries(const OwnerId('user')),
        isEmpty,
      );
      expect(
        await getIt<OwnedStock>().list('user', forceRefresh: true),
        isEmpty,
      );
    },
  );

  testWidgets(
    'inventory-only product runs Used, Undo, and Add expiry without legacy products doc (#844)',
    (tester) async {
      harness.useTallWindow(tester);
      const catalog = Product(
        id: 'inv-only-oats',
        name: 'Oat Drink',
        description: '',
        userId: 'user',
      );
      // Intentionally do NOT insert into harness.repository.products.
      await harness.inventory.addEntry(
        const OwnerId('user'),
        product: catalog.snapshot,
        quantity: 2,
        operationId: const OperationId('seed-inv-only'),
        expiryDate: soon,
      );
      final shown = await getIt<OwnedStock>().list('user', forceRefresh: true);
      final product = shown.single;
      var changedCalls = 0;

      await pumpLocalized(
        tester,
        ProductDetailView(product: product, onChanged: () => changedCalls++),
      );

      // Consume 1 unit directly via InventoryApi and verify UI + Undo.
      await tester.tap(find.text('Used'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Used').last);
      await tester.pumpAndSettle();

      expect(await units(), 1);
      expect(harness.repository.products, isEmpty);
      expect(changedCalls, 1);

      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();

      expect(await units(), 2);
      expect(harness.repository.products, isEmpty);
      expect(changedCalls, 2);

      // Add a new expiry entry via InventoryEntryApi without touching legacy products.
      await tester.tap(find.text('Add a stock date'));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.event));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Add'));
      await tester.pumpAndSettle();

      expect(await units(), 3);
      expect(harness.repository.products, isEmpty);
      expect(changedCalls, 3);
    },
  );

  testWidgets('hides add expiry while expiry tracking is off', (tester) async {
    harness.useTallWindow(tester);
    final product = await seed(undated: 1);
    final catalog = File(featureModuleCatalogAsset).readAsStringSync();
    await pumpLocalized(
      tester,
      FeatureModuleScope(
        modules: FeatureModuleRegistry.parse(
          catalog,
          remoteEnabled: (key) => key != 'module_expiry_tracking',
        ),
        child: ProductDetailView(product: product),
      ),
    );

    expect(find.text('Add a stock date'), findsNothing);
  });

  testWidgets('hides expired status while expiry tracking is off', (
    tester,
  ) async {
    harness.useTallWindow(tester);
    final product = await seed(
      expiries: [
        ExpiryEntry(expirationDate: DateTime.utc(2026, 12, 1), quantity: 1),
      ],
    );
    final catalog = File(featureModuleCatalogAsset).readAsStringSync();
    await pumpLocalized(
      tester,
      FeatureModuleScope(
        modules: FeatureModuleRegistry.parse(
          catalog,
          remoteEnabled: (key) => key != 'module_expiry_tracking',
        ),
        child: ProductDetailView(product: product),
      ),
    );

    expect(find.text('Milk'), findsWidgets);
    expect(find.text('Expired'), findsNothing);
  });

  testWidgets('inventory off keeps the product and hides writes', (
    tester,
  ) async {
    harness.useTallWindow(tester);
    final product = await seed(undated: 1);
    final catalog = File(featureModuleCatalogAsset).readAsStringSync();
    await pumpLocalized(
      tester,
      FeatureModuleScope(
        modules: FeatureModuleRegistry.parse(
          catalog,
          remoteEnabled: (key) => key != 'module_inventory',
        ),
        child: ProductDetailView(product: product),
      ),
    );

    expect(find.text('Milk'), findsWidgets);
    expect(find.text('Used'), findsNothing);
    expect(find.text('Thrown away'), findsNothing);
    expect(find.text('Add a stock date'), findsNothing);
    expect(find.byTooltip('Edit product'), findsNothing);
    expect(find.byTooltip('Delete product'), findsOneWidget);
  });

  testWidgets(
    'add expiry writes nothing when tracking turns off while the sheet is open',
    (tester) async {
      harness.useTallWindow(tester);
      final product = await seed(undated: 1);
      final catalog = bundledCatalog();
      final defaults = catalog.remoteConfigDefaults(production: false);
      final server = {...defaults};
      final updates = StreamController<RemoteConfigUpdate>.broadcast();
      addTearDown(updates.close);
      final remoteConfig = _RemoteConfig();
      when(() => remoteConfig.setDefaults(any())).thenAnswer((_) async {});
      when(() => remoteConfig.ensureInitialized()).thenAnswer((_) async {});
      when(
        () => remoteConfig.setConfigSettings(any()),
      ).thenAnswer((_) async {});
      when(() => remoteConfig.fetchAndActivate()).thenAnswer((_) async => true);
      when(() => remoteConfig.activate()).thenAnswer((_) async => true);
      when(() => remoteConfig.getBool(any())).thenAnswer(
        (invocation) =>
            server[invocation.positionalArguments.single as String]!,
      );
      when(
        () => remoteConfig.onConfigUpdated,
      ).thenAnswer((_) => updates.stream);
      final remote = FeatureModuleRemoteConfig(
        remoteConfig,
        defaults,
        Logger(level: Level.off),
      );
      addTearDown(remote.dispose);
      final preferences = signedInPreferences(InMemoryPreferencesRepository());
      addTearDown(preferences.dispose);
      final resolver = FeatureModuleResolver(catalog, remote, preferences);
      addTearDown(resolver.dispose);
      await remote.start();

      await pumpLocalized(
        tester,
        FeatureModuleResolverScope(
          resolver: resolver,
          child: ProductDetailView(product: product),
        ),
      );

      await tester.tap(find.text('Add a stock date'));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.event));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();

      server['module_expiry_tracking'] = false;
      updates.add(RemoteConfigUpdate({'module_expiry_tracking'}));
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(FilledButton, 'Add'));
      await tester.pumpAndSettle();

      expect(await units(), 1);
    },
  );

  testWidgets(
    'Used writes nothing when inventory turns off while the quantity sheet is open',
    (tester) async {
      harness.useTallWindow(tester);
      final product = await seed(undated: 2);
      final resolver = liveResolver();
      await pumpLocalized(
        tester,
        FeatureModuleResolverScope(
          resolver: resolver,
          child: Scaffold(
            body: StockActionButtons(
              actions: StockActions.inventory(
                getIt<InventoryApi>(),
                getIt<UserErrors>(),
                entries: getIt.isRegistered<InventoryEntryApi>()
                    ? getIt<InventoryEntryApi>()
                    : null,
              ),
              product: product,
              onChanged: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Used'));
      await tester.pumpAndSettle();
      expect(find.text('How many?'), findsOneWidget);

      await resolver.setHidden(FeatureModuleIds.inventory, true);
      await tester.pump();
      expect(find.text('How many?'), findsOneWidget);
      expect(find.text('Used'), findsWidgets);
      await tester.tap(find.widgetWithText(FilledButton, 'Used').last);
      await tester.pumpAndSettle();

      expect(await units(), 2);
    },
  );
}
