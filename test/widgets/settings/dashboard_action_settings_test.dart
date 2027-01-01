import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/controllers/collection_preferences_controller.dart';
import 'package:foodsavr/controllers/preferences_controller.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/models/dashboard_entry_action.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/camera_preference_service.dart';
import 'package:foodsavr/services/collection_service.dart';
import 'package:foodsavr/services/feature_module_registry.dart';
import 'package:foodsavr/widgets/common/feature_module_resolver_scope.dart';
import 'package:foodsavr/widgets/settings/dashboard_action_section.dart';
import 'package:foodsavr/widgets/settings/functionality_section.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';

import '../../helpers/feature_modules.dart';
import '../../helpers/in_memory_preferences_repository.dart';
import '../../support/localized_app.dart';

class _Collections extends Mock implements CollectionService {}

class _Auth extends Mock implements IAuthService {}

void main() {
  late InMemoryPreferencesRepository repository;
  late PreferencesController preferences;

  setUpAll(setUpLocalizedApp);

  setUp(() async {
    await getIt.reset();
    repository = InMemoryPreferencesRepository();
    preferences = signedInPreferences(repository);
    getIt.registerSingleton<PreferencesController>(preferences);
  });

  tearDown(() async {
    preferences.dispose();
    await getIt.reset();
  });

  Future<void> pump(WidgetTester tester, Widget child) {
    tester.view.physicalSize = const Size(400, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    return pumpLocalized(
      tester,
      Scaffold(body: SingleChildScrollView(child: child)),
    );
  }

  bool shown(WidgetTester tester, DashboardEntryAction action) => tester
      .widget<SwitchListTile>(
        find.byKey(ValueKey('dashboard-action-${action.name}')),
      )
      .value;

  SwitchListTile tile(WidgetTester tester, DashboardEntryAction action) =>
      tester.widget<SwitchListTile>(
        find.byKey(ValueKey('dashboard-action-${action.name}')),
      );

  testWidgets('optional dashboard actions start on and a toggle is saved', (
    tester,
  ) async {
    await pump(tester, const DashboardActionSettings());

    expect(find.text('DASHBOARD ACTIONS'), findsOneWidget);
    expect(shown(tester, DashboardEntryAction.addProduct), isTrue);
    expect(shown(tester, DashboardEntryAction.activity), isTrue);
    expect(find.text('Import'), findsNothing);
    expect(find.text('Export'), findsNothing);
    expect(find.text('New Shopping List'), findsNothing);
    expect(find.text('New Inventory'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('dashboard-action-addProduct')));
    await tester.pumpAndSettle();

    expect(shown(tester, DashboardEntryAction.addProduct), isFalse);
    expect(
      preferences.showsDashboardAction(DashboardEntryAction.addProduct),
      isFalse,
    );
    expect(
      repository.remote['user-1']!.shownDashboardActions,
      DashboardEntryAction.defaultIds.difference({'addProduct'}),
    );
  });

  testWidgets('functionality exposes the dashboard action toggles', (
    tester,
  ) async {
    final collections = _Collections();
    when(
      () => collections.getCollectionsForUser(any(), type: any(named: 'type')),
    ).thenAnswer((_) async => []);
    final auth = _Auth();
    when(auth.getUserId).thenReturn('user-1');
    final behavior = CollectionPreferencesController(
      preferences,
      collections,
      Logger(level: Level.off),
    );
    getIt.registerSingleton<CollectionPreferencesController>(behavior);

    await pump(
      tester,
      FunctionalitySection(
        camera: CameraPreferenceService(),
        logger: Logger(level: Level.off),
        collections: collections,
        auth: auth,
      ),
    );

    expect(find.byType(DashboardActionSettings), findsOneWidget);
    expect(find.text('DASHBOARD ACTIONS'), findsOneWidget);
    behavior.dispose();
  });

  testWidgets(
    'an action whose module is hidden is disabled and shown off, and the '
    'stored choice returns when the module does (#1247)',
    (tester) async {
      final resolver = bundledResolver(preferences);
      addTearDown(resolver.dispose);
      await resolver.setHidden(FeatureModuleIds.receiptScan, true);

      await pump(
        tester,
        FeatureModuleResolverScope(
          resolver: resolver,
          child: const DashboardActionSettings(),
        ),
      );

      // Matches what the dashboard offers: the gated action is off and
      // disabled, with an explanation; an action on another module stays
      // editable.
      final scan = tile(tester, DashboardEntryAction.scanReceipt);
      expect(scan.value, isFalse);
      expect(scan.onChanged, isNull);
      expect(scan.subtitle, isA<Text>());
      expect(
        tile(tester, DashboardEntryAction.addProduct).onChanged,
        isNotNull,
      );
      expect(tile(tester, DashboardEntryAction.addProduct).value, isTrue);
      // The user's stored choice is kept, not rewritten.
      expect(
        preferences.showsDashboardAction(DashboardEntryAction.scanReceipt),
        isTrue,
      );

      await resolver.setHidden(FeatureModuleIds.receiptScan, false);
      await tester.pumpAndSettle();

      final restored = tile(tester, DashboardEntryAction.scanReceipt);
      expect(restored.onChanged, isNotNull);
      expect(restored.value, isTrue);
      expect(restored.subtitle, isNull);
    },
  );

  testWidgets('every module-gated action maps to its dashboard gate', (
    tester,
  ) async {
    // DashboardEntryPoints offers each action only when its module is
    // available; the settings gate must match it exactly.
    expect(
      DashboardActionSettings.moduleFor(DashboardEntryAction.scanReceipt),
      FeatureModuleIds.receiptScan,
    );
    expect(
      DashboardActionSettings.moduleFor(DashboardEntryAction.activity),
      FeatureModuleIds.activity,
    );
    expect(
      DashboardActionSettings.moduleFor(DashboardEntryAction.globalProducts),
      FeatureModuleIds.sharedCatalog,
    );
    expect(
      DashboardActionSettings.moduleFor(DashboardEntryAction.transfer),
      FeatureModuleIds.transfers,
    );
    expect(
      DashboardActionSettings.moduleFor(DashboardEntryAction.addProduct),
      FeatureModuleIds.inventory,
    );
    expect(
      DashboardActionSettings.moduleFor(DashboardEntryAction.addExpiry),
      FeatureModuleIds.expiryTracking,
    );
    expect(
      DashboardActionSettings.moduleFor(DashboardEntryAction.integrations),
      FeatureModuleIds.storePurchaseSync,
    );
    // Every remaining action is module-gated; none maps to null.
    for (final action in DashboardEntryAction.values) {
      expect(DashboardActionSettings.moduleFor(action), isA<String>());
    }
  });
}
