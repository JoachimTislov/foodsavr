import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../services/app_mode_catalog.dart';
import '../../services/app_mode_service.dart';
import 'settings_icon.dart';
import 'settings_row_title.dart';
import 'settings_section.dart';
import 'settings_tile.dart';

/// The Settings > Modes app-mode picker (#952, #1161). Offers the bundled
/// modes plus Custom when the stored UI-surface selection matches no bundled
/// mode. Applying a mode changes presentation only; module APIs stay as the
/// resolver left them (ADR 0008).
class AppModeSection extends StatelessWidget {
  final AppModeService modes;

  const AppModeSection({super.key, required this.modes});

  /// The localized label and icon of a bundled mode.
  static (String, IconData) labelOf(AppMode mode) => switch (mode.id) {
    appModeAll => ('settings.modules.modes.all'.tr(), Icons.apps_outlined),
    'expiry' => (
      'settings.modules.modes.expiry'.tr(),
      Icons.event_busy_outlined,
    ),
    'shopping' => (
      'settings.modules.modes.shopping'.tr(),
      Icons.shopping_cart_outlined,
    ),
    'scanning' => (
      'settings.modules.modes.scanning'.tr(),
      Icons.qr_code_scanner,
    ),
    'insights' => (
      'settings.modules.modes.insights'.tr(),
      Icons.insights_outlined,
    ),
    'storage' => (
      'settings.modules.modes.storage'.tr(),
      Icons.inventory_2_outlined,
    ),
    'productManagement' => (
      'settings.modules.modes.productManagement'.tr(),
      Icons.category_outlined,
    ),
    _ => (mode.description, Icons.tune_outlined),
  };

  static String descriptionOf(AppMode mode) => switch (mode.id) {
    appModeAll => 'settings.modules.modes.descriptions.all'.tr(),
    'expiry' => 'settings.modules.modes.descriptions.expiry'.tr(),
    'shopping' => 'settings.modules.modes.descriptions.shopping'.tr(),
    'scanning' => 'settings.modules.modes.descriptions.scanning'.tr(),
    'insights' => 'settings.modules.modes.descriptions.insights'.tr(),
    'storage' => 'settings.modules.modes.descriptions.storage'.tr(),
    'productManagement' =>
      'settings.modules.modes.descriptions.productManagement'.tr(),
    _ => mode.description,
  };

  @override
  Widget build(BuildContext context) {
    context.locale;
    return ListenableBuilder(
      listenable: modes,
      builder: (context, _) {
        final current = modes.currentModeId;
        final currentMode = current == appModeCustom
            ? null
            : modes.modes.firstWhere((m) => m.id == current);
        final (label, icon) = currentMode != null
            ? labelOf(currentMode)
            : ('settings.modules.modes.custom'.tr(), Icons.tune_outlined);
        return SettingsSection(
          title: 'settings.sections.modes'.tr(),
          help: 'settings.sections.modesScope'.tr(),
          children: [
            SettingsTile(
              icon: icon,
              title: 'settings.modules.modes.picker'.tr(),
              subtitle: 'settings.modules.modeHelp'.tr(),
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
                if (modes.isCustom || current == appModeCustom) appModeCustom,
              ];
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final id in options)
                    ListTile(
                      leading: SettingsIcon(
                        id == appModeCustom
                            ? Icons.tune_outlined
                            : labelOf(
                                modes.modes.firstWhere((m) => m.id == id),
                              ).$2,
                      ),
                      title: SettingsRowTitle(
                        id == appModeCustom
                            ? 'settings.modules.modes.custom'.tr()
                            : labelOf(
                                modes.modes.firstWhere((m) => m.id == id),
                              ).$1,
                      ),
                      subtitle: id == appModeCustom
                          ? null
                          : Text(
                              descriptionOf(
                                modes.modes.firstWhere((m) => m.id == id),
                              ),
                            ),
                      trailing: current == id ? const Icon(Icons.check) : null,
                      onTap: () {
                        Navigator.pop(context);
                        if (id != appModeCustom) {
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
