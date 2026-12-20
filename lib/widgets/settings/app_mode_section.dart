import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../services/app_mode_catalog.dart';
import '../../services/app_mode_service.dart';
import 'settings_icon.dart';
import 'settings_row_title.dart';
import 'settings_section.dart';
import 'settings_tile.dart';

/// The Settings > Functionality app-mode picker (#952). Offers the bundled
/// modes plus Custom when the stored UI-surface selection matches no bundled
/// mode. Applying a mode changes presentation only; module APIs stay as the
/// resolver left them (ADR 0008).
class AppModeSection extends StatelessWidget {
  final AppModeService modes;

  const AppModeSection({super.key, required this.modes});

  /// The localized label and icon of a bundled mode.
  static (String, IconData) labelOf(AppMode mode) => switch (mode.id) {
    appModeAll => ('settings.appMode.all'.tr(), Icons.apps_outlined),
    'expiry' => ('settings.appMode.expiry'.tr(), Icons.event_busy_outlined),
    'shopping' => (
      'settings.appMode.shopping'.tr(),
      Icons.shopping_cart_outlined,
    ),
    'scanning' => ('settings.appMode.scanning'.tr(), Icons.qr_code_scanner),
    'insights' => ('settings.appMode.insights'.tr(), Icons.insights_outlined),
    _ => (mode.description, Icons.tune_outlined),
  };

  @override
  Widget build(BuildContext context) {
    // Rebuilds translated labels when the language changes.
    context.locale;
    return ListenableBuilder(
      listenable: modes,
      builder: (context, _) {
        final current = modes.currentModeId;
        final currentMode = current == 'custom'
            ? null
            : modes.modes.firstWhere((m) => m.id == current);
        final (label, icon) = currentMode != null
            ? labelOf(currentMode)
            : ('settings.appMode.custom'.tr(), Icons.tune_outlined);
        return SettingsSection(
          title: 'settings.appMode.title'.tr(),
          children: [
            SettingsTile(
              icon: icon,
              title: 'settings.appMode.picker'.tr(),
              subtitle: 'settings.appMode.pickerHelp'.tr(),
              trailing: Text(
                label,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: Theme.of(context).colorScheme.primary,
                  fontWeight: FontWeight.bold,
                ),
              ),
              onTap: () => _showModePicker(context),
            ),
          ],
        );
      },
    );
  }

  void _showModePicker(BuildContext context) {
    final messenger = ScaffoldMessenger.of(context);
    showModalBottomSheet<void>(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          child: ListenableBuilder(
            listenable: modes,
            builder: (context, _) {
              final current = modes.currentModeId;
              final options = [
                for (final mode in modes.modes) mode.id,
                if (modes.isCustom || current == 'custom') 'custom',
              ];
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final id in options)
                    ListTile(
                      leading: SettingsIcon(
                        id == 'custom'
                            ? Icons.tune_outlined
                            : labelOf(
                                modes.modes.firstWhere((m) => m.id == id),
                              ).$2,
                      ),
                      title: SettingsRowTitle(
                        id == 'custom'
                            ? 'settings.appMode.custom'.tr()
                            : labelOf(
                                modes.modes.firstWhere((m) => m.id == id),
                              ).$1,
                      ),
                      trailing: current == id ? const Icon(Icons.check) : null,
                      onTap: () {
                        Navigator.pop(context);
                        if (id != 'custom') {
                          modes.applyMode(id).catchError((Object _) {
                            messenger.showSnackBar(
                              SnackBar(
                                content: Text(
                                  'settings.behavior.syncError'.tr(),
                                ),
                              ),
                            );
                          });
                        }
                      },
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
