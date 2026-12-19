import 'dart:async';

import 'package:firebase_remote_config/firebase_remote_config.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/models/user_preferences_model.dart';
import 'package:foodsavr/services/feature_module_registry.dart';
import 'package:foodsavr/services/feature_module_remote_config.dart';
import 'package:foodsavr/services/feature_module_resolver.dart';
import 'package:foodsavr/platform/feature_modules/feature_module_scope.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';

import '../helpers/feature_modules.dart';
import '../helpers/in_memory_preferences_repository.dart';

class _RemoteConfig extends Mock implements FirebaseRemoteConfig {}

void main() {
  setUpAll(() {
    registerFallbackValue(
      RemoteConfigSettings(
        fetchTimeout: Duration.zero,
        minimumFetchInterval: Duration.zero,
      ),
    );
  });

  late InMemoryPreferencesRepository repository;

  setUp(() => repository = InMemoryPreferencesRepository());

  test('the bundled defaults keep the built modules on', () {
    final preferences = signedInPreferences(repository);
    addTearDown(preferences.dispose);
    final resolver = bundledResolver(preferences);
    addTearDown(resolver.dispose);

    for (final id in FeatureModuleIds.wired) {
      expect(resolver.isEnabled(id), isTrue, reason: id);
    }
  });

  test('switching module_inventory off remotely disables inventory and its '
      'dependents, never inventoryData', () {
    final preferences = signedInPreferences(repository);
    addTearDown(preferences.dispose);
    final resolver = bundledResolver(preferences, off: {'module_inventory'});
    addTearDown(resolver.dispose);

    expect(resolver.isEnabled(FeatureModuleIds.inventory), isFalse);
    expect(resolver.isEnabled(FeatureModuleIds.shoppingLists), isFalse);
    expect(resolver.isEnabled(FeatureModuleIds.barcodeScan), isFalse);
    expect(resolver.isEnabled(FeatureModuleIds.receiptScan), isFalse);
    expect(resolver.isEnabled(FeatureModuleIds.expiryTracking), isFalse);
    expect(resolver.isEnabled(FeatureModuleIds.activity), isFalse);
    expect(resolver.isEnabled(FeatureModuleIds.basicInsights), isFalse);
    // Access to one's own data is never switched off (ADR 0008).
    expect(resolver.isEnabled(FeatureModuleIds.inventoryData), isTrue);
  });

  test('a module switched off in Remote Config goes off in the running app, '
      'with its dependents', () async {
    final bundled = bundledCatalog();
    final catalog = FeatureModuleRegistry([
      bundled.module(FeatureModuleIds.inventoryData),
      bundled.module(FeatureModuleIds.inventory),
      bundled.module(FeatureModuleIds.expiryTracking),
      bundled.module(FeatureModuleIds.barcodeScan),
      const FeatureModule(
        id: 'reminders',
        dependencies: [FeatureModuleIds.expiryTracking],
        costClass: 'free',
        entitlement: 'standard',
        userHideable: true,
        trialable: false,
        killSwitchable: true,
        remoteConfigKey: 'module_reminders',
        status: 'built',
      ),
    ]);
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
    final preferences = signedInPreferences(repository);
    addTearDown(preferences.dispose);
    final resolver = FeatureModuleResolver(catalog, remote, preferences);
    addTearDown(resolver.dispose);
    await remote.start();
    expect(resolver.isEnabled(FeatureModuleIds.expiryTracking), isTrue);
    expect(resolver.isEnabled('reminders'), isTrue);
    final before = resolver.modules;
    var notified = 0;
    resolver.addListener(() => notified++);

    server['module_expiry_tracking'] = false;
    updates.add(RemoteConfigUpdate({'module_expiry_tracking'}));
    await pumpEventQueue();

    expect(notified, 1);
    expect(resolver.modules, isNot(same(before)));
    expect(resolver.isEnabled(FeatureModuleIds.expiryTracking), isFalse);
    // reminders depends on expiryTracking; built modules elsewhere stay on.
    expect(resolver.isEnabled('reminders'), isFalse);
    expect(resolver.isEnabled(FeatureModuleIds.barcodeScan), isTrue);
  });

  test(
    'hiding a module syncs through the preferences and turns it off',
    () async {
      final preferences = signedInPreferences(repository);
      addTearDown(preferences.dispose);
      final resolver = bundledResolver(preferences);
      addTearDown(resolver.dispose);
      var notified = 0;
      resolver.addListener(() => notified++);

      await resolver.setHidden(FeatureModuleIds.barcodeScan, true);

      expect(resolver.isEnabled(FeatureModuleIds.barcodeScan), isFalse);
      expect(notified, 1);
      expect(repository.saved.last.$2.hiddenModules, {
        FeatureModuleIds.barcodeScan,
      });

      await resolver.setHidden(FeatureModuleIds.barcodeScan, false);

      expect(resolver.isEnabled(FeatureModuleIds.barcodeScan), isTrue);
    },
  );

  test(
    'modules hidden on another device apply when preferences load',
    () async {
      repository.remote['user-1'] = const UserPreferences(
        hiddenModules: {FeatureModuleIds.receiptScan},
      );
      final preferences = signedInPreferences(repository);
      addTearDown(preferences.dispose);
      final resolver = bundledResolver(preferences);
      addTearDown(resolver.dispose);

      await pumpEventQueue();

      expect(resolver.isEnabled(FeatureModuleIds.receiptScan), isFalse);
    },
  );

  test('other preference changes do not notify', () async {
    final preferences = signedInPreferences(repository);
    addTearDown(preferences.dispose);
    final resolver = bundledResolver(preferences);
    addTearDown(resolver.dispose);
    var notified = 0;
    resolver.addListener(() => notified++);

    await preferences.update(
      (current) => current.copyWith(expiringSoonDays: 5),
    );

    expect(notified, 0);
  });

  test('a module the user may not hide cannot be hidden', () {
    final preferences = signedInPreferences(repository);
    addTearDown(preferences.dispose);
    final resolver = bundledResolver(preferences);
    addTearDown(resolver.dispose);

    // inventoryData is never hideable: it is access to one's own data.
    expect(
      () => resolver.setHidden(FeatureModuleIds.inventoryData, true),
      throwsArgumentError,
    );
  });

  testWidgets(
    'FeatureModuleScope rebuilds entry points when resolver updates',
    (tester) async {
      final preferences = signedInPreferences(repository);
      addTearDown(preferences.dispose);
      final resolver = bundledResolver(preferences);
      addTearDown(resolver.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: ListenableBuilder(
            listenable: resolver,
            builder: (context, child) =>
                FeatureModuleScope(modules: resolver.modules, child: child!),
            child: Builder(
              builder: (context) => Text(
                FeatureModuleScope.isEnabled(
                      context,
                      FeatureModuleIds.barcodeScan,
                    )
                    ? 'barcode-on'
                    : 'barcode-off',
              ),
            ),
          ),
        ),
      );

      expect(find.text('barcode-on'), findsOneWidget);

      await resolver.setHidden(FeatureModuleIds.barcodeScan, true);
      await tester.pump();

      expect(find.text('barcode-off'), findsOneWidget);
    },
  );
}
