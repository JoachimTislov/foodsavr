import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/controllers/collection_preferences_controller.dart';
import 'package:foodsavr/controllers/preferences_controller.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/models/action_edge.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/camera_preference_service.dart';
import 'package:foodsavr/services/collection_service.dart';
import 'package:foodsavr/widgets/settings/action_edge_section.dart';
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
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    return pumpLocalized(
      tester,
      Scaffold(body: SingleChildScrollView(child: child)),
    );
  }

  testWidgets('choosing leading saves the action edge', (tester) async {
    await pump(tester, const ActionEdgeSettings());
    expect(find.text('Trailing'), findsOneWidget);

    await tester.tap(find.text('Action side'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Leading'));
    await tester.pumpAndSettle();

    expect(preferences.actionEdge, ActionEdge.leading);
    expect(repository.remote['user-1']!.actionEdge, ActionEdge.leading);
    expect(find.text('Leading'), findsOneWidget);
  });

  testWidgets('functionality exposes the action-edge preference', (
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

    expect(find.text('Action side'), findsOneWidget);
    expect(find.byType(ActionEdgeSettings), findsOneWidget);
    expect(find.text('DASHBOARD ACTIONS'), findsOneWidget);
    behavior.dispose();
  });
}
