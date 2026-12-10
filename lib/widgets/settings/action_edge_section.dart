import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:watch_it/watch_it.dart';

import '../../controllers/preferences_controller.dart';
import '../../models/action_edge.dart';
import 'settings_section.dart';
import 'settings_tile.dart';

/// The functionality preference for which edge action groups dock to (#804).
class ActionEdgeSettings extends WatchingWidget {
  const ActionEdgeSettings({super.key});

  @override
  Widget build(BuildContext context) {
    final preferences = watchIt<PreferencesController>();
    final edge = preferences.actionEdge;
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    context.locale;
    return SettingsSection(
      title: 'settings.behavior.actionsTitle'.tr(),
      children: [
        SettingsTile(
          icon: Icons.align_horizontal_left,
          title: 'settings.behavior.actionEdge'.tr(),
          subtitle: 'settings.behavior.actionEdgeHelp'.tr(),
          trailing: Text(
            actionEdgeLabel(edge),
            style: textTheme.bodyMedium?.copyWith(
              color: colorScheme.primary,
              fontWeight: FontWeight.bold,
            ),
          ),
          onTap: () => _choose(context, preferences),
        ),
      ],
    );
  }

  void _choose(BuildContext context, PreferencesController preferences) {
    final messenger = ScaffoldMessenger.of(context);
    showModalBottomSheet<void>(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final edge in ActionEdge.values)
              ListTile(
                title: Text(actionEdgeLabel(edge)),
                trailing: preferences.actionEdge == edge
                    ? const Icon(Icons.check)
                    : null,
                onTap: () {
                  preferences.setActionEdge(edge).catchError((Object _) {
                    messenger.showSnackBar(
                      SnackBar(
                        content: Text('settings.behavior.syncError'.tr()),
                      ),
                    );
                  });
                  Navigator.pop(context);
                },
              ),
          ],
        ),
      ),
    );
  }
}

String actionEdgeLabel(ActionEdge edge) => switch (edge) {
  ActionEdge.trailing => 'settings.behavior.actionEdgeTrailing'.tr(),
  ActionEdge.leading => 'settings.behavior.actionEdgeLeading'.tr(),
};
