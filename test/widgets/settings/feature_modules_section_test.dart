import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/controllers/preferences_controller.dart';
import 'package:foodsavr/models/user_preferences_model.dart';
import 'package:foodsavr/services/app_mode_catalog.dart';
import 'package:foodsavr/services/app_mode_service.dart';
import 'package:foodsavr/services/feature_module_registry.dart';
import 'package:foodsavr/services/feature_module_remote_config.dart';
import 'package:foodsavr/services/feature_module_resolver.dart';
import 'package:foodsavr/widgets/settings/feature_modules_section.dart';
import 'package:logger/logger.dart';

import '../../helpers/feature_modules.dart';
import '../../helpers/in_memory_preferences_repository.dart';
import 'support.dart';

class _FailingPreferencesRepository extends InMemoryPreferencesRepository {
  @override
  Future<void> save(String userId, UserPreferences preferences) async {
    cache[userId] = preferences;
    throw Exception('offline');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late InMemoryPreferencesRepository repository;
  late PreferencesController preferences;

  setUp(() async {
    await setUpSettingsWidgetTest();
    repository = InMemoryPreferencesRepository();
    preferences = signedInPreferences(repository);
  });

  tearDown(() => preferences.dispose());

  bool shown(WidgetTester tester, String id) =>
      tester.widget<SwitchListTile>(find.byKey(ValueKey('module-$id'))).value;

  testWidgets('lists the hideable built modules, shown by default', (
    tester,
  ) async {
    final resolver = bundledResolver(preferences);
    addTearDown(resolver.dispose);
    await pumpSettingsWidget(tester, FeatureModulesSection(resolver: resolver));

    expect(find.text('MODULES'), findsOneWidget);
    expect(find.text('Inventory'), findsOneWidget);
    expect(find.text('Barcode scanning'), findsOneWidget);
    expect(find.text('Shared product catalog'), findsOneWidget);
    expect(find.text('Receipt scanning'), findsOneWidget);
    expect(find.text('Shopping lists'), findsOneWidget);
    expect(find.text('Activity'), findsOneWidget);
    expect(find.text('Insights'), findsOneWidget);
    expect(find.text('Loyalty cards'), findsOneWidget);
    expect(find.byType(SwitchListTile), findsNWidgets(8));
    expect(shown(tester, FeatureModuleIds.barcodeScan), isTrue);
    expect(shown(tester, FeatureModuleIds.inventory), isTrue);
    expect(shown(tester, FeatureModuleIds.sharedCatalog), isTrue);
    expect(shown(tester, FeatureModuleIds.loyaltyCards), isTrue);
  });

  testWidgets('turning a module off hides it and syncs the choice', (
    tester,
  ) async {
    final resolver = bundledResolver(preferences);
    addTearDown(resolver.dispose);
    await pumpSettingsWidget(tester, FeatureModulesSection(resolver: resolver));

    await tester.tap(find.byKey(const ValueKey('module-barcodeScan')));
    await tester.pumpAndSettle();

    expect(shown(tester, FeatureModuleIds.barcodeScan), isFalse);
    expect(resolver.isEnabled(FeatureModuleIds.barcodeScan), isFalse);
    expect(repository.remote['user-1']!.hiddenModules, {
      FeatureModuleIds.barcodeScan,
    });

    await tester.tap(find.byKey(const ValueKey('module-barcodeScan')));
    await tester.pumpAndSettle();

    expect(resolver.isEnabled(FeatureModuleIds.barcodeScan), isTrue);
  });

  testWidgets('shows a snackbar when saving a hidden module fails to sync', (
    tester,
  ) async {
    final failingPrefs = signedInPreferences(_FailingPreferencesRepository());
    addTearDown(failingPrefs.dispose);
    final resolver = bundledResolver(failingPrefs);
    addTearDown(resolver.dispose);
    await pumpSettingsWidget(tester, FeatureModulesSection(resolver: resolver));

    await tester.tap(find.byKey(const ValueKey('module-barcodeScan')));
    await tester.pumpAndSettle();

    expect(
      find.text('Saved on this device only; syncing failed.'),
      findsOneWidget,
    );
  });

  testWidgets('a module switched off remotely is not offered', (tester) async {
    final resolver = bundledResolver(preferences, off: {'module_barcode_scan'});
    addTearDown(resolver.dispose);
    await pumpSettingsWidget(tester, FeatureModulesSection(resolver: resolver));

    expect(find.text('Barcode scanning'), findsNothing);
    expect(find.text('Receipt scanning'), findsOneWidget);
  });

  testWidgets('disables a dependent switch while its dependency is hidden', (
    tester,
  ) async {
    final catalog = FeatureModuleRegistry(const [
      FeatureModule(
        id: FeatureModuleIds.barcodeScan,
        dependencies: [],
        costClass: 'onDevice',
        entitlement: 'standard',
        userHideable: true,
        trialable: false,
        killSwitchable: true,
        remoteConfigKey: 'module_barcode_scan',
        status: 'built',
      ),
      FeatureModule(
        id: FeatureModuleIds.receiptScan,
        dependencies: [FeatureModuleIds.barcodeScan],
        costClass: 'onDevice',
        entitlement: 'standard',
        userHideable: true,
        trialable: false,
        killSwitchable: true,
        remoteConfigKey: 'module_receipt_scan',
        status: 'built',
      ),
    ]);
    final remote = FeatureModuleRemoteConfig(
      null,
      catalog.remoteConfigDefaults(production: false),
      Logger(level: Level.off),
    );
    addTearDown(remote.dispose);
    final resolver = FeatureModuleResolver(catalog, remote, preferences);
    addTearDown(resolver.dispose);

    await pumpSettingsWidget(tester, FeatureModulesSection(resolver: resolver));
    await tester.tap(find.byKey(const ValueKey('module-barcodeScan')));
    await tester.pumpAndSettle();

    final receiptSwitch = tester.widget<SwitchListTile>(
      find.byKey(const ValueKey('module-receiptScan')),
    );
    expect(receiptSwitch.onChanged, isNull);
  });

  testWidgets('shows nothing when no module can be hidden', (tester) async {
    final resolver = bundledResolver(
      preferences,
      off: {
        'module_inventory',
        'module_barcode_scan',
        'module_shared_catalog',
        'module_receipt_scan',
        'module_shopping_lists',
        'module_activity',
        'module_basic_insights',
        'module_loyalty_cards',
      },
    );
    addTearDown(resolver.dispose);
    await pumpSettingsWidget(tester, FeatureModulesSection(resolver: resolver));

    expect(find.text('MODULES'), findsNothing);
  });

  testWidgets(
    'a module hidden only by the active mode preset is annotated, not off (#1247)',
    (tester) async {
      final resolver = bundledResolver(preferences);
      addTearDown(resolver.dispose);
      final modes = AppModeService(
        AppModeCatalog.parse(File(appModeCatalogAsset).readAsStringSync()),
        preferences,
      );
      addTearDown(modes.dispose);
      await modes.applyMode('shopping');
      await pumpSettingsWidget(
        tester,
        FeatureModulesSection(resolver: resolver, modes: modes),
      );

      // Inventory's surface is hidden by the Shopping preset, but the module
      // itself stays on: the row says so instead of contradicting Modes.
      final inventory = tester.widget<SwitchListTile>(
        find.byKey(const ValueKey('module-inventory')),
      );
      expect(inventory.value, isTrue);
      expect(inventory.subtitle, isA<Text>());
      // The preset's own surface (Shopping lists) is not annotated.
      final shopping = tester.widget<SwitchListTile>(
        find.byKey(const ValueKey('module-shoppingLists')),
      );
      expect(shopping.value, isTrue);
      expect(shopping.subtitle, isNull);
      // Inventory, barcode and receipt scanning are hidden by the preset.
      expect(
        find.text('Its interface is hidden by the active mode preset (Modes).'),
        findsNWidgets(3),
      );

      await modes.applyMode('all');
      await tester.pumpAndSettle();
      expect(
        find.text('Its interface is hidden by the active mode preset (Modes).'),
        findsNothing,
      );
    },
  );

  test('every built hideable module has a label in every locale', () {
    final catalog = bundledCatalog();
    for (final locale in ['en', 'nb']) {
      final translations =
          jsonDecode(
                File('assets/translations/$locale.json').readAsStringSync(),
              )
              as Map<String, dynamic>;
      final names =
          (translations['settings'] as Map<String, dynamic>)['modules']
              as Map<String, dynamic>;
      for (final module in catalog.modules) {
        if (!module.isBuilt || !module.userHideable) continue;
        expect(names[module.id], isA<String>(), reason: '$locale ${module.id}');
        expect(
          FeatureModulesSection.labelOf(module.id),
          isNotNull,
          reason: module.id,
        );
      }
    }
  });
}
