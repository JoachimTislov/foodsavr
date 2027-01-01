import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/controllers/collection_preferences_controller.dart';
import 'package:foodsavr/controllers/preferences_controller.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/models/dashboard_entry_action.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/camera_preference_service.dart';
import 'package:foodsavr/services/collection_service.dart';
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
}
