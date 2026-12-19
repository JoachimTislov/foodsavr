import 'dart:async';
import 'dart:io';

import 'package:firebase_remote_config/firebase_remote_config.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/domains/catalog/api.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/feature_module_registry.dart';
import 'package:foodsavr/services/feature_module_remote_config.dart';
import 'package:foodsavr/services/feature_module_resolver.dart';
import 'package:foodsavr/utils/product_add_helper.dart';
import 'package:foodsavr/views/batch_expiry_view.dart';
import 'package:foodsavr/views/receipt_scan_view.dart';
import 'package:foodsavr/widgets/common/feature_module_resolver_scope.dart';
import 'package:foodsavr/platform/feature_modules/feature_module_scope.dart';
import 'package:go_router/go_router.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';

import '../helpers/feature_modules.dart';
import '../helpers/in_memory_preferences_repository.dart';
import '../support/add_product_harness.dart';
import '../support/localized_app.dart';

class _RemoteConfig extends Mock implements FirebaseRemoteConfig {}

void main() {
  late AddProductHarness harness;
  late ProductAddHelper helper;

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
    helper = getIt<ProductAddHelper>();
  });
  tearDown(() => getIt.reset());

  /// The bundled catalog with the Remote Config [key] switched off.
  FeatureModuleRegistry without(String key) => FeatureModuleRegistry.parse(
    File(featureModuleCatalogAsset).readAsStringSync(),
    remoteEnabled: (candidate) => candidate != key,
  );

  final lookupField = find.widgetWithText(TextField, 'Barcode or product name');
  final addButton = find.widgetWithText(FilledButton, 'Add Product');
  final android = TargetPlatformVariant.only(TargetPlatform.android);

  Future<void> start(
    WidgetTester tester,
    Future<Object?> Function(BuildContext context) flow, {
    FeatureModuleRegistry? modules,
    FeatureModuleResolver? resolver,
  }) async {
    harness.useTallWindow(tester);
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) {
            final page = Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => flow(context),
                  child: const Text('start'),
                ),
              ),
            );
            if (resolver != null) {
              return FeatureModuleResolverScope(
                resolver: resolver,
                child: page,
              );
            }
            return modules == null
                ? page
                : FeatureModuleScope(modules: modules, child: page);
          },
        ),
        GoRoute(
          path: '/barcode-scan',
          builder: (_, _) => const Scaffold(body: Text('scanner')),
        ),
      ],
    );
    addTearDown(router.dispose);
    await pumpLocalized(tester, null, routerConfig: router);
    await tester.tap(find.text('start'));
    await tester.pumpAndSettle();
  }

  group('startAddProductFlow', () {
    testWidgets('starts with the scanner when a camera can scan', (
      tester,
    ) async {
      harness.mockDeviceCamera(tester);

      await start(tester, (context) => helper.startAddProductFlow(context));

      expect(find.text('scanner'), findsOneWidget);
      expect(lookupField, findsNothing);
    }, variant: android);

    testWidgets('opens the lookup while barcode scanning is off', (
      tester,
    ) async {
      harness.mockDeviceCamera(tester);

      await start(
        tester,
        (context) => helper.startAddProductFlow(context),
        modules: without('module_barcode_scan'),
      );

      expect(find.text('scanner'), findsNothing);
      expect(lookupField, findsOneWidget);
    }, variant: android);

    testWidgets('does not open Add Product while inventory is off', (
      tester,
    ) async {
      harness.mockDeviceCamera(tester);
      harness.useTallWindow(tester);
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) {
              final page = Scaffold(
                body: Builder(
                  builder: (context) =>
                      TextButton(onPressed: () {}, child: const Text('start')),
                ),
              );
              return FeatureModuleScope(
                modules: without('module_inventory'),
                child: page,
              );
            },
          ),
          GoRoute(
            path: '/barcode-scan',
            builder: (_, _) => const Scaffold(body: Text('scanner')),
          ),
        ],
      );
      addTearDown(router.dispose);
      await pumpLocalized(tester, null, routerConfig: router);
      var completed = false;
      final opened = helper.startAddProductFlow(
        tester.element(find.text('start')),
      )..whenComplete(() => completed = true);
      await tester.pump();
      expect(completed, isTrue);
      expect(await opened, isNull);
      expect(find.text('scanner'), findsNothing);
      expect(lookupField, findsNothing);
      expect(addButton, findsNothing);
    }, variant: android);

    for (final reason in ['no camera', 'camera turned off', 'desktop']) {
      testWidgets(
        'opens the Add Product modal with a lookup: $reason',
        (tester) async {
          harness.mockDeviceCamera(tester, present: reason != 'no camera');
          if (reason == 'camera turned off') {
            await harness.preference.setEnabled(false);
          }

          await start(tester, (context) => helper.startAddProductFlow(context));

          expect(find.text('scanner'), findsNothing);
          expect(lookupField, findsOneWidget);
          expect(addButton, findsOneWidget);
        },
        variant: TargetPlatformVariant.only(
          reason == 'desktop' ? TargetPlatform.linux : TargetPlatform.android,
        ),
      );
    }
  });

  testWidgets('scanReceipt does nothing while receipt scanning is off', (
    tester,
  ) async {
    harness.useTallWindow(tester);
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) {
            final page = Scaffold(
              body: Builder(
                builder: (context) =>
                    TextButton(onPressed: () {}, child: const Text('start')),
              ),
            );
            return FeatureModuleScope(
              modules: without('module_receipt_scan'),
              child: page,
            );
          },
        ),
      ],
    );
    addTearDown(router.dispose);
    await pumpLocalized(tester, null, routerConfig: router);
    var completed = false;
    final scanned = helper.scanReceipt(tester.element(find.text('start')))
      ..whenComplete(() => completed = true);
    await tester.idle();
    expect(completed, isTrue);
    expect(await scanned, isFalse);
    expect(find.byType(ReceiptScanView), findsNothing);
    await tester.pump();
    expect(find.byType(ReceiptScanView), findsNothing);
  });

  testWidgets(
    'finishAddProductFlow writes nothing when inventory turns off first',
    (tester) async {
      harness.openFoodFacts.known['7038010009457'] = 'Lettmelk';
      final resolver = liveResolver();
      harness.useTallWindow(tester);
      await pumpLocalized(
        tester,
        FeatureModuleResolverScope(
          resolver: resolver,
          child: Scaffold(
            body: Builder(
              builder: (context) =>
                  TextButton(onPressed: () {}, child: const Text('start')),
            ),
          ),
        ),
      );

      await resolver.setHidden(FeatureModuleIds.inventory, true);
      await tester.pump();
      final finished = helper.finishAddProductFlow(
        tester.element(find.text('start')),
        '7038010009457',
      );
      await tester.pump();
      await tester.idle();

      expect(
        await harness.inventory.listEntries(const OwnerId('user')),
        isEmpty,
      );
      expect(finished, completes);
    },
  );

  testWidgets('the receipt scanner refuses to open while receipt scanning is '
      'off', (tester) async {
    harness.useTallWindow(tester);
    await pumpLocalized(
      tester,
      FeatureModuleScope(
        modules: without('module_receipt_scan'),
        child: Scaffold(
          body: Builder(
            builder: (context) =>
                TextButton(onPressed: () {}, child: const Text('start')),
          ),
        ),
      ),
    );
    var completed = false;
    final scanned = ReceiptScanView.show(
      tester.element(find.text('start')),
      userId: 'user',
    )..whenComplete(() => completed = true);
    await tester.idle();
    expect(completed, isTrue);
    expect(await scanned, isFalse);
    expect(find.byType(ReceiptScanView), findsNothing);
    await tester.pump();
    expect(find.byType(ReceiptScanView), findsNothing);
  });

  testWidgets('an open receipt scanner closes when Remote Config disables '
      'receipt scanning live', (tester) async {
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

    harness.mockDeviceCamera(tester, present: false);
    bool? scanned;
    await start(
      tester,
      (context) async =>
          scanned = await ReceiptScanView.show(context, userId: 'user'),
      resolver: resolver,
    );

    expect(find.byType(ReceiptScanView), findsOneWidget);
    expect(scanned, isNull);

    server['module_receipt_scan'] = false;
    updates.add(RemoteConfigUpdate({'module_receipt_scan'}));
    await tester.pumpAndSettle();

    expect(find.byType(ReceiptScanView), findsNothing);
    expect(scanned, isFalse);
  });

  testWidgets(
    'a live disable closes the receipt scanner even when the product form '
    'is open above it',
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
      await remote.start();

      harness.mockDeviceCamera(tester, present: false);
      bool? scanned;
      await start(
        tester,
        (context) async =>
            scanned = await ReceiptScanView.show(context, userId: 'user'),
        resolver: resolver,
      );

      expect(find.byType(ReceiptScanView), findsOneWidget);
      await tester.tap(find.text('Add product manually'));
      await tester.pumpAndSettle();

      expect(addButton, findsOneWidget);
      expect(find.byType(ReceiptScanView, skipOffstage: false), findsOneWidget);

      server['module_receipt_scan'] = false;
      updates.add(RemoteConfigUpdate({'module_receipt_scan'}));
      await tester.pumpAndSettle();

      expect(addButton, findsNothing);
      expect(find.byType(ReceiptScanView, skipOffstage: false), findsNothing);
      expect(scanned, isFalse);
    },
  );

  testWidgets('a chosen candidate prefills the form', (tester) async {
    await start(
      tester,
      (context) => helper.finishAddProductFlow(
        context,
        const CatalogEntry(
          id: '7038010009457',
          ownerId: OwnerId('global'),
          name: 'Lettmelk',
          barcode: '7038010009457',
          tags: ['en:dairies', 'en:milks'],
        ),
      ),
    );

    expect(find.text('Barcode: 7038010009457'), findsOneWidget);
    await tester.tap(addButton);
    await tester.pumpAndSettle();

    final saved = harness.catalog.personal['user']!.values.single;
    expect(saved.name, 'Lettmelk');
    expect(saved.barcode, '7038010009457');
    expect(saved.category, 'dairy');
    final stock = await harness.inventory.listEntries(const OwnerId('user'));
    final dated = stock.where((entry) => entry.expiryDate != null).single;
    expect(dated.quantity, 1);
    expect(
      dated.expiryDate!.difference(DateUtils.dateOnly(DateTime.now())).inDays,
      10,
    );
  });

  testWidgets('startExpiryFirstFlow opens the batch expiry session', (
    tester,
  ) async {
    await start(tester, (context) => helper.startExpiryFirstFlow(context));

    expect(find.byType(BatchExpiryView), findsOneWidget);
    expect(harness.repository.writes, 0);
  });
}
