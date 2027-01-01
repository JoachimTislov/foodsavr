import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../models/mode_switcher_preferences.dart';
import '../../utils/custom_mode_icons.dart';
import 'settings_icon.dart';
import 'settings_row_subtitle.dart';
import 'settings_row_title.dart';

/// One predefined mode in the Settings Mode switcher card.
class ModeConfigRow extends StatelessWidget {
  final String modeId;
  final bool enabled;
  final bool pinned;
  final bool soleMode;
  final bool moduleOff;
  final bool showReorder;
  final bool canMoveUp;
  final bool canMoveDown;
  final ValueChanged<bool>? onToggle;
  final VoidCallback? onMoveUp;
  final VoidCallback? onMoveDown;
  final VoidCallback? onEnableModule;

  const ModeConfigRow({
    super.key,
    required this.modeId,
    required this.enabled,
    this.pinned = false,
    this.soleMode = false,
    this.moduleOff = false,
    this.showReorder = false,
    this.canMoveUp = false,
    this.canMoveDown = false,
    this.onToggle,
    this.onMoveUp,
    this.onMoveDown,
    this.onEnableModule,
  });

  static (String, IconData) labelOf(String modeId) => switch (modeId) {
    ShellModeIds.dashboard => (
      'settings.modeSwitcher.dashboard'.tr(),
      Icons.home_outlined,
    ),
    ShellModeIds.shopping => (
      'settings.modeSwitcher.shopping'.tr(),
      Icons.shopping_cart_outlined,
    ),
    ShellModeIds.expiry => (
      'settings.modeSwitcher.expiry'.tr(),
      Icons.schedule,
    ),
    ShellModeIds.inventory => (
      'settings.modeSwitcher.inventory'.tr(),
      Icons.inventory_2_outlined,
    ),
    ShellModeIds.products => (
      'settings.modeSwitcher.products'.tr(),
      Icons.widgets_outlined,
    ),
    ShellModeIds.activity => (
      'settings.modeSwitcher.activity'.tr(),
      Icons.history,
    ),
    ShellModeIds.catalog => (
      'settings.modeSwitcher.catalog'.tr(),
      Icons.public_outlined,
    ),
    _ => (modeId, Icons.circle_outlined),
  };

  static String subtitleOf(
    String modeId, {
    required bool pinned,
    required bool soleMode,
    required bool moduleOff,
    required bool enabled,
  }) {
    if (moduleOff) return 'settings.modeSwitcher.moduleOffHelp'.tr();
    if (pinned) return 'settings.modeSwitcher.dashboardHelp'.tr();
    if (soleMode) return 'settings.modeSwitcher.soleModeHelp'.tr();
    if (!enabled) return 'settings.modeSwitcher.offHelp'.tr();
    return switch (modeId) {
      ShellModeIds.shopping => 'settings.modeSwitcher.shoppingHelp'.tr(),
      ShellModeIds.expiry => 'settings.modeSwitcher.expiryHelp'.tr(),
      ShellModeIds.inventory => 'settings.modeSwitcher.inventoryHelp'.tr(),
      ShellModeIds.products => 'settings.modeSwitcher.productsHelp'.tr(),
      ShellModeIds.activity => 'settings.modeSwitcher.activityHelp'.tr(),
      ShellModeIds.catalog => 'settings.modeSwitcher.catalogHelp'.tr(),
      _ => '',
    };
  }

  @override
  Widget build(BuildContext context) {
    context.locale;
    final (label, icon) = labelOf(modeId);
    final locked = pinned || soleMode;
    final badge = moduleOff
        ? 'settings.modeSwitcher.moduleOff'.tr()
        : pinned
        ? 'settings.modeSwitcher.root'.tr()
        : soleMode
        ? 'settings.modeSwitcher.soleMode'.tr()
        : null;
    return ListTile(
      key: ValueKey('mode-config-$modeId'),
      minVerticalPadding: 12,
      leading: SettingsIcon(icon),
      title: Row(
        children: [
          Icon(
            locked
                ? Icons.lock_outline
                : moduleOff
                ? Icons.visibility_off_outlined
                : Icons.drag_indicator,
            size: 18,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: 8),
          Expanded(child: SettingsRowTitle(label)),
        ],
      ),
      subtitle: SettingsRowSubtitle(
        [
          ?badge,
          subtitleOf(
            modeId,
            pinned: pinned,
            soleMode: soleMode,
            moduleOff: moduleOff,
            enabled: enabled,
          ),
        ].where((part) => part.isNotEmpty).join(' · '),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showReorder && !locked && !moduleOff) ...[
            IconButton(
              tooltip: 'settings.modeSwitcher.moveUp'.tr(
                namedArgs: {'mode': label},
              ),
              onPressed: canMoveUp ? onMoveUp : null,
              icon: const Icon(Icons.arrow_upward),
            ),
            IconButton(
              tooltip: 'settings.modeSwitcher.moveDown'.tr(
                namedArgs: {'mode': label},
              ),
              onPressed: canMoveDown ? onMoveDown : null,
              icon: const Icon(Icons.arrow_downward),
            ),
          ],
          if (moduleOff)
            TextButton(
              onPressed: onEnableModule,
              child: Text('settings.modeSwitcher.enable'.tr()),
            )
          else if (!pinned)
            Switch(
              value: enabled && !moduleOff,
              onChanged: locked ? null : onToggle,
            ),
        ],
      ),
    );
  }
}

/// One custom mode row: name, Custom badge, edit and delete (#1127).
class CustomModeConfigRow extends StatelessWidget {
  final String name;
  final String subtitle;
  final String icon;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final VoidCallback onOpen;

  const CustomModeConfigRow({
    super.key,
    required this.name,
    required this.subtitle,
    required this.icon,
    required this.onEdit,
    required this.onDelete,
    required this.onOpen,
  });

  @override
  Widget build(BuildContext context) {
    context.locale;
    return ListTile(
      onTap: onOpen,
      leading: SettingsIcon(customModeIcon(icon)),
      title: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        runSpacing: 4,
        children: [
          SettingsRowTitle(name),
          Chip(
            visualDensity: VisualDensity.compact,
            label: Text('settings.modeSwitcher.customBadge'.tr()),
          ),
        ],
      ),
      subtitle: SettingsRowSubtitle(subtitle),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: 'settings.modeSwitcher.edit'.tr(),
            onPressed: onEdit,
            icon: const Icon(Icons.edit_outlined),
          ),
          IconButton(
            tooltip: 'settings.modeSwitcher.delete'.tr(),
            onPressed: onDelete,
            icon: const Icon(Icons.delete_outline),
          ),
        ],
      ),
    );
  }
}
