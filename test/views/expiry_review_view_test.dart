import 'dart:async';
import 'dart:io';

import 'package:firebase_remote_config/firebase_remote_config.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/models/expiry_entry.dart';
import 'package:foodsavr/models/stocked_product.dart';
import 'package:foodsavr/platform/feature_modules/feature_module_scope.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/feature_module_registry.dart';
import 'package:foodsavr/services/feature_module_remote_config.dart';
import 'package:foodsavr/services/feature_module_resolver.dart';
import 'package:foodsavr/views/expiry_review_view.dart';
import 'package:foodsavr/widgets/common/app_breadcrumbs.dart';
import 'package:foodsavr/widgets/common/feature_module_resolver_scope.dart';
import 'package:intl/intl.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';

import '../helpers/feature_modules.dart';
import '../helpers/in_memory_preferences_repository.dart';
import '../support/add_product_harness.dart';
import '../support/localized_app.dart';

class _RemoteConfig extends Mock implements FirebaseRemoteConfig {}

void main() {
  setUpAll(() async {
    await setUpLocalizedApp();
    registerFallbackValue(
      RemoteConfigSettings(
        fetchTimeout: Duration.zero,
        minimumFetchInterval: Duration.zero,
      ),
    );
  });
  testWidgets('confirming an estimate replaces its date without adding stock', (
    tester,
  ) async {
    final harness = AddProductHarness();
    await harness.register();
    const catalog = Product(
      id: 'milk',
      name: 'Milk',
      description: '',
      userId: 'user',
    );
    final registered = DateTime.now();
    await harness.inventory.addEntry(
      const OwnerId('user'),
      product: catalog.snapshot,
      quantity: 2,
      operationId: const OperationId('estimate'),
      expiryDate: registered,
      estimated: true,
      registeredAt: registered,
    );
    final entry = (await harness.inventory.listEntries(
      const OwnerId('user'),
    )).single;
    final product = StockedProduct(
      product: catalog,
      expiries: [
        ExpiryEntry(
          quantity: 2,
          estimated: true,
          expirationDate: entry.expiryDate!,
          registeredAt: registered,
          inventoryEntryId: entry.id.value,
        ),
      ],
    );
    harness.repository.products.add(catalog);
    await pumpLocalized(
      tester,
      ExpiryReviewView(products: [product], service: getIt(), capture: getIt()),
    );
    // The estimated date renders without a redundant prefix (#803, rule 12).
    expect(find.textContaining('Estimated:'), findsNothing);
    expect(
      find.text(
        DateFormat.yMMMd().format(product.expiries.single.expirationDate),
      ),
      findsWidgets,
    );
    await tester.tap(find.byIcon(Icons.event));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Estimated:'), findsNothing);
    final confirmed = (await harness.inventory.listEntries(
      const OwnerId('user'),
    )).single;
    expect(confirmed.quantity, 2);
    expect(confirmed.estimated, isFalse);
  });

  testWidgets('does not stay open while expiry tracking is off', (
    tester,
  ) async {
    final harness = AddProductHarness();
    await harness.register();
    addTearDown(getIt.reset);
    final catalog = File(featureModuleCatalogAsset).readAsStringSync();
    final modules = FeatureModuleRegistry.parse(
      catalog,
      remoteEnabled: (key) => key != 'module_expiry_tracking',
    );
    const product = Product(
      id: 'milk',
      name: 'Milk',
      description: '',
      userId: 'user',
    );
    await pumpLocalized(
      tester,
      FeatureModuleScope(
        modules: modules,
        child: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => FeatureModuleScope(
                    modules: modules,
                    child: ExpiryReviewView(
                      products: [
                        StockedProduct(product: product, expiries: const []),
                      ],
                      service: getIt(),
                      capture: getIt(),
                    ),
                  ),
                ),
              ),
              child: const Text('review'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('review'));
    await tester.pumpAndSettle();

    expect(find.byType(ExpiryReviewView), findsNothing);
  });

  testWidgets('an open review closes when expiry tracking turns off', (
    tester,
  ) async {
    final harness = AddProductHarness();
    await harness.register();
    addTearDown(getIt.reset);
    final catalog = bundledCatalog();
    final defaults = catalog.remoteConfigDefaults(production: false);
    final server = {...defaults};
    final updates = StreamController<RemoteConfigUpdate>.broadcast();
    addTearDown(updates.close);
    final remoteConfig = _RemoteConfig();
    when(() => remoteConfig.setDefaults(any())).thenAnswer((_) async {});
    when(() => remoteConfig.ensureInitialized()).thenAnswer((_) async {});
    when(() => remoteConfig.setConfigSettings(any())).thenAnswer((_) async {});
    when(() => remoteConfig.fetchAndActivate()).thenAnswer((_) async => true);
    when(() => remoteConfig.activate()).thenAnswer((_) async => true);
    when(() => remoteConfig.getBool(any())).thenAnswer(
      (invocation) => server[invocation.positionalArguments.single as String]!,
    );
    when(() => remoteConfig.onConfigUpdated).thenAnswer((_) => updates.stream);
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
    const product = Product(
      id: 'milk',
      name: 'Milk',
      description: '',
      userId: 'user',
    );

    await pumpLocalized(
      tester,
      FeatureModuleResolverScope(
        resolver: resolver,
        child: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => FeatureModuleResolverScope(
                    resolver: resolver,
                    child: ExpiryReviewView(
                      products: [
                        StockedProduct(product: product, expiries: const []),
                      ],
                      service: getIt(),
                      capture: getIt(),
                    ),
                  ),
                ),
              ),
              child: const Text('review'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('review'));
    await tester.pumpAndSettle();
    expect(find.byType(ExpiryReviewView), findsOneWidget);

    server['module_expiry_tracking'] = false;
    updates.add(RemoteConfigUpdate({'module_expiry_tracking'}));
    await tester.pumpAndSettle();

    expect(find.byType(ExpiryReviewView), findsNothing);
  });

  testWidgets(
    'confirming an estimate writes nothing when tracking turns off while the picker is open',
    (tester) async {
      final harness = AddProductHarness();
      await harness.register();
      addTearDown(getIt.reset);
      const catalogProduct = Product(
        id: 'milk',
        name: 'Milk',
        description: '',
        userId: 'user',
      );
      final registered = DateTime.now();
      await harness.inventory.addEntry(
        const OwnerId('user'),
        product: catalogProduct.snapshot,
        quantity: 2,
        operationId: const OperationId('estimate-live'),
        expiryDate: registered,
        estimated: true,
        registeredAt: registered,
      );
      final entry = (await harness.inventory.listEntries(
        const OwnerId('user'),
      )).single;
      final product = StockedProduct(
        product: catalogProduct,
        expiries: [
          ExpiryEntry(
            quantity: 2,
            estimated: true,
            expirationDate: entry.expiryDate!,
            registeredAt: registered,
            inventoryEntryId: entry.id.value,
          ),
        ],
      );
      harness.repository.products.add(catalogProduct);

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
          child: ExpiryReviewView(
            products: [product],
            service: getIt(),
            capture: getIt(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.event));
      await tester.pumpAndSettle();

      server['module_expiry_tracking'] = false;
      updates.add(RemoteConfigUpdate({'module_expiry_tracking'}));
      await tester.pump();

      expect(find.text('OK'), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();

      final confirmed = (await harness.inventory.listEntries(
        const OwnerId('user'),
      )).single;
      expect(confirmed.estimated, isTrue);
      expect(confirmed.expiryDate, entry.expiryDate);
    },
  );

  testWidgets('hides the AppBar back button when breadcrumbs handle back', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final harness = AddProductHarness();
    await harness.register();
    addTearDown(getIt.reset);

    await pumpLocalized(
      tester,
      Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute<void>(
                builder: (_) => AppBreadcrumbs(
                  pathOverride: '/dashboard',
                  child: ExpiryReviewView(
                    products: const [],
                    service: getIt(),
                    capture: getIt(),
                  ),
                ),
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.byType(BackButton), findsNothing);

    tester.view.physicalSize = const Size(400, 800);
    await tester.pumpAndSettle();
    expect(find.byType(BackButton), findsOneWidget);
  });
}
