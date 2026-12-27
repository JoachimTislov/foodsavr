import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:watch_it/watch_it.dart';

import '../../constants/adaptive_layout.dart';
import '../../models/mode_switcher_preferences.dart';
import '../../platform/feature_modules/feature_module_scope.dart';
import '../../services/feature_module_resolver.dart';
import '../../services/mode_switcher_preferences.dart';
import 'mode_config_row.dart';
import 'segmented_pill.dart';
import 'settings_action_row.dart';
import 'settings_section.dart';

/// Inline Settings card for predefined mode order, enable flags, FAB edge,
/// and start mode (#1126).
class ModeSwitcherSection extends WatchingWidget {
  final FeatureModuleResolver? modules;

  const ModeSwitcherSection({super.key, this.modules});

  @override
  Widget build(BuildContext context) {
    final switcher = watchIt<ModeSwitcherService>();
    context.locale;
    final prefs = switcher.preferences;
    final width = MediaQuery.sizeOf(context).width;
    final showReorder = !WindowSize.fromWidth(width).isCompact;
    final rows = [
      for (final id in prefs.order)
        if (ShellModeIds.predefined.contains(id)) id,
    ];
    final active = prefs.activeModes;
    final sole = active.length == 1 ? active.single : null;

    bool moduleOff(String id) {
      final module = ModeSwitcherService.moduleFor(id);
      if (module == null) return false;
      return !FeatureModuleScope.offersUi(context, module);
    }

    void sync(Future<void> update) {
      final messenger = ScaffoldMessenger.of(context);
      update.catchError((Object _) {
        messenger.showSnackBar(
          SnackBar(content: Text('settings.behavior.syncError'.tr())),
        );
      });
    }

    Widget row(String id) => ModeConfigRow(
      modeId: id,
      enabled: prefs.isEnabled(id),
      pinned: id == ShellModeIds.dashboard && prefs.pinsDashboard,
      soleMode: id == sole,
      moduleOff: moduleOff(id),
      showReorder: showReorder,
      canMoveUp: rows.indexOf(id) > (prefs.pinsDashboard ? 1 : 0),
      canMoveDown:
          rows.contains(id) &&
          rows.indexOf(id) < rows.length - 1 &&
          !(id == ShellModeIds.dashboard && prefs.pinsDashboard),
      onToggle: (shown) => sync(switcher.setEnabled(id, shown)),
      onMoveUp: () => sync(switcher.move(id, -1)),
      onMoveDown: () => sync(switcher.move(id, 1)),
      onEnableModule: () {
        final module = ModeSwitcherService.moduleFor(id);
        final resolver = modules;
        if (module == null || resolver == null) return;
        sync(resolver.setHidden(module, false));
      },
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsSection(
          title: 'settings.modeSwitcher.title'.tr(),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Text(
                'settings.modeSwitcher.help'.tr(),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            if (sole != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(
                  'settings.modeSwitcher.singleModeNotice'.tr(
                    namedArgs: {'mode': ModeConfigRow.labelOf(sole).$1},
                  ),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            if (prefs.pinsDashboard) row(ShellModeIds.dashboard),
            if (showReorder) ...[
              for (final id in rows)
                if (!(id == ShellModeIds.dashboard && prefs.pinsDashboard))
                  row(id),
            ] else
              ReorderableListView(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                onReorderItem: (oldIndex, newIndex) {
                  sync(switcher.reorder(oldIndex, newIndex));
                },
                children: [
                  for (final id in rows)
                    if (!(id == ShellModeIds.dashboard && prefs.pinsDashboard))
                      KeyedSubtree(
                        key: ValueKey('mode-row-$id'),
                        child: row(id),
                      ),
                ],
              ),
          ],
        ),
        const SizedBox(height: 24),
        SettingsSection(
          title: 'settings.modeSwitcher.behaviorTitle'.tr(),
          children: [
            SettingsActionRow(
              icon: Icons.swap_horiz,
              title: 'settings.modeSwitcher.fabSide'.tr(),
              subtitle: 'settings.modeSwitcher.fabSideHelp'.tr(),
              action: _FitWidth(
                child: SegmentedPill<ModeFabEdge>(
                  selected: prefs.fabEdge,
                  onSelected: (edge) => sync(switcher.setFabEdge(edge)),
                  segments: [
                    (
                      value: ModeFabEdge.left,
                      label: 'settings.modeSwitcher.fabLeft'.tr(),
                      icon: null,
                      semanticLabel: 'settings.modeSwitcher.fabLeft'.tr(),
                    ),
                    (
                      value: ModeFabEdge.right,
                      label: 'settings.modeSwitcher.fabRight'.tr(),
                      icon: null,
                      semanticLabel: 'settings.modeSwitcher.fabRight'.tr(),
                    ),
                  ],
                ),
              ),
            ),
            SettingsActionRow(
              icon: Icons.flag_outlined,
              title: 'settings.modeSwitcher.startOn'.tr(),
              subtitle: 'settings.modeSwitcher.startHelp'.tr(),
              action: _FitWidth(
                child: SegmentedPill<ModeStart>(
                  selected: prefs.start,
                  onSelected: (start) => sync(switcher.setStart(start)),
                  segments: [
                    (
                      value: ModeStart.dashboard,
                      label: 'settings.modeSwitcher.startDashboard'.tr(),
                      icon: null,
                      semanticLabel: 'settings.modeSwitcher.startDashboard'
                          .tr(),
                    ),
                    (
                      value: ModeStart.lastUsed,
                      label: 'settings.modeSwitcher.startLastUsed'.tr(),
                      icon: null,
                      semanticLabel: 'settings.modeSwitcher.startLastUsed'.tr(),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// Scales [child] down when the parent width is bounded and too narrow.
class _FitWidth extends StatelessWidget {
  final Widget child;

  const _FitWidth({required this.child});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (!constraints.hasBoundedWidth) return child;
        return FittedBox(
          fit: BoxFit.scaleDown,
          alignment: AlignmentDirectional.centerStart,
          child: child,
        );
      },
    );
  }
}
