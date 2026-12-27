import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/controllers/preferences_controller.dart';
import 'package:foodsavr/models/mode_switcher_preferences.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/mode_switcher_preferences.dart';
import 'package:foodsavr/widgets/settings/mode_switcher_section.dart';
import 'package:foodsavr/widgets/settings/show_mode_button_settings.dart';

import '../../helpers/feature_modules.dart';
import '../../helpers/in_memory_preferences_repository.dart';
import 'support.dart';

void main() {
  late PreferencesController preferences;
  late ModeSwitcherService switcher;

  setUp(() async {
    await setUpSettingsWidgetTest();
    preferences = signedInPreferences(InMemoryPreferencesRepository());
    getIt.registerSingleton<PreferencesController>(preferences);
    switcher = ModeSwitcherService(preferences);
    getIt.registerSingleton<ModeSwitcherService>(switcher);
  });

  tearDown(() {
    switcher.dispose();
    preferences.dispose();
  });

  testWidgets('lists predefined modes and pins Dashboard as root', (
    tester,
  ) async {
    await pumpSettingsWidget(tester, const ModeSwitcherSection(), width: 800);
    expect(find.text('MODE SWITCHER'), findsOneWidget);
    expect(find.text('Dashboard'), findsWidgets);
    expect(find.textContaining('Root'), findsOneWidget);
    expect(find.byKey(const ValueKey('mode-config-shopping')), findsOneWidget);
    expect(find.byIcon(Icons.arrow_upward), findsWidgets);
  });

  testWidgets('toggling Shopping off persists and updates the card', (
    tester,
  ) async {
    await pumpSettingsWidget(tester, const ModeSwitcherSection(), width: 800);
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('mode-config-shopping')),
        matching: find.byType(Switch),
      ),
    );
    await tester.pumpAndSettle();
    expect(switcher.preferences.isEnabled(ShellModeIds.shopping), isFalse);
  });

  testWidgets('Show mode button persists immediately', (tester) async {
    await pumpSettingsWidget(tester, const ShowModeButtonSettings());
    expect(switcher.showModeButton, isTrue);
    await tester.tap(find.byKey(const ValueKey('show-mode-button')));
    await tester.pumpAndSettle();
    expect(switcher.showModeButton, isFalse);
  });

  testWidgets('fits a compact window without overflow', (tester) async {
    await pumpSettingsWidget(
      tester,
      const Column(children: [ModeSwitcherSection(), ShowModeButtonSettings()]),
      width: 360,
    );
    expect(tester.takeException(), isNull);
    expect(find.text('MODE SWITCHER'), findsOneWidget);
    expect(find.byKey(const ValueKey('show-mode-button')), findsOneWidget);
  });
}
