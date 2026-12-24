import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/controllers/preferences_controller.dart';
import 'package:foodsavr/platform/feature_modules/feature_module_scope.dart';
import 'package:foodsavr/services/app_mode_service.dart';
import 'package:foodsavr/services/feature_module_registry.dart';

import '../helpers/feature_modules.dart';
import '../helpers/in_memory_preferences_repository.dart';
import 'dart:io';

import 'package:foodsavr/services/app_mode_catalog.dart';

AppModeCatalog bundledModes() =>
    AppModeCatalog.parse(File(appModeCatalogAsset).readAsStringSync());

void main() {
  late PreferencesController preferences;
  late AppModeService modes;
  late FeatureModuleRegistry modules;

  setUp(() {
    final repository = InMemoryPreferencesRepository();
    preferences = signedInPreferences(repository);
    modes = AppModeService(bundledModes(), preferences);
    modules = bundledResolver(preferences).modules;
  });

  tearDown(() {
    modes.dispose();
    preferences.dispose();
  });

  testWidgets(
    'showsUi follows app mode while isEnabled stays on the resolver',
    (tester) async {
      await modes.applyMode('shopping');

      await tester.pumpWidget(
        MaterialApp(
          home: FeatureModuleScope(
            modules: modules,
            appModes: modes,
            child: Builder(
              builder: (context) {
                return Text(
                  FeatureModuleScope.isEnabled(
                        context,
                        FeatureModuleIds.shoppingLists,
                      )
                      ? 'api-on'
                      : 'api-off',
                );
              },
            ),
          ),
        ),
      );
      expect(find.text('api-on'), findsOneWidget);

      await tester.pumpWidget(
        MaterialApp(
          home: FeatureModuleScope(
            modules: modules,
            appModes: modes,
            child: Builder(
              builder: (context) {
                return Text(
                  FeatureModuleScope.showsUi(
                        context,
                        FeatureModuleIds.barcodeScan,
                      )
                      ? 'ui-on'
                      : 'ui-off',
                );
              },
            ),
          ),
        ),
      );
      expect(find.text('ui-off'), findsOneWidget);
      expect(modes.showsUi(FeatureModuleIds.shoppingLists), isTrue);
      expect(modules.isEnabled(FeatureModuleIds.shoppingLists), isTrue);
    },
  );

  testWidgets(
    'shopping mode keeps loyalty cards visible because they are not a mode surface',
    (tester) async {
      await modes.applyMode('shopping');

      await tester.pumpWidget(
        MaterialApp(
          home: FeatureModuleScope(
            modules: modules,
            appModes: modes,
            child: Builder(
              builder: (context) {
                return Text(
                  FeatureModuleScope.offersUi(
                        context,
                        FeatureModuleIds.loyaltyCards,
                      )
                      ? 'loyalty-on'
                      : 'loyalty-off',
                );
              },
            ),
          ),
        ),
      );
      expect(find.text('loyalty-on'), findsOneWidget);
    },
  );
}
