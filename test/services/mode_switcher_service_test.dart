import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/controllers/preferences_controller.dart';
import 'package:foodsavr/models/mode_switcher_preferences.dart';
import 'package:foodsavr/services/feature_module_registry.dart';
import 'package:foodsavr/services/mode_switcher_preferences.dart';

import '../helpers/feature_modules.dart';
import '../helpers/in_memory_preferences_repository.dart';

void main() {
  late PreferencesController preferences;
  late ModeSwitcherService switcher;

  setUp(() {
    preferences = signedInPreferences(InMemoryPreferencesRepository());
    switcher = ModeSwitcherService(preferences);
  });

  tearDown(() {
    switcher.dispose();
    preferences.dispose();
  });

  test('persists enable, order, and Show mode button', () async {
    await switcher.setEnabled(ShellModeIds.shopping, false);
    await switcher.move(ShellModeIds.inventory, -1);
    await switcher.setShowModeButton(false);

    expect(switcher.preferences.isEnabled(ShellModeIds.shopping), isFalse);
    expect(switcher.showModeButton, isFalse);
    expect(switcher.navigationModes(), [
      ShellModeIds.dashboard,
      ShellModeIds.inventory,
    ]);
  });

  test('navigation modes follow current shell destinations', () {
    expect(switcher.navigationModes(), [
      ShellModeIds.dashboard,
      ShellModeIds.shopping,
      ShellModeIds.inventory,
    ]);
  });

  test('a module that is off drops out of visible modes', () {
    expect(
      switcher.visibleModes(
        offersUi: (module) => module != FeatureModuleIds.shoppingLists,
      ),
      [ShellModeIds.dashboard, ShellModeIds.expiry, ShellModeIds.inventory],
    );
  });
}
