import 'dart:async';
import 'dart:io';

import 'package:firebase_remote_config/firebase_remote_config.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/controllers/collection_preferences_controller.dart';
import 'package:foodsavr/domains/catalog/api.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/feature_module_registry.dart';
import 'package:foodsavr/services/feature_module_remote_config.dart';
import 'package:foodsavr/services/feature_module_resolver.dart';
import 'package:foodsavr/services/owned_stock.dart';
import 'package:foodsavr/utils/expiry_capture.dart';
import 'package:foodsavr/views/batch_expiry_view.dart';
import 'package:foodsavr/platform/feature_modules/feature_module_scope.dart';
import 'package:foodsavr/widgets/common/adaptive_sheet.dart';
import 'package:foodsavr/widgets/common/feature_module_resolver_scope.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';

import '../helpers/feature_modules.dart';
import '../helpers/in_memory_preferences_repository.dart';
import '../support/add_product_harness.dart';
import '../support/localized_app.dart';

class _RemoteConfig extends Mock implements FirebaseRemoteConfig {}

class _ExpiryCapture extends Mock implements ExpiryCapture {
  _ExpiryCapture({required this.available});

  final bool available;
  final scannedDate = DateTime(2027, 2, 3);

  @override
  Future<bool> canScanExpiry() async => available;

  @override
  Future<DateTime?> scanExpiry(BuildContext context) async => scannedDate;
}

