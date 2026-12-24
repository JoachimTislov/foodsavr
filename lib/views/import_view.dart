import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:foodsavr/constants/adaptive_layout.dart';
import 'package:foodsavr/constants/material3_config.dart';
import 'package:foodsavr/features/third_party_integration/oauth_controller.dart';
import 'package:foodsavr/features/third_party_integration/widgets/connections_list.dart';
import 'package:foodsavr/injection.dart';
import 'package:foodsavr/platform/feature_modules/feature_module_scope.dart';
import 'package:foodsavr/models/dashboard_insights.dart';
import 'package:foodsavr/services/feature_module_registry.dart';
import 'package:foodsavr/utils/dashboard_actions.dart';
import 'package:foodsavr/widgets/collection/quick_import_shopping_dialog.dart';
import 'package:foodsavr/widgets/common/content_constraint.dart';
import 'package:go_router/go_router.dart';

/// Intake Import surface: every way into the app, including grocery stores.
class ImportView extends StatelessWidget {
  const ImportView({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text('importView.title'.tr())),
      body: ContentConstraint(
        maxWidth: AdaptiveLayout.pageMaxWidth,
        child: ListView(
          padding: const EdgeInsets.all(Material3Config.spacing16),
          children: [
            Text(
              'importView.subtitle'.tr(),
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: Material3Config.spacing16),
            if (FeatureModuleScope.isEnabled(
              context,
              FeatureModuleIds.receiptScan,
            ))
              ListTile(
                key: const Key('import_receipt_scan'),
                leading: const Icon(Icons.receipt_long),
                title: Text('importView.receiptScan'.tr()),
                onTap: () => getIt<DashboardActions>().run(
                  context,
                  DashboardAction.scanReceipt,
                ),
              ),
            if (FeatureModuleScope.isEnabled(
              context,
              FeatureModuleIds.barcodeScan,
            ))
              ListTile(
                key: const Key('import_barcode_scan'),
                leading: const Icon(Icons.qr_code_scanner),
                title: Text('importView.barcodeScan'.tr()),
                onTap: () => context.push('/barcode-scan'),
              ),
            if (FeatureModuleScope.isEnabled(
              context,
              FeatureModuleIds.shoppingLists,
            ))
              ListTile(
                key: const Key('import_paste_list'),
                leading: const Icon(Icons.playlist_add),
                title: Text('importView.pasteList'.tr()),
                onTap: () => getIt<QuickImportShopping>().show(context),
              ),
            if (FeatureModuleScope.isEnabled(
              context,
              FeatureModuleIds.sharedCatalog,
            ))
              ListTile(
                key: const Key('import_catalog_pick'),
                leading: const Icon(Icons.public_outlined),
                title: Text('importView.catalogPick'.tr()),
                onTap: () => context.go('/dashboard/registry'),
              ),
            if (FeatureModuleScope.isEnabled(
              context,
              FeatureModuleIds.loyaltyCards,
            ))
              ListTile(
                key: const Key('import_loyalty_cards'),
                leading: const Icon(Icons.credit_card_outlined),
                title: Text('loyaltyCards.title'.tr()),
                onTap: () => context.push('/cards'),
              ),
            if (FeatureModuleScope.isEnabled(
                  context,
                  FeatureModuleIds.storePurchaseSync,
                ) &&
                getIt.isRegistered<OAuthController>()) ...[
              const SizedBox(height: Material3Config.spacing16),
              OAuthConnectionsList(controller: getIt<OAuthController>()),
            ],
          ],
        ),
      ),
    );
  }
}
