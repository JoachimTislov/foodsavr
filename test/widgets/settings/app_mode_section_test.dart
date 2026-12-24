import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/controllers/preferences_controller.dart';
import 'package:foodsavr/services/app_mode_catalog.dart';
import 'package:foodsavr/services/app_mode_service.dart';
import 'package:foodsavr/services/feature_module_registry.dart';
import 'package:foodsavr/widgets/settings/app_mode_section.dart';

import '../../helpers/feature_modules.dart';
import '../../helpers/in_memory_preferences_repository.dart';
import 'support.dart';

AppModeCatalog bundledModes() =>
    AppModeCatalog.parse(File(appModeCatalogAsset).readAsStringSync());

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late InMemoryPreferencesRepository repository;
  late PreferencesController preferences;
  late AppModeService modes;

  setUp(() async {
    await setUpSettingsWidgetTest();
    repository = InMemoryPreferencesRepository();
    preferences = signedInPreferences(repository);
    modes = AppModeService(bundledModes(), preferences);
  });

  tearDown(() {
    modes.dispose();
    preferences.dispose();
  });

  Future<void> pumpSection(WidgetTester tester) async {
    await pumpSettingsWidget(tester, AppModeSection(modes: modes));
  }

  testWidgets('lists bundled modes and applies the chosen one', (tester) async {
    await pumpSection(tester);
    expect(find.text('APP MODE'), findsOneWidget);
    expect(find.text('All'), findsOneWidget);

    await tester.tap(find.text('Mode'));
    await tester.pumpAndSettle();

    expect(find.text('Expiry'), findsOneWidget);
    expect(find.text('Shopping'), findsOneWidget);
    expect(find.text('Scanning'), findsOneWidget);
    expect(find.text('Storage'), findsOneWidget);
    expect(find.text('Product management'), findsOneWidget);

    await tester.tap(find.text('Shopping'));
    await tester.pumpAndSettle();

    expect(repository.saved.last.$2.appMode, 'shopping');
    expect(preferences.hiddenModules, isEmpty);
    expect(find.text('Shopping'), findsWidgets);
  });

  testWidgets('shows Custom when the selection matches no bundled mode', (
    tester,
  ) async {
    await modes.applyMode('shopping');
    await modes.setUiSurfaceShown(FeatureModuleIds.barcodeScan, true);
    await pumpSection(tester);

    expect(modes.isCustom, isTrue);
    expect(find.text('Custom'), findsOneWidget);

    await tester.tap(find.text('Mode'));
    await tester.pumpAndSettle();

    expect(find.text('Custom'), findsWidgets);
    expect(find.text('Shopping'), findsOneWidget);
  });
}
