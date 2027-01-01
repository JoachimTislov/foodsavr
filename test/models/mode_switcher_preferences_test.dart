import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/models/mode_switcher_preferences.dart';
import 'package:foodsavr/models/user_preferences_model.dart';

void main() {
  group('ModeSwitcherPreferences', () {
    test('defaults pin Dashboard and dock FAB on the right', () {
      const prefs = ModeSwitcherPreferences();
      expect(prefs.activeModes, [
        ShellModeIds.dashboard,
        ShellModeIds.shopping,
        ShellModeIds.expiry,
        ShellModeIds.inventory,
        ShellModeIds.products,
      ]);
      expect(prefs.pinsDashboard, isTrue);
      expect(prefs.fabEdge, ModeFabEdge.right);
      expect(prefs.start, ModeStart.dashboard);
    });

    test('cannot disable the last remaining mode', () {
      final sole = const ModeSwitcherPreferences()
          .setEnabled(ShellModeIds.shopping, false)
          .setEnabled(ShellModeIds.expiry, false)
          .setEnabled(ShellModeIds.products, false);
      expect(sole.activeModes, [ShellModeIds.inventory]);
      expect(sole.setEnabled(ShellModeIds.inventory, false).activeModes, [
        ShellModeIds.inventory,
      ]);
    });

    test('one remaining non-dashboard mode becomes the sole mode', () {
      final sole = const ModeSwitcherPreferences()
          .setEnabled(ShellModeIds.shopping, false)
          .setEnabled(ShellModeIds.expiry, false)
          .setEnabled(ShellModeIds.products, false);
      expect(sole.activeModes, [ShellModeIds.inventory]);
      expect(sole.pinsDashboard, isFalse);
    });

    test('turning a second mode on restores Dashboard as root', () {
      final restored = const ModeSwitcherPreferences()
          .setEnabled(ShellModeIds.shopping, false)
          .setEnabled(ShellModeIds.expiry, false)
          .setEnabled(ShellModeIds.products, false)
          .setEnabled(ShellModeIds.shopping, true);
      expect(restored.activeModes.first, ShellModeIds.dashboard);
      expect(restored.pinsDashboard, isTrue);
    });

    test('reorder keeps Dashboard in slot 1', () {
      final moved = const ModeSwitcherPreferences().reorder(2, 0);
      expect(moved.activeModes, [
        ShellModeIds.dashboard,
        ShellModeIds.inventory,
        ShellModeIds.shopping,
        ShellModeIds.expiry,
        ShellModeIds.products,
      ]);
    });

    test('JSON round trip and unknown enums fall back', () {
      const prefs = ModeSwitcherPreferences(
        fabEdge: ModeFabEdge.left,
        start: ModeStart.lastUsed,
        lastUsedMode: ShellModeIds.shopping,
      );
      expect(ModeSwitcherPreferences.fromJson(prefs.toJson()), prefs);
      expect(
        ModeSwitcherPreferences.fromJson({'fabEdge': 'top', 'start': 'middle'}),
        const ModeSwitcherPreferences(),
      );
    });
  });

  test('UserPreferences stores mode switcher separately from appMode', () {
    const prefs = UserPreferences(
      appMode: 'expiry',
      showModeButton: false,
      modeSwitcher: ModeSwitcherPreferences(fabEdge: ModeFabEdge.left),
    );
    final json = prefs.toJson();
    expect(json['appMode'], 'expiry');
    expect(json['showModeButton'], isFalse);
    expect(json['modeSwitcher']['fabEdge'], 'left');
    expect(
      UserPreferences.fromJson(json).modeSwitcher.fabEdge,
      ModeFabEdge.left,
    );
    expect(UserPreferences.fromJson(json).showModeButton, isFalse);
    expect(
      UserPreferences.fromJson({}).modeSwitcher,
      ModeSwitcherPreferences.defaults,
    );
  });
}
