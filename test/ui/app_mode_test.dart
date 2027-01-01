import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/ui/app_mode.dart';

void main() {
  test('v1 modes keep Dashboard first and secondary views last', () {
    expect(shellModes.map((mode) => mode.id), [
      ShellModeId.dashboard,
      ShellModeId.shopping,
      ShellModeId.expiry,
      ShellModeId.inventory,
      ShellModeId.products,
      ShellModeId.activity,
      ShellModeId.catalog,
    ]);
    expect(shellModes.where((mode) => !mode.primary).map((mode) => mode.id), [
      ShellModeId.activity,
      ShellModeId.catalog,
    ]);
  });

  test('AppModeController notifies when the mode changes', () {
    final controller = AppModeController();
    var ticks = 0;
    controller.addListener(() => ticks++);

    controller.select(ShellModeId.inventory);
    controller.select(ShellModeId.inventory);

    expect(controller.mode, ShellModeId.inventory);
    expect(ticks, 1);
    controller.dispose();
  });
}
