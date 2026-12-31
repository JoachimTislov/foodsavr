import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/controllers/preferences_controller.dart';
import 'package:foodsavr/services/app_mode_catalog.dart';
import 'package:foodsavr/services/app_mode_service.dart';
import 'package:foodsavr/services/feature_module_registry.dart';

import '../helpers/feature_modules.dart';
import '../helpers/in_memory_preferences_repository.dart';

AppModeCatalog bundledModes() =>
    AppModeCatalog.parse(File(appModeCatalogAsset).readAsStringSync());

void main() {
  late InMemoryPreferencesRepository repository;

  setUp(() => repository = InMemoryPreferencesRepository());

  AppModeService serviceFor(PreferencesController preferences) =>
      AppModeService(bundledModes(), preferences);

  test(
    'the bundled catalog offers every lane L1 mode with documented surfaces',
    () {
      final catalog = bundledModes();
      expect(
        catalog.modes.map((m) => m.id),
        containsAll([
          'all',
          'expiry',
          'shopping',
          'scanning',
          'storage',
          'productManagement',
        ]),
      );
      for (final mode in catalog.modes) {
        expect(mode.uiSurfaces, isNotEmpty, reason: mode.id);
        expect(mode.description, isNotEmpty, reason: mode.id);
      }
      // Dependencies do not implicitly reveal their UI.
      expect(catalog.mode('expiry').uiSurfaces, isNot(contains('inventory')));
      expect(catalog.mode('shopping').uiSurfaces, isNot(contains('inventory')));
      // No bundled mode surfaces a module hidden in production (#1157).
      expect(
        catalog.mode('expiry').uiSurfaces,
        isNot(contains(FeatureModuleIds.basicInsights)),
      );
      expect(
        catalog.mode('storage').uiSurfaces,
        contains(FeatureModuleIds.inventory),
      );
      expect(
        catalog.mode('storage').uiSurfaces,
        isNot(contains(FeatureModuleIds.activity)),
      );
    },
  );

  test('a fresh preference shows every UI surface (the all mode)', () {
    final preferences = signedInPreferences(repository);
    addTearDown(preferences.dispose);
    final service = serviceFor(preferences);
    addTearDown(service.dispose);

    expect(service.currentModeId, 'all');
    expect(service.isCustom, isFalse);
    expect(service.showsUi(FeatureModuleIds.expiryTracking), isTrue);
    expect(service.showsUi(FeatureModuleIds.shoppingLists), isTrue);
  });

  test('applying a bundled mode sets its UI surfaces in one synced update '
      'and never touches hiddenModules', () async {
    final preferences = signedInPreferences(repository);
    addTearDown(preferences.dispose);
    await preferences.setModuleHidden(FeatureModuleIds.activity, true);
    final service = serviceFor(preferences);
    addTearDown(service.dispose);

    await service.applyMode('scanning');

    final stored = repository.saved.last.$2;
    expect(stored.appMode, 'scanning');
    expect(stored.shownModuleUis, {
      FeatureModuleIds.barcodeScan,
      FeatureModuleIds.receiptScan,
    });
    // Capability hiding is a separate field, untouched by the mode.
    expect(stored.hiddenModules, {FeatureModuleIds.activity});
    expect(service.showsUi(FeatureModuleIds.barcodeScan), isTrue);
    expect(service.showsUi(FeatureModuleIds.shoppingLists), isFalse);
    // Loyalty, transfers, and inventory viewing are not catalog surfaces.
    expect(service.showsUi(FeatureModuleIds.loyaltyCards), isTrue);
    expect(service.showsUi(FeatureModuleIds.transfers), isTrue);
    expect(service.showsUi(FeatureModuleIds.inventoryData), isTrue);
  });

  test('applying all clears the explicit surface selection', () async {
    final preferences = signedInPreferences(repository);
    addTearDown(preferences.dispose);
    final service = serviceFor(preferences);
    addTearDown(service.dispose);

    await service.applyMode('expiry');
    await service.applyMode('all');

    expect(preferences.preferences.appMode, 'all');
    expect(preferences.preferences.shownModuleUis, isNull);
    expect(service.showsUi(FeatureModuleIds.expiryTracking), isTrue);
  });

  test(
    'a custom selection is preserved when no bundled mode matches',
    () async {
      final preferences = signedInPreferences(repository);
      addTearDown(preferences.dispose);
      final service = serviceFor(preferences);
      addTearDown(service.dispose);

      await service.applyMode('shopping');
      await service.setUiSurfaceShown(FeatureModuleIds.barcodeScan, true);

      expect(service.currentModeId, appModeCustom);
      expect(service.isCustom, isTrue);
      expect(service.showsUi(FeatureModuleIds.shoppingLists), isTrue);
      expect(service.showsUi(FeatureModuleIds.barcodeScan), isTrue);
      expect(service.showsUi(FeatureModuleIds.receiptScan), isFalse);

      // Re-toggling back into a bundled mode reports that mode again.
      await service.setUiSurfaceShown(FeatureModuleIds.barcodeScan, false);
      expect(service.currentModeId, 'shopping');
    },
  );

  test(
    'hiding one surface from all keeps the other all-mode surfaces',
    () async {
      final preferences = signedInPreferences(repository);
      addTearDown(preferences.dispose);
      final service = serviceFor(preferences);
      addTearDown(service.dispose);

      await service.setUiSurfaceShown(FeatureModuleIds.shoppingLists, false);

      expect(service.showsUi(FeatureModuleIds.shoppingLists), isFalse);
      expect(service.showsUi(FeatureModuleIds.barcodeScan), isTrue);
      expect(service.showsUi(FeatureModuleIds.expiryTracking), isTrue);
      expect(service.isCustom, isTrue);
      expect(preferences.hiddenModules, isEmpty);
    },
  );

  test('a mode changes UI visibility only: resolver and API availability are '
      'unchanged', () async {
    final preferences = signedInPreferences(repository);
    addTearDown(preferences.dispose);
    final resolver = bundledResolver(preferences);
    addTearDown(resolver.dispose);
    final service = serviceFor(preferences);
    addTearDown(service.dispose);

    await service.applyMode('expiry');

    // The mode hides the shopping UI...
    expect(service.showsUi(FeatureModuleIds.shoppingLists), isFalse);
    // ...but the module API stays enabled and usable by other modules.
    expect(resolver.isEnabled(FeatureModuleIds.shoppingLists), isTrue);
    expect(resolver.isEnabled(FeatureModuleIds.expiryTracking), isTrue);
    expect(preferences.hiddenModules, isEmpty);
  });
}
