import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../constants/material3_config.dart';
import '../../utils/app_locales.dart';
import '../../utils/theme_notifier.dart';

/// Language, theme and sign-out controls on the rail's bottom task bar
/// (feedback #21). [extended] mirrors the surrounding rail width: a
/// horizontal bar across the 256px extended rail, a centered vertical stack
/// aligned with the 80px collapsed rail's icons (#1243).
class SettingsTaskBar extends StatelessWidget {
  final ThemeNotifier themeNotifier;
  final void Function(BuildContext context) onSignOut;

  /// Wide bar styling for the extended rail; compact styling otherwise.
  final bool extended;

  const SettingsTaskBar({
    super.key,
    required this.themeNotifier,
    required this.onSignOut,
    this.extended = false,
  });

  @override
  Widget build(BuildContext context) {
    final code = context.locale.languageCode;
    final next = code == nbLocale.languageCode ? enLocale : nbLocale;
    final controls = <Widget>[
      IconButton(
        tooltip: 'settings.taskBar.switchLanguage'.tr(),
        onPressed: () => context.setLocale(next),
        // The letters are the visible code. Leaving them in the semantics
        // tree makes the button "Switch language EN", which hides it from
        // an exact "Switch language" name (#845).
        icon: ExcludeSemantics(
          child: Text(
            code == nbLocale.languageCode ? 'NO' : 'EN',
            style: Theme.of(context).textTheme.labelLarge,
          ),
        ),
      ),
      ListenableBuilder(
        listenable: themeNotifier,
        builder: (context, _) {
          final mode = themeNotifier.themeMode;
          final nextMode = switch (mode) {
            ThemeMode.light => ThemeMode.system,
            ThemeMode.system => ThemeMode.dark,
            ThemeMode.dark => ThemeMode.light,
          };
          final (icon, label) = switch (mode) {
            ThemeMode.light => (Icons.light_mode, 'settings.themes.light'.tr()),
            ThemeMode.system => (
              Icons.brightness_auto,
              'settings.themes.system'.tr(),
            ),
            ThemeMode.dark => (Icons.dark_mode, 'settings.themes.dark'.tr()),
          };
          return IconButton(
            tooltip: label,
            onPressed: () => themeNotifier.setTheme(nextMode),
            icon: Icon(icon),
          );
        },
      ),
      IconButton(
        tooltip: 'settings.logout'.tr(),
        onPressed: () => onSignOut(context),
        icon: const Icon(Icons.logout),
      ),
    ];
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Divider(height: Material3Config.spacing16),
        const SizedBox(height: Material3Config.spacing8),
        if (extended)
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: controls,
          )
        else
          Column(
            mainAxisSize: MainAxisSize.min,
            spacing: Material3Config.spacing8,
            children: controls,
          ),
        const SizedBox(height: Material3Config.spacing8),
      ],
    );
  }
}