void main() {
  late AddProductHarness harness;
  final desktop = TargetPlatformVariant.only(TargetPlatform.linux);

  setUpAll(() async {
    await setUpLocalizedApp();
    registerFallbackValue(
      RemoteConfigSettings(
        fetchTimeout: Duration.zero,
        minimumFetchInterval: Duration.zero,
      ),
    );
  });

  setUp(() async {
    harness = AddProductHarness();
    await harness.register();
    const owner = OwnerId('user');
    const milk = CatalogEntry(id: 'p1', ownerId: owner, name: 'Milk');
    harness.catalog.personal['user'] = {'p1': milk};
    await harness.inventory.addEntry(
      owner,
      product: milk.toSnapshot(),
      quantity: 1,
      operationId: const OperationId('seed-milk'),
    );
  });

  tearDown(() => getIt.reset());

  for (final cameraAvailable in [true, false]) {
    testWidgets('batch expiry camera available = $cameraAvailable', (
      tester,
    ) async {
      final capture = _ExpiryCapture(available: cameraAvailable);
      if (getIt.isRegistered<ExpiryCapture>()) {
        await getIt.unregister<ExpiryCapture>();
      }
      getIt.registerSingleton<ExpiryCapture>(capture);
      harness.useTallWindow(tester);
      await pumpLocalized(tester, const BatchExpiryView());
      await tester.enterText(find.byType(TextField), 'mil');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Milk'));
      await tester.pumpAndSettle();

      final scan = find.text('Scan Expiry');
      expect(scan, cameraAvailable ? findsOneWidget : findsNothing);
      expect(find.text('Set expiry date'), findsOneWidget);
      if (cameraAvailable) {
        await tester.tap(scan);
        await tester.pumpAndSettle();
        expect(find.text('Feb 3, 2027'), findsOneWidget);

        await tester.tap(find.text('Save and add next'));
        await tester.pumpAndSettle();
        final stored = await harness.inventory.listEntries(
          const OwnerId('user'),
        );
        final dated = stored.where((entry) => entry.expiryDate != null).single;
        expect(dated.expiryDate, DateTime.utc(2027, 2, 3));
        expect(dated.quantity, 1);
        final stocked = await getIt<OwnedStock>().list('user');
        expect(stocked.single.quantity, 2);
        expect(stocked.single.expiries.single.quantity, 1);
      }
    }, variant: desktop);
  }

  testWidgets('an existing product gets an expiry and is listed', (
    tester,
  ) async {
    harness.useTallWindow(tester);
    await pumpLocalized(tester, const BatchExpiryView());

    await tester.enterText(find.byType(TextField), 'mil');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Milk'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Set expiry date'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Increase quantity'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save and add next'));
    await tester.pumpAndSettle();

    final stored = await harness.inventory.listEntries(const OwnerId('user'));
    final dated = stored.where((entry) => entry.expiryDate != null).single;
    expect(dated.product.productId.value, 'p1');
    expect(dated.quantity, 2);
    final stocked = await getIt<OwnedStock>().list('user', forceRefresh: true);
    expect(stocked.single.quantity, 3);
    expect(stocked.single.expiries.single.quantity, 2);
    expect(find.text('Registered this session'), findsOneWidget);
    expect(find.text('Milk'), findsOneWidget);
    expect(find.text('Set expiry date'), findsNothing);
  }, variant: desktop);

  testWidgets('a new product is created with the expiry and its inventory', (
    tester,
  ) async {
    harness.useTallWindow(tester);
    await pumpLocalized(tester, const BatchExpiryView(collectionId: 'inv'));

    await tester.enterText(find.byType(TextField), 'Oat drink');
    await tester.pumpAndSettle();
    await tester.tap(find.text('New product «Oat drink»'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Set expiry date'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save and add next'));
    await tester.pumpAndSettle();

    final created = harness.catalog.personal['user']!.values
        .where((entry) => entry.name == 'Oat drink')
        .single;
    expect(created.name, 'Oat drink');
    expect(created.id, isNotEmpty);
    final stock = await harness.inventory.listEntries(const OwnerId('user'));
    final oat = stock
        .where((entry) => entry.product.name == 'Oat drink')
        .single;
    expect(oat.product.productId.value, created.id);
    expect(oat.quantity, greaterThan(0));
    final stocked = await getIt<OwnedStock>().list('user', forceRefresh: true);
    final row = stocked.where((item) => item.name == 'Oat drink').single;
    expect(row.quantity, oat.quantity);
    expect(row.expiries.single.quantity, oat.quantity);
    expect(find.text('Registered this session'), findsOneWidget);
  }, variant: desktop);

  for (final scanning in [true, false]) {
    testWidgets('barcode scanning is offered = $scanning', (tester) async {
      harness.mockDeviceCamera(tester);
      harness.useTallWindow(tester);
      final catalog = File(featureModuleCatalogAsset).readAsStringSync();
      final modules = FeatureModuleRegistry.parse(
        catalog,
        remoteEnabled: (key) => scanning || key != 'module_barcode_scan',
      );
      // Opened above the app, the session keeps the caller's modules.
      await pumpLocalized(
        tester,
        FeatureModuleScope(
          modules: modules,
          child: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => BatchExpiryView.show(context),
                child: const Text('start'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('start'));
      await tester.pumpAndSettle();

      expect(find.byType(BatchExpiryView), findsOneWidget);
      expect(
        find.text('Scan product'),
        scanning ? findsOneWidget : findsNothing,
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  }

  testWidgets('does not open while expiry tracking is off', (tester) async {
    final catalog = File(featureModuleCatalogAsset).readAsStringSync();
    final modules = FeatureModuleRegistry.parse(
      catalog,
      remoteEnabled: (key) => key != 'module_expiry_tracking',
    );
    late Future<bool?> opened;
    await pumpLocalized(
      tester,
      FeatureModuleScope(
        modules: modules,
        child: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => opened = BatchExpiryView.show(context),
              child: const Text('start'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('start'));
    await tester.pump();

    expect(await opened, isNull);
    expect(find.byType(BatchExpiryView), findsNothing);
  });

  testWidgets('an open session closes when expiry tracking turns off', (
    tester,
  ) async {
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

    harness.useTallWindow(tester);
    await pumpLocalized(
      tester,
      FeatureModuleResolverScope(
        resolver: resolver,
        child: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => BatchExpiryView.show(context),
              child: const Text('start'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('start'));
    await tester.pumpAndSettle();
    expect(find.byType(BatchExpiryView), findsOneWidget);

    server['module_expiry_tracking'] = false;
    updates.add(RemoteConfigUpdate({'module_expiry_tracking'}));
    await tester.pumpAndSettle();

    expect(find.byType(BatchExpiryView), findsNothing);
  });

  testWidgets('saving writes nothing when tracking turns off before Save', (
    tester,
  ) async {
    final catalog = bundledCatalog();
    final defaults = catalog.remoteConfigDefaults(production: false);
    final server = {...defaults};
    final updates = StreamController<RemoteConfigUpdate>.broadcast();
    addTearDown(updates.close);
    final remoteConfig = _RemoteConfig();
    when(() => remoteConfig.setDefaults(any())).thenAnswer((_) async {});
    when(() => remoteConfig.ensureInitialized()).thenAnswer((_) async {});
    when(() => remoteConfig.setConfigSettings(any())).thenAnswer((_) async {});
    when(remoteConfig.fetchAndActivate).thenAnswer((_) async => true);
    when(remoteConfig.activate).thenAnswer((_) async => true);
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

    harness.useTallWindow(tester);
    await pumpLocalized(
      tester,
      FeatureModuleResolverScope(
        resolver: resolver,
        child: const BatchExpiryView(),
      ),
    );
    await tester.enterText(find.byType(TextField), 'mil');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Milk'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Set expiry date'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    server['module_expiry_tracking'] = false;
    updates.add(RemoteConfigUpdate({'module_expiry_tracking'}));
    await tester.pump();

    expect(find.text('Save and add next'), findsOneWidget);
    await tester.tap(find.text('Save and add next'));
    await tester.pump();

    final stored = await harness.inventory.listEntries(const OwnerId('user'));
    expect(stored.where((entry) => entry.expiryDate != null), isEmpty);
  }, variant: desktop);

  testWidgets(
    'saving writes nothing when tracking turns off while Save is resolving the inventory',
    (tester) async {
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
      when(remoteConfig.fetchAndActivate).thenAnswer((_) async => true);
      when(remoteConfig.activate).thenAnswer((_) async => true);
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

      harness.useTallWindow(tester);
      await pumpLocalized(
        tester,
        FeatureModuleResolverScope(
          resolver: resolver,
          child: const BatchExpiryView(),
        ),
      );
      await tester.enterText(find.byType(TextField), 'mil');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Milk'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Set expiry date'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();

      final gate = Completer<void>();
      when(
        () => getIt<CollectionPreferencesController>()
            .resolveDefaultInventoryId(),
      ).thenAnswer((_) async {
        await gate.future;
        return null;
      });

      await tester.tap(find.text('Save and add next'));
      await tester.pump();

      server['module_expiry_tracking'] = false;
      updates.add(RemoteConfigUpdate({'module_expiry_tracking'}));
      await tester.pump();
      gate.complete();
      await tester.pump();

      final stored = await harness.inventory.listEntries(const OwnerId('user'));
      expect(stored.where((entry) => entry.expiryDate != null), isEmpty);
    },
    variant: desktop,
  );

  testWidgets(
    'show uses the registered resolver when the caller has no module scope',
    (tester) async {
      final preferences = signedInPreferences(InMemoryPreferencesRepository());
      addTearDown(preferences.dispose);
      final resolver = bundledResolver(
        preferences,
        off: {'module_expiry_tracking'},
      );
      addTearDown(resolver.dispose);
      getIt.registerSingleton<FeatureModuleResolver>(resolver);

      harness.useTallWindow(tester);
      await pumpLocalized(
        tester,
        Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => BatchExpiryView.show(context),
              child: const Text('start'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('start'));
      await tester.pumpAndSettle();

      expect(find.byType(BatchExpiryView), findsNothing);
    },
  );

  testWidgets(
    'a session opened from the root navigator closes when expiry tracking turns off',
    (tester) async {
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
      getIt.registerSingleton<FeatureModuleResolver>(resolver);
      await remote.start();

      harness.useTallWindow(tester);
      await pumpLocalized(
        tester,
        Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () =>
                  BatchExpiryView.show(context, modules: resolver.modules),
              child: const Text('start'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('start'));
      await tester.pumpAndSettle();
      expect(find.byType(BatchExpiryView), findsOneWidget);

      server['module_expiry_tracking'] = false;
      updates.add(RemoteConfigUpdate({'module_expiry_tracking'}));
      await tester.pumpAndSettle();

      expect(find.byType(BatchExpiryView), findsNothing);
    },
  );

  testWidgets('opens in a fixed-width dialog on wide screens', (tester) async {
    harness.useTallWindow(tester);
    await pumpLocalized(
      tester,
      Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => BatchExpiryView.show(context),
            child: const Text('start'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('start'));
    await tester.pumpAndSettle();

    expect(find.byType(BatchExpiryView), findsOneWidget);
    expect(find.byType(Dialog), findsOneWidget);
    final surface = find.descendant(
      of: find.byType(Dialog),
      matching: find.byType(Material),
    );
    expect(tester.getSize(surface.first).width, AdaptiveSheet.dialogWidth);
  }, variant: desktop);

  testWidgets('opens full-screen on compact screens', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pumpLocalized(
      tester,
      Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => BatchExpiryView.show(context),
            child: const Text('start'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('start'));
    await tester.pumpAndSettle();

    expect(find.byType(BatchExpiryView), findsOneWidget);
    expect(find.byType(Dialog), findsNothing);
    expect(tester.getSize(find.byType(BatchExpiryView)).width, 390);
  }, variant: desktop);
}
