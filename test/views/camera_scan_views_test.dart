import 'dart:async';
import 'dart:io';

import 'package:firebase_remote_config/firebase_remote_config.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/platform/feature_modules/feature_module_scope.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/camera_permission_service.dart';
import 'package:foodsavr/services/feature_module_registry.dart';
import 'package:foodsavr/services/feature_module_remote_config.dart';
import 'package:foodsavr/services/feature_module_resolver.dart';
import 'package:foodsavr/views/expiry_scan_view.dart';
import 'package:foodsavr/views/receipt_scan_view.dart';
import 'package:foodsavr/widgets/common/adaptive_sheet.dart';
import 'package:foodsavr/widgets/common/feature_module_resolver_scope.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';

import '../helpers/feature_modules.dart';
import '../helpers/in_memory_preferences_repository.dart';
import '../support/add_product_harness.dart';
import '../support/localized_app.dart';

class _RemoteConfig extends Mock implements FirebaseRemoteConfig {}

void main() {
  late AddProductHarness harness;
  Object? result;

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
    result = null;
  });
  tearDown(() => getIt.reset());

  // No live scanning here, as in a browser.
  final unsupported = TargetPlatformVariant.only(TargetPlatform.linux);
  final android = TargetPlatformVariant.only(TargetPlatform.android);

  Future<void> open(WidgetTester tester, Widget view) async {
    harness.useTallWindow(tester);
    await pumpLocalized(
      tester,
      Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              result = await Navigator.of(
                context,
              ).push<Object>(MaterialPageRoute(builder: (_) => view));
            },
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  Future<void> press(WidgetTester tester, String label) async {
    await tester.tap(find.text(label));
    await tester.pumpAndSettle();
  }

  final views = <String, Widget Function()>{
    'expiry': () => const ExpiryScanView(),
    'receipt': () => const ReceiptScanView(userId: 'user'),
  };

  for (final MapEntry(key: name, value: view) in views.entries) {
    testWidgets('$name: insecureContext omits retry and offers fallback', (
      tester,
    ) async {
      harness.camera.current = CameraAccessStatus.insecureContext;

      await open(tester, view());
      expect(find.text('Secure connection required'), findsOneWidget);
      expect(find.text('Try Again'), findsNothing);
      expect(harness.camera.requests, 0);
      expect(tester.takeException(), isNull);
    }, variant: unsupported);

    testWidgets(
      '$name: denied retries and lands on unsupported without retry',
      (tester) async {
        harness.camera.current = CameraAccessStatus.denied;

        await open(tester, view());
        expect(find.text('Camera permission denied'), findsOneWidget);
        expect(harness.camera.requests, 0);

        // Access granted, but this platform still cannot scan: say so and stop
        // offering a dead retry button.
        harness.camera.answer = CameraAccessStatus.granted;
        await press(tester, 'Try Again');
        expect(find.text('Camera scanning is not available'), findsOneWidget);
        expect(find.text('Try Again'), findsNothing);
        expect(harness.camera.requests, 1);
        expect(tester.takeException(), isNull);
      },
      variant: unsupported,
    );

    testWidgets('$name: a camera turned off can be enabled in place', (
      tester,
    ) async {
      await harness.preference.setEnabled(false);

      await open(tester, view());
      expect(find.text('Camera access is off'), findsOneWidget);

      await press(tester, 'Enable camera');

      expect(await harness.preference.isEnabled(), isTrue);
      expect(find.text('Camera scanning is not available'), findsOneWidget);
    }, variant: unsupported);

    testWidgets('$name: a denied device camera can be retried', (tester) async {
      harness.mockDeviceCamera(tester);

      await open(tester, view());
      expect(find.text('Camera permission denied'), findsOneWidget);
      harness.cameraCalls.clear();
      await press(tester, 'Try Again');

      expect(harness.cameraCalls, contains('create'));
      expect(find.text('Camera permission denied'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }, variant: android);
  }

  testWidgets('expiry: the manual date is returned to the caller', (
    tester,
  ) async {
    await open(tester, const ExpiryScanView());

    await press(tester, 'Enter expiry manually');
    await press(tester, 'OK');

    expect(find.byType(ExpiryScanView), findsNothing);
    expect(result, isA<DateTime>());
  }, variant: unsupported);

  testWidgets('expiry scan does not open while expiry tracking is off', (
    tester,
  ) async {
    final catalog = File(featureModuleCatalogAsset).readAsStringSync();
    await pumpLocalized(
      tester,
      FeatureModuleScope(
        modules: FeatureModuleRegistry.parse(
          catalog,
          remoteEnabled: (key) => key != 'module_expiry_tracking',
        ),
        child: Scaffold(
          body: Builder(
            builder: (context) =>
                TextButton(onPressed: () {}, child: const Text('start')),
          ),
        ),
      ),
    );

    var completed = false;
    final opened = ExpiryScanView.show(tester.element(find.text('start')))
      ..whenComplete(() => completed = true);
    await tester.idle();
    expect(completed, isTrue);
    expect(await opened, isNull);
    expect(find.byType(ExpiryScanView), findsNothing);
    await tester.pump();
    expect(find.byType(ExpiryScanView), findsNothing);
  });

  testWidgets('an open expiry scan closes when expiry tracking turns off', (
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
              onPressed: () => ExpiryScanView.show(context),
              child: const Text('start'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('start'));
    await tester.pumpAndSettle();
    expect(find.byType(ExpiryScanView), findsOneWidget);

    server['module_expiry_tracking'] = false;
    updates.add(RemoteConfigUpdate({'module_expiry_tracking'}));
    await tester.pumpAndSettle();

    expect(find.byType(ExpiryScanView), findsNothing);
  }, variant: unsupported);

  testWidgets('receipt: falls back to adding a product by hand', (
    tester,
  ) async {
    await open(tester, const ReceiptScanView(userId: 'user'));

    await press(tester, 'Add product manually');
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Product Name'),
      'Milk',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Add Product'));
    await tester.pumpAndSettle();

    expect(harness.catalog.personal['user']!.values.single.name, 'Milk');
    expect(find.byType(ReceiptScanView), findsNothing);
    expect(result, isTrue);
  }, variant: unsupported);

  testWidgets('expiry scan opens in a fixed-width dialog on wide screens', (
    tester,
  ) async {
    harness.useTallWindow(tester);
    await pumpLocalized(
      tester,
      Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => ExpiryScanView.show(context),
            child: const Text('start'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('start'));
    await tester.pumpAndSettle();

    expect(find.byType(ExpiryScanView), findsOneWidget);
    expect(find.byType(Dialog), findsOneWidget);
    final surface = find.descendant(
      of: find.byType(Dialog),
      matching: find.byType(Material),
    );
    expect(tester.getSize(surface.first).width, AdaptiveSheet.dialogWidth);
  }, variant: unsupported);

  testWidgets('expiry scan opens full-screen on compact screens', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pumpLocalized(
      tester,
      Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => ExpiryScanView.show(context),
            child: const Text('start'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('start'));
    await tester.pumpAndSettle();

    expect(find.byType(ExpiryScanView), findsOneWidget);
    expect(find.byType(Dialog), findsNothing);
    expect(tester.getSize(find.byType(ExpiryScanView)).width, 390);
  }, variant: unsupported);

  testWidgets('receipt scan opens in a fixed-width dialog on wide screens', (
    tester,
  ) async {
    harness.useTallWindow(tester);
    await pumpLocalized(
      tester,
      Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => ReceiptScanView.show(context, userId: 'user'),
            child: const Text('start'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('start'));
    await tester.pumpAndSettle();

    expect(find.byType(ReceiptScanView), findsOneWidget);
    expect(find.byType(Dialog), findsOneWidget);
    final surface = find.descendant(
      of: find.byType(Dialog),
      matching: find.byType(Material),
    );
    expect(tester.getSize(surface.first).width, AdaptiveSheet.dialogWidth);
  }, variant: unsupported);
}
