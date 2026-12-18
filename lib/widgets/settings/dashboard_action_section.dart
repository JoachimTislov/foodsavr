import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:watch_it/watch_it.dart';

import '../../controllers/preferences_controller.dart';
import '../../models/dashboard_entry_action.dart';
import 'settings_icon.dart';
import 'settings_row_title.dart';
import 'settings_section.dart';

/// Lets the user choose which optional dashboard actions appear under Quick
/// Actions (#810). Import is not listed: it always stays.
class DashboardActionSettings extends WatchingWidget {
  const DashboardActionSettings({super.key});

  @override
  Widget build(BuildContext context) {
    final preferences = watchIt<PreferencesController>();
    context.locale;
    return SettingsSection(
      title: 'settings.behavior.dashboardActions'.tr(),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Text(
            'settings.behavior.dashboardActionsHelp'.tr(),
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        for (final action in DashboardEntryAction.values)
          SwitchListTile(
            key: ValueKey('dashboard-action-${action.name}'),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
            ),
            secondary: SettingsIcon(_icon(action)),
            title: SettingsRowTitle(_label(action)),
            value: preferences.showsDashboardAction(action),
            onChanged: (shown) =>
                _setShown(context, preferences, action, shown),
          ),
      ],
    );
  }

  void _setShown(
    BuildContext context,
    PreferencesController preferences,
    DashboardEntryAction action,
    bool shown,
  ) {
    final messenger = ScaffoldMessenger.of(context);
    preferences.setDashboardActionShown(action, shown).catchError((Object _) {
      messenger.showSnackBar(
        SnackBar(content: Text('settings.behavior.syncError'.tr())),
      );
    });
  }
}

String _label(DashboardEntryAction action) => switch (action) {
  DashboardEntryAction.scanReceipt => 'receipt.scanShort'.tr(),
  DashboardEntryAction.integrations => 'dashboard.integrations'.tr(),
  DashboardEntryAction.addProduct => 'dashboard.createProduct'.tr(),
  DashboardEntryAction.addExpiry => 'product.add_expiry'.tr(),
  DashboardEntryAction.exportData => 'dashboard.export'.tr(),
  DashboardEntryAction.createShoppingList =>
    'dashboard.createShoppingList'.tr(),
  DashboardEntryAction.createInventory => 'dashboard.createInventory'.tr(),
  DashboardEntryAction.globalProducts => 'dashboard.globalProducts'.tr(),
  DashboardEntryAction.activity => 'activity.title'.tr(),
  DashboardEntryAction.transfer => 'dashboard.transfer'.tr(),
};

IconData _icon(DashboardEntryAction action) => switch (action) {
  DashboardEntryAction.scanReceipt => Icons.receipt_long,
  DashboardEntryAction.integrations => Icons.hub_outlined,
  DashboardEntryAction.addProduct => Icons.add_box_outlined,
  DashboardEntryAction.addExpiry => Icons.event_available_outlined,
  DashboardEntryAction.exportData => Icons.download,
  DashboardEntryAction.createShoppingList => Icons.add_shopping_cart,
  DashboardEntryAction.createInventory => Icons.add_home_outlined,
  DashboardEntryAction.globalProducts => Icons.public_outlined,
  DashboardEntryAction.activity => Icons.history,
  DashboardEntryAction.transfer => Icons.move_up,
};
