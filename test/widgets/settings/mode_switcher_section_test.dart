import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/controllers/preferences_controller.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/models/collection_model.dart';
import 'package:foodsavr/models/custom_mode.dart';
import 'package:foodsavr/models/mode_switcher_preferences.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/collection_service.dart';
import 'package:foodsavr/services/mode_switcher_preferences.dart';
import 'package:foodsavr/utils/collection_types.dart';
import 'package:foodsavr/widgets/settings/mode_switcher_section.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/feature_modules.dart';
import '../../helpers/in_memory_preferences_repository.dart';
import 'support.dart';

class _MockAuth extends Mock implements IAuthService {}

class _MockCollections extends Mock implements CollectionService {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late InMemoryPreferencesRepository repository;
  late PreferencesController preferences;
  late ModeSwitcherService switcher;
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
    auth = _MockAuth();
    when(() => auth.getUserId()).thenReturn('user-1');
    collections = _MockCollections();
    when(
      () => collections.getCollectionsForUser(
        'user-1',
        type: CollectionType.inventory,
      ),
    ).thenAnswer(
      (_) async => const [
        Collection(
          id: 'inv-freezer',
          name: 'Freezer',
          productIds: [],
          userId: 'user-1',
        ),
      ],
    );
    when(
      () => collections.getCollectionsForUser(
        'user-1',
        type: CollectionType.shoppingList,
      ),
    ).thenAnswer((_) async => const []);
  });

  tearDown(() {
    switcher.dispose();
    preferences.dispose();
  });

  Future<void> pumpSection(WidgetTester tester, {double width = 800}) {
    return pumpSettingsWidget(
      tester,
      ModeSwitcherSection(
        collections: collections,
        auth: auth,
        logger: Logger(level: Level.off),
      ),
      width: width,
    );
  }

  testWidgets('lists predefined modes and pins Dashboard as root', (
    tester,
  ) async {
    await pumpSection(tester);
    expect(find.text('MODE SWITCHER'), findsOneWidget);
    expect(find.text('Dashboard'), findsWidgets);
    expect(find.textContaining('Root'), findsOneWidget);
    expect(find.byKey(const ValueKey('mode-config-shopping')), findsOneWidget);
    expect(find.byIcon(Icons.arrow_upward), findsWidgets);
  });

  testWidgets('toggling Shopping off persists and updates the card', (
    tester,
  ) async {
    await pumpSection(tester);
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('mode-config-shopping')),
        matching: find.byType(Switch),
      ),
    );
    await tester.pumpAndSettle();
    expect(switcher.preferences.isEnabled(ShellModeIds.shopping), isFalse);
  });

  testWidgets('Show mode button switch in Mode switcher persists', (
    tester,
  ) async {
    await pumpSection(tester);
    // Consolidated into Mode switcher (#1242, #1247), not a separate card.
    expect(switcher.showModeButton, isTrue);
    final toggle = find.byKey(const ValueKey('show-mode-button-switcher'));
    await tester.ensureVisible(toggle);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(switcher.showModeButton, isFalse);
    expect(repository.remote['user-1']!.showModeButton, isFalse);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(switcher.showModeButton, isTrue);
    expect(repository.remote['user-1']!.showModeButton, isTrue);
  });

  testWidgets('fits a compact window without overflow', (tester) async {
    await pumpSection(tester, width: 360);
    expect(tester.takeException(), isNull);
    expect(find.text('MODE SWITCHER'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('show-mode-button-switcher')),
      findsOneWidget,
    );
  });

  testWidgets('creating a custom mode lists it and activates it', (
    tester,
  ) async {
    await pumpSection(tester);
    await tester.ensureVisible(find.text('Add custom mode'));
    await tester.tap(find.text('Add custom mode'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'Freezer stock');
    await tester.pump();
    await tester.ensureVisible(find.text('Freezer'));
    await tester.tap(find.text('Freezer'));
    await tester.ensureVisible(find.text('Add mode'));
    await tester.tap(find.text('Add mode'));
    await tester.pumpAndSettle();

    expect(find.text('Freezer stock'), findsOneWidget);
    expect(switcher.customModes, hasLength(1));
    expect(switcher.currentCustomModeName, 'Freezer stock');
  });

  testWidgets('caps custom modes at 3', (tester) async {
    for (final name in ['One', 'Two', 'Three']) {
      await switcher.addCustomMode(
        name: name,
        baseView: CustomModeBaseView.inventory,
      );
    }
    await pumpSection(tester);
    expect(find.text('Add custom mode (3 of 3)'), findsOneWidget);
    final tile = tester.widget<ListTile>(
      find.widgetWithText(ListTile, 'Add custom mode (3 of 3)'),
    );
    expect(tile.enabled, isFalse);
  });

  testWidgets('delete offers undo', (tester) async {
    await switcher.addCustomMode(
      name: 'Freezer stock',
      baseView: CustomModeBaseView.inventory,
    );
    await pumpSection(tester);
    await tester.ensureVisible(find.byTooltip('Delete'));
    await tester.tap(find.byTooltip('Delete'));
    await tester.pumpAndSettle();

    expect(switcher.customModes, isEmpty);
    expect(find.text('Undo'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(switcher.customModes.single.name, 'Freezer stock');
  });
}
