import 'package:flutter/widgets.dart';
import 'package:widgetbook/widgetbook.dart';

/// Global `mode` states defined in `design/map.json` and `design/WIDGETBOOK_PLAN.md`.
enum WidgetbookAppMode {
  dashboard('Dashboard', '/dashboard', 0),
  inventory('Inventory', '/my-inventory', 1),
  expiry('Expiry', '/expiry', 1),
  shopping('Shopping', '/shopping-lists', 2),
  activity('Activity', '/activity', 3),
  catalog('Catalog', '/registry', 3),
  freezerStock(
    'Freezer stock (Custom v2)',
    '/my-inventory?location=freezer',
    1,
  );

  const WidgetbookAppMode(this.label, this.routePath, this.branchIndex);

  final String label;
  final String routePath;
  final int branchIndex;
}

/// Exposes the selected global [WidgetbookAppMode] down the Widgetbook tree.
class AppModeScope extends InheritedWidget {
  const AppModeScope({super.key, required this.mode, required super.child});

  final WidgetbookAppMode mode;

  static WidgetbookAppMode of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppModeScope>()?.mode ??
      WidgetbookAppMode.dashboard;

  @override
  bool updateShouldNotify(AppModeScope oldWidget) => mode != oldWidget.mode;
}

/// Global Widgetbook addon for switching the active app mode across stories.
class AppModeAddon extends WidgetbookAddon<WidgetbookAppMode> {
  AppModeAddon() : super(name: 'Global Mode');

  @override
  List<Field> get fields => [
    ObjectDropdownField<WidgetbookAppMode>(
      name: 'mode',
      values: WidgetbookAppMode.values,
      initialValue: WidgetbookAppMode.dashboard,
      labelBuilder: (mode) => mode.label,
    ),
  ];

  @override
  WidgetbookAppMode valueFromQueryGroup(Map<String, String> group) {
    return valueOf<WidgetbookAppMode>('mode', group) ??
        WidgetbookAppMode.dashboard;
  }

  @override
  Widget buildUseCase(
    BuildContext context,
    Widget child,
    WidgetbookAppMode setting,
  ) {
    return AppModeScope(mode: setting, child: child);
  }
}

/// Story-level knob for Shell and Dashboard stories to inspect mode changes
/// directly from the Knobs panel while following [AppModeAddon] by default.
WidgetbookAppMode appModeKnob(
  BuildContext context, {
  WidgetbookAppMode? initialOption,
}) {
  final hasScope =
      context.dependOnInheritedWidgetOfExactType<WidgetbookScope>() != null;
  if (!hasScope) {
    return initialOption ?? AppModeScope.of(context);
  }
  final override = context.knobs.objectOrNull.dropdown<WidgetbookAppMode>(
    label: 'Global mode',
    options: WidgetbookAppMode.values,
    initialOption: initialOption,
    defaultToNull: initialOption == null,
    labelBuilder: (mode) => mode.label,
  );
  return override ?? AppModeScope.of(context);
}
