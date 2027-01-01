import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../services/app_mode_service.dart';
import '../../services/feature_module_registry.dart';
import '../../services/feature_module_resolver.dart';
import 'settings_icon.dart';
import 'settings_row_title.dart';
import 'settings_section.dart';

/// Lets the user hide the feature modules they do not use (ADR 0008). Lists
/// the modules that are hideable and otherwise available; the choice syncs
/// with the account preferences. Shows nothing when no module qualifies.
///
/// A module whose UI surface the active mode preset hides (#952) stays on
/// here — hiding a module is the account-level switch, the mode is
/// presentation only — but the row says so, so Modules and Modes never read
/// as contradictory (#1247).
class FeatureModulesSection extends StatelessWidget {
  final FeatureModuleResolver resolver;

  /// The active mode preset, when one is wired up; its hidden surfaces are
  /// called out on the rows they affect.
  final AppModeService? modes;

  const FeatureModulesSection({super.key, required this.resolver, this.modes});

  /// The label and icon of a hideable module; null for one without a label,
  /// which is then not offered.
  static (String, IconData)? labelOf(String moduleId) => switch (moduleId) {
    FeatureModuleIds.inventory => (
      'settings.modules.inventory'.tr(),
      Icons.inventory_2_outlined,
    ),
    FeatureModuleIds.barcodeScan => (
      'settings.modules.barcodeScan'.tr(),
      Icons.qr_code_scanner,
    ),
    FeatureModuleIds.sharedCatalog => (
      'settings.modules.sharedCatalog'.tr(),
      Icons.public_outlined,
    ),
    FeatureModuleIds.receiptScan => (
      'settings.modules.receiptScan'.tr(),
      Icons.receipt_long_outlined,
    ),
    FeatureModuleIds.shoppingLists => (
      'settings.modules.shoppingLists'.tr(),
      Icons.shopping_cart_outlined,
    ),
    FeatureModuleIds.activity => (
      'settings.modules.activity'.tr(),
      Icons.history,
    ),
    FeatureModuleIds.basicInsights => (
      'settings.modules.basicInsights'.tr(),
      Icons.insights_outlined,
    ),
    FeatureModuleIds.loyaltyCards => (
      'settings.modules.loyaltyCards'.tr(),
      Icons.credit_card_outlined,
    ),
    _ => null,
  };

  @override
  Widget build(BuildContext context) {
    // Rebuilds translated labels when the language changes, and rows when the
    // active mode preset changes what it hides.
    context.locale;
    final modes = this.modes;
    return ListenableBuilder(
      listenable: modes == null
          ? resolver
          : Listenable.merge([resolver, modes]),
      builder: (context, _) {
        final modules = resolver.modules;
        final offered = [
          for (final module in modules.modules)
            if (modules.isHideable(module.id))
              if (labelOf(module.id) case (final label, final icon))
                (id: module.id, label: label, icon: icon),
        ];
        if (offered.isEmpty) return const SizedBox.shrink();
        return SettingsSection(
          title: 'settings.sections.modules'.tr(),
          help: 'settings.sections.modulesScope'.tr(),
          children: [
            for (final (:id, :label, :icon) in offered)
              SwitchListTile(
                key: ValueKey('module-$id'),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20),
                ),
                secondary: SettingsIcon(icon),
                title: SettingsRowTitle(label),
                // The active mode preset hides this module's UI surface,
                // without the module itself being turned off.
                subtitle:
                    modes != null &&
                        !modules.hidden.contains(id) &&
                        !modes.showsUi(id)
                    ? Text('settings.modules.hiddenByMode'.tr())
                    : null,
                value: !modules.hidden.contains(id),
                // Disabled while a module it depends on is hidden.
                onChanged: modules.hidden.contains(id) || modules.isEnabled(id)
                    ? (shown) => _setHidden(context, id, !shown)
                    : null,
              ),
          ],
        );
      },
    );
  }

  void _setHidden(BuildContext context, String id, bool hidden) {
    final messenger = ScaffoldMessenger.of(context);
    resolver.setHidden(id, hidden).catchError((Object _) {
      messenger.showSnackBar(
        SnackBar(content: Text('settings.behavior.syncError'.tr())),
      );
    });
  }
}
