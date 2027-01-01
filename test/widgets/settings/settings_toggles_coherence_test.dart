import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/controllers/preferences_controller.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/models/collection_model.dart';
import 'package:foodsavr/models/dashboard_entry_action.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/app_mode_catalog.dart';
import 'package:foodsavr/services/app_mode_service.dart';
import 'package:foodsavr/services/collection_service.dart';
import 'package:foodsavr/services/feature_module_registry.dart';
import 'package:foodsavr/services/mode_switcher_preferences.dart';
import 'package:foodsavr/widgets/common/feature_module_resolver_scope.dart';
import 'package:foodsavr/widgets/settings/dashboard_action_section.dart';
import 'package:foodsavr/widgets/settings/feature_modules_section.dart';
import 'package:foodsavr/widgets/settings/mode_switcher_section.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/feature_modules.dart';
import '../../helpers/in_memory_preferences_repository.dart';
import 'support.dart';

class _MockAuth extends Mock implements IAuthService {}

class _MockCollections extends Mock implements CollectionService {}

/// Zero contradictory states across Mode switcher, Modules, Modes, and
/// Dashboard actions (#1247): one preference change is reflected everywhere
/// it has an effect.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late InMemoryPreferencesRepository repository;
  late PreferencesController preferences;
  late ModeSwitcherService switcher;
  late AppModeService modes;
  late _MockAuth auth;
  late _MockCollections collections;

  setUp(() async {
    await setUpSettingsWidgetTest();
    SharedPreferences.setMockInitialValues({});
    repository = InMemoryPreferencesRepository();
    preferences = signedInPreferences(repository);
    getIt.registerSingleton<PreferencesController>(preferences);
    switcher = ModeSwitcherService(preferences);
    getIt.registerSingleton<ModeSwitcherService>(switcher);
    modes = AppModeService(
      AppModeCatalog.parse(File(appModeCatalogAsset).readAsStringSync()),
      preferences,
    );
    auth = _MockAuth();
    when(() => auth.getUserId()).thenReturn('user-1');
    collections = _MockCollections();
    when(
      () => collections.getCollectionsForUser(any(), type: any(named: 'type')),
    ).thenAnswer((_) async => const <Collection>[]);
  });

  tearDown(() {
    modes.dispose();
    switcher.dispose();
    preferences.dispose();
  });

  SwitchListTile switchTile(WidgetTester tester, Key key) =>
      tester.widget<SwitchListTile>(find.byKey(key));

  Future<void> pumpSections(WidgetTester tester) {
    final resolver = bundledResolver(preferences);
    addTearDown(resolver.dispose);
    return pumpSettingsWidget(
      tester,
      FeatureModuleResolverScope(
        resolver: resolver,
        appModes: modes,
        child: Column(
          children: [
            ModeSwitcherSection(
              modules: resolver,
              collections: collections,
              auth: auth,
              logger: Logger(level: Level.off),
            ),
            FeatureModulesSection(resolver: resolver, modes: modes),
            const DashboardActionSettings(),
          ],
        ),
      ),
    );
  }

  testWidgets('hiding the Activity module is reflected in the mode '
      'row, the module switch, and the dashboard action', (tester) async {
    await pumpSections(tester);

    // The module and the dashboard action start on (the Activity mode itself
    // is off by default in navigation).
    expect(switchTile(tester, const ValueKey('module-activity')).value, isTrue);
    expect(
      switchTile(tester, const ValueKey('dashboard-action-activity')).value,
      isTrue,
    );

    await preferences.setModuleHidden(FeatureModuleIds.activity, true);
    await tester.pumpAndSettle();

    // Mode switcher row reports the module as off and offers to re-enable.
    expect(find.textContaining('Module off'), findsOneWidget);
    expect(find.text('Enable'), findsOneWidget);
    // Modules switch is off.
    expect(
      switchTile(tester, const ValueKey('module-activity')).value,
      isFalse,
    );
    // Dashboard action switch is off and disabled, with the explanation.
    final action = switchTile(
      tester,
      const ValueKey('dashboard-action-activity'),
    );
    expect(action.value, isFalse);
    expect(action.onChanged, isNull);
    expect(action.subtitle, isA<Text>());
    // Actions on other modules are untouched.
    expect(
      switchTile(tester, const ValueKey('dashboard-action-addProduct')).value,
      isTrue,
    );

    // Re-enabling from the mode row restores every surface at once.
    await tester.ensureVisible(find.text('Enable'));
    await tester.tap(find.text('Enable'));
    await tester.pumpAndSettle();
    expect(preferences.hiddenModules, isEmpty);
    expect(find.textContaining('Module off'), findsNothing);
    expect(switchTile(tester, const ValueKey('module-activity')).value, isTrue);
    final restored = switchTile(
      tester,
      const ValueKey('dashboard-action-activity'),
    );
    expect(restored.value, isTrue);
    expect(restored.onChanged, isNotNull);
  });

  testWidgets('a mode preset hides module surfaces and their dashboard '
      'actions without turning modules off', (tester) async {
    await pumpSections(tester);

    await modes.applyMode('shopping');
    await tester.pumpAndSettle();

    // Modules stay on (the preset is presentation only) but say why their
    // surface is gone.
    final inventory = switchTile(tester, const ValueKey('module-inventory'));
    expect(inventory.value, isTrue);
    expect(
      find.text('Its interface is hidden by the active mode preset (Modes).'),
      findsWidgets,
    );
    // Dashboard actions gated by those surfaces are off and disabled.
    final addProduct = switchTile(
      tester,
      const ValueKey('dashboard-action-addProduct'),
    );
    expect(addProduct.value, isFalse);
    expect(addProduct.onChanged, isNull);
    final scanReceipt = switchTile(
      tester,
      const ValueKey('dashboard-action-scanReceipt'),
    );
    expect(scanReceipt.value, isFalse);
    expect(scanReceipt.onChanged, isNull);
    // Actions on surfaces the preset shows stay fully on.
    expect(
      switchTile(tester, const ValueKey('dashboard-action-activity')).value,
      isTrue,
    );

    await modes.applyMode('all');
    await tester.pumpAndSettle();
    expect(
      find.text('Its interface is hidden by the active mode preset (Modes).'),
      findsNothing,
    );
    expect(
      switchTile(tester, const ValueKey('dashboard-action-addProduct')).value,
      isTrue,
    );
  });

  testWidgets('the mode button toggle sits in Mode switcher and persists '
      'through the single preference source', (tester) async {
    await pumpSections(tester);
    final toggle = find.byKey(const ValueKey('show-mode-button-switcher'));
    expect(toggle, findsOneWidget);
    expect(switcher.showModeButton, isTrue);

    await tester.ensureVisible(toggle);
    await tester.tap(toggle);
    await tester.pumpAndSettle();

    expect(switcher.showModeButton, isFalse);
    expect(preferences.showModeButton, isFalse);
    expect(repository.remote['user-1']!.showModeButton, isFalse);
    expect(
      repository.remote['user-1']!.shownDashboardActions,
      isNull,
      reason: 'toggling the mode button must not touch dashboard actions',
    );
  });

  test('every dashboard action maps to its gating module', () {
    for (final action in DashboardEntryAction.values) {
      expect(DashboardActionSettings.moduleFor(action), isA<String>());
    }
  });
}
