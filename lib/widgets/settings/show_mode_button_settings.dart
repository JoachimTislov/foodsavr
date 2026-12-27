import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:watch_it/watch_it.dart';

import '../../controllers/preferences_controller.dart';
import 'settings_icon.dart';
import 'settings_row_title.dart';
import 'settings_section.dart';

/// Functionality switch that permanently hides the mode button on compact
/// and medium windows. Modes stay reachable from Settings, dashboard links,
/// and the expanded rail.
class ShowModeButtonSettings extends WatchingWidget {
  const ShowModeButtonSettings({super.key});

  @override
  Widget build(BuildContext context) {
    final preferences = watchIt<PreferencesController>();
    context.locale;
    return SettingsSection(
      title: 'settings.behavior.modeButtonTitle'.tr(),
      children: [
        SwitchListTile(
          key: const ValueKey('show-mode-button'),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          secondary: const SettingsIcon(Icons.swap_vert),
          title: SettingsRowTitle('settings.behavior.showModeButton'.tr()),
          subtitle: Text('settings.behavior.showModeButtonHelp'.tr()),
          value: preferences.showModeButton,
          onChanged: (shown) => _setShown(context, preferences, shown),
        ),
      ],
    );
  }

  void _setShown(
    BuildContext context,
    PreferencesController preferences,
    bool shown,
  ) {
    final messenger = ScaffoldMessenger.of(context);
    preferences.setShowModeButton(shown).catchError((Object _) {
      messenger.showSnackBar(
        SnackBar(content: Text('settings.behavior.syncError'.tr())),
      );
    });
  }
}
