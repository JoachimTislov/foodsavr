import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:foodsavr/constants/adaptive_layout.dart';
import 'package:foodsavr/constants/material3_config.dart';
import 'package:foodsavr/controllers/store_purchase_sync_controller.dart';
import 'package:foodsavr/features/third_party_integration/oauth_controller.dart';
import 'package:foodsavr/features/third_party_integration/widgets/connections_list.dart';
import 'package:foodsavr/models/dashboard_insights.dart';
import 'package:foodsavr/platform/feature_modules/feature_module_scope.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/camera_capability.dart';
import 'package:foodsavr/services/feature_module_registry.dart';
import 'package:foodsavr/utils/dashboard_actions.dart';
import 'package:foodsavr/widgets/collection/quick_import_shopping_dialog.dart';
import 'package:foodsavr/widgets/common/content_constraint.dart';
import 'package:go_router/go_router.dart';
import 'package:watch_it/watch_it.dart';

/// Intake Import surface: every way into the app, including grocery stores.
class ImportView extends WatchingStatefulWidget {
  const ImportView({super.key, this.isWebOverride});

  @visibleForTesting
  final bool? isWebOverride;

  @override
  State<ImportView> createState() => _ImportViewState();
}

class _ImportViewState extends State<ImportView> {
  /// Scan tiles stay hidden where the platform cannot scan (#1251).
  bool _canScanReceipts = false;
  bool _canScanBarcodes = false;

  @override
  void initState() {
    super.initState();
    getIt<StorePurchaseSyncController>().refreshAvailability();
    final camera = getIt<CameraCapability>();
    camera.canScanReceipts().then((canScan) {
      if (mounted) setState(() => _canScanReceipts = canScan);
    });
    camera.hasCamera().then((canScan) {
      if (mounted) setState(() => _canScanBarcodes = canScan);
    });
  }

  Future<void> _syncPurchases() async {
    final sync = getIt<StorePurchaseSyncController>();
    await sync.syncPurchases();
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    if (sync.error != null) {
      messenger.showSnackBar(
        SnackBar(content: Text('importView.syncPurchasesError'.tr())),
      );
      return;
    }
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          'importView.syncPurchasesDone'.tr(
            namedArgs: {
              'saved': '${sync.lastSavedCount}',
              'review': '${sync.lastReviewCount}',
            },
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final sync = watchIt<StorePurchaseSyncController>();
    final oauthController = getIt.isRegistered<OAuthController>()
        ? getIt<OAuthController>()
        : null;
    final isWeb =
        widget.isWebOverride ?? oauthController?.isWebPlatform ?? kIsWeb;
    final showStoreLinking = isWeb
        ? FeatureModuleScope.offersUi(
            context,
            FeatureModuleIds.storePurchaseSync,
          )
        : (FeatureModuleScope.offersUi(
                context,
                FeatureModuleIds.loyaltyCards,
              ) ||
              FeatureModuleScope.offersUi(
                context,
                FeatureModuleIds.storePurchaseSync,
              ));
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
            if (FeatureModuleScope.offersUi(
                  context,
                  FeatureModuleIds.receiptScan,
                ) &&
                _canScanReceipts)
              ListTile(
                key: const Key('import_receipt_scan'),
                leading: const Icon(Icons.receipt_long),
                title: Text('importView.receiptScan'.tr()),
                onTap: () => getIt<DashboardActions>().run(
                  context,
                  DashboardAction.scanReceipt,
                ),
              ),
            if (FeatureModuleScope.offersUi(
                  context,
                  FeatureModuleIds.barcodeScan,
                ) &&
                _canScanBarcodes)
              ListTile(
                key: const Key('import_barcode_scan'),
                leading: const Icon(Icons.qr_code_scanner),
                title: Text('importView.barcodeScan'.tr()),
                onTap: () => context.push('/barcode-scan'),
              ),
            if (FeatureModuleScope.offersUi(
              context,
              FeatureModuleIds.shoppingLists,
            ))
              ListTile(
                key: const Key('import_paste_list'),
                leading: const Icon(Icons.playlist_add),
                title: Text('importView.pasteList'.tr()),
                onTap: () => getIt<QuickImportShopping>().show(context),
              ),
            if (FeatureModuleScope.offersUi(
              context,
              FeatureModuleIds.sharedCatalog,
            ))
              ListTile(
                key: const Key('import_catalog_pick'),
                leading: const Icon(Icons.public_outlined),
                title: Text('importView.catalogPick'.tr()),
                onTap: () => context.go('/dashboard/registry'),
              ),
            if (FeatureModuleScope.offersUi(
              context,
              FeatureModuleIds.loyaltyCards,
            ))
              ListTile(
                key: const Key('import_loyalty_cards'),
                leading: const Icon(Icons.credit_card_outlined),
                title: Text('loyaltyCards.title'.tr()),
                onTap: () => context.push('/cards'),
              ),
            if (FeatureModuleScope.offersUi(
                  context,
                  FeatureModuleIds.storePurchaseSync,
                ) &&
                sync.canSync)
              ListTile(
                key: const Key('import_sync_purchases'),
                leading: sync.syncing
                    ? const SizedBox(
                        width: 24,
                        height: 24,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.sync),
                title: Text(
                  sync.syncing
                      ? 'importView.syncingPurchases'.tr()
                      : 'importView.syncPurchases'.tr(),
                ),
                onTap: sync.syncing ? null : _syncPurchases,
              ),
            if (showStoreLinking && oauthController != null) ...[
              const SizedBox(height: Material3Config.spacing16),
              OAuthConnectionsList(controller: oauthController),
            ],
          ],
        ),
      ),
    );
  }
}
