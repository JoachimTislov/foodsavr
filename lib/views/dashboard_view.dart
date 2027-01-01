import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:logger/logger.dart';
import 'package:watch_it/watch_it.dart';

import 'expiry_review_view.dart';
import '../constants/adaptive_layout.dart';
import '../constants/material3_config.dart';
import '../controllers/dashboard_controller.dart';
import '../controllers/preferences_controller.dart';
import '../models/dashboard_insights.dart';
import '../app/route_intents.dart';
import '../domains/intake/api.dart';
import '../domains/inventory/api.dart';
import '../domains/suggestions/api.dart';
import '../service_locator.dart';
import '../features/third_party_integration/oauth_controller.dart';
import '../services/camera_capability.dart';
import '../widgets/collection/quick_import_shopping_dialog.dart';
import '../utils/collection_types.dart';
import '../widgets/collection/account_kickstart_card.dart';
import '../widgets/common/content_constraint.dart';
import '../widgets/common/feature_module_resolver_scope.dart';
import '../widgets/common/pwa_install_banner.dart';
import '../widgets/common/refresh_on_return.dart';
import '../widgets/common/retry_scaffold.dart';
import '../widgets/dashboard/dashboard_collections_section.dart';
import '../widgets/dashboard/dashboard_entry_points.dart';
import '../widgets/dashboard/dashboard_insights_section.dart';
import '../widgets/dashboard/dashboard_readonly_empty.dart';
import '../widgets/dashboard/dashboard_section_grid.dart';
import '../widgets/dashboard/dashboard_stored_items_section.dart';
import '../widgets/dashboard/dashboard_summary.dart';
import '../widgets/dashboard/estimated_count_banner.dart';
import '../widgets/dashboard/expired_items_section.dart';
import '../widgets/dashboard/expiring_soon_section.dart';
import '../utils/dashboard_actions.dart';
import '../utils/collection_create_flow.dart';
import '../utils/expiry_capture.dart';
import '../utils/product_add_helper.dart';
import '../utils/startup_loader.dart';
import '../utils/user_error.dart';
import '../services/product_service.dart';
import '../widgets/product/stock_actions.dart';
import '../controllers/pwa_install_controller.dart';
import '../interfaces/i_auth_service.dart';
import '../platform/feature_modules/feature_module_scope.dart';
import '../services/data_export_service.dart';
import '../services/feature_module_registry.dart';

/// The dashboard. Compact windows keep one column. From the medium window
/// size up, expiry and collection sections share rows.
class DashboardView extends WatchingWidget {
  const DashboardView({super.key});

  Future<void> _refreshDashboard() async {
    try {
      await getIt<DashboardController>().refresh();
    } finally {
      // Content, empty state or error renders next: the app has loaded (#659).
      if (getIt.isRegistered<StartupLoaderGate>()) {
        getIt<StartupLoaderGate>().ready();
      }
    }
  }

  bool _offersUi(BuildContext context, String moduleId) =>
      FeatureModuleScope.offersUi(context, moduleId);

  @override
  Widget build(BuildContext context) {
    final controller = watchIt<DashboardController>();
    final actionEdge = watchIt<PreferencesController>().actionEdge;
    final insights = controller.insights;
    final inventories = controller.inventories;
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final today = DateFormat.yMMMMEEEEd(
      context.locale.toString(),
    ).format(DateTime.now());
    final inventoryWritesOn = _offersUi(context, FeatureModuleIds.inventory);
    final readOnly = !inventoryWritesOn;
    void openSettings() => GoRouter.maybeOf(context)?.go('/settings');

    Future<void> reload() async {
      if (!context.mounted) return;
      final messenger = ScaffoldMessenger.maybeOf(context);
      try {
        await controller.load();
      } catch (e, stack) {
        getIt<Logger>().w(
          'Dashboard reload failed',
          error: e,
          stackTrace: stack,
        );
        messenger?.showSnackBar(
          SnackBar(content: Text('common.error_loading_data'.tr())),
        );
      }
    }

    Future<void> registerOwned() async {
      if (!_offersUi(context, FeatureModuleIds.expiryTracking)) {
        return;
      }
      if (await getIt<ProductAddHelper>().startExpiryFirstFlow(context) ==
          true) {
        await reload();
      }
    }

    final window = WindowSize.of(context);
    final padding = window.isExpanded
        ? Material3Config.spacing32
        : Material3Config.spacing24;
    const gap = SizedBox(height: Material3Config.spacing24);
    final estimated = controller.estimatedProducts;
    final expiryOn = _offersUi(context, FeatureModuleIds.expiryTracking);
    // A registered expiry is the use-first behavior trigger: the use-soon
    // list leads, and the shopping-suggestion strip is not the default.
    final useFirst = insights.hasExpiries;
    final insightsSection = DashboardInsightsSection(
      actions: getIt<DashboardActions>(),
      camera: getIt<CameraCapability>(),
      insights: insights,
      waste: controller.waste,
      suggestionsApi: getIt.isRegistered<SuggestionsApi>()
          ? getIt<SuggestionsApi>()
          : null,
      userId: getIt<IAuthService>().getUserId(),
      onChanged: reload,
      useFirst: useFirst,
      banner: estimated.isEmpty || !expiryOn
          ? null
          : EstimatedCountBanner(
              count: estimated.length,
              onReview: () async {
                if (!_offersUi(context, FeatureModuleIds.expiryTracking)) {
                  return;
                }
                final resolverScope = context
                    .findAncestorWidgetOfExactType<
                      FeatureModuleResolverScope
                    >();
                final resolved = context
                    .getInheritedWidgetOfExactType<FeatureModuleScope>()
                    ?.modules;
                await Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) {
                      final view = ExpiryReviewView(
                        products: controller.estimatedProducts,
                        service: getIt<ProductService>(),
                        capture: getIt<ExpiryCapture>(),
                      );
                      if (resolverScope != null) {
                        return FeatureModuleResolverScope(
                          resolver: resolverScope.resolver,
                          child: view,
                        );
                      }
                      return resolved == null
                          ? view
                          : FeatureModuleScope(modules: resolved, child: view);
                    },
                  ),
                );
                await reload();
              },
            ),
    );
    final registerOwnedCard =
        expiryOn &&
            !controller.isEmptyAccount &&
            insights.recentReceiptItemCount > 0 &&
            insights.productCount <= 20
        ? Card(
            child: ListTile(
              leading: const Icon(Icons.qr_code_scanner),
              title: Text('batchExpiry.registerOwned'.tr()),
              onTap: registerOwned,
            ),
          )
        : null;
    final stockActions = getIt.isRegistered<InventoryApi>()
        ? StockActions.inventory(
            getIt<InventoryApi>(),
            getIt<UserErrors>(),
            entries: getIt.isRegistered<InventoryEntryApi>()
                ? getIt<InventoryEntryApi>()
                : null,
            receiptLines: getIt.isRegistered<IntakeReceiptLineTracker>()
                ? getIt<IntakeReceiptLineTracker>()
                : null,
          )
        : StockActions(getIt<ProductService>(), getIt<UserErrors>());
    final expiredSection = !expiryOn || controller.expired.isEmpty
        ? null
        : ExpiredItemsSection(
            stockActions: stockActions,
            products: controller.expired,
            onChanged: reload,
            routes: getIt<IntentRoutes>(),
          );
    final expiringSection = !expiryOn || controller.expiringSoon.isEmpty
        ? null
        : ExpiringSoonSection(
            stockActions: stockActions,
            products: controller.expiringSoon,
            onChanged: reload,
            routes: getIt<IntentRoutes>(),
          );
    final inventorySection = DashboardCollectionsSection(
      createFlow: getIt<CollectionCreateFlow>(),
      productAdd: getIt<ProductAddHelper>(),
      quickImport: getIt<QuickImportShopping>(),
      camera: getIt<CameraCapability>(),
      routes: getIt<IntentRoutes>(),
      type: CollectionType.inventory,
      offerRegistration: !controller.isEmptyAccount,
      collections: controller.inventories,
      productCounts: controller.productCounts,
      onChanged: reload,
      actionEdge: actionEdge,
    );
    final shoppingListsOn = _offersUi(context, FeatureModuleIds.shoppingLists);
    final inventoryOn = _offersUi(context, FeatureModuleIds.inventoryData);
    final insightsOn =
        _offersUi(context, FeatureModuleIds.basicInsights) &&
        !controller.isEmptyAccount &&
        insights.productCount > 0;
    final summary = dashboardSummary(
      readOnly: readOnly,
      emptyAccount: controller.isEmptyAccount,
      expired: controller.expired,
      expiringSoon: controller.expiringSoon,
      stocked: controller.stocked,
      productCount: insights.productCount,
      shoppingItemCount: insights.shoppingListItemCount,
      shoppingOn: shoppingListsOn,
    );
    final shoppingLists = DashboardCollectionsSection(
      createFlow: getIt<CollectionCreateFlow>(),
      productAdd: getIt<ProductAddHelper>(),
      quickImport: getIt<QuickImportShopping>(),
      camera: getIt<CameraCapability>(),
      routes: getIt<IntentRoutes>(),
      type: CollectionType.shoppingList,
      collections: controller.shoppingLists,
      productCounts: controller.productCounts,
      onChanged: reload,
      actionEdge: actionEdge,
    );
    final scaffold = RetryScaffold(
      fetchOnInit: true,
      onRefresh: _refreshDashboard,
      isBodyScrollable: true,
      body: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.only(
          left: padding,
          top: MediaQuery.of(context).padding.top + padding,
          right: padding,
          bottom: padding,
        ),
        child: ContentConstraint(
          maxWidth: AdaptiveLayout.pageMaxWidth,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                readOnly ? 'dashboard.myData'.tr() : 'dashboard.title'.tr(),
                style: textTheme.headlineMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: colorScheme.onSurface,
                ),
              ),
              Text(
                summary,
                style: textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              if (!readOnly)
                Text(
                  today,
                  style: textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              gap,
              Semantics(
                header: true,
                identifier: 'dashboard-quick-actions',
                child: Text(
                  'dashboard.actions'.tr(),
                  style: textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              const SizedBox(height: Material3Config.spacing12),
              DashboardEntryPoints(
                actions: getIt<DashboardActions>(),
                camera: getIt<CameraCapability>(),
                newIntegrations: () => getIt.isRegistered<OAuthController>()
                    ? getIt<OAuthController>()
                    : null,
                logger: getIt<Logger>(),
                exportService: getIt<DataExportService>(),
                authService: getIt<IAuthService>(),
                onChanged: reload,
                hidden: controller.isEmptyAccount
                    ? const {}
                    : insights.emptyActions,
                canTransfer: inventories.length > 1,
                readOnly: readOnly,
              ),
              if (!readOnly &&
                  window.isCompact &&
                  _offersUi(context, FeatureModuleIds.loyaltyCards) &&
                  getIt.isRegistered<OAuthController>())
                ListenableBuilder(
                  listenable: getIt<OAuthController>(),
                  builder: (context, _) {
                    final connected = getIt<OAuthController>().connections.any(
                      (connection) => connection.isConnected,
                    );
                    if (!connected) return const SizedBox.shrink();
                    return Padding(
                      padding: const EdgeInsets.only(
                        top: Material3Config.spacing12,
                      ),
                      child: Card(
                        key: const Key('dashboard_loyalty_cards_tile'),
                        child: ListTile(
                          leading: const Icon(Icons.credit_card_outlined),
                          title: Text('loyaltyCards.title'.tr()),
                          subtitle: Text('loyaltyCards.dashboardSubtitle'.tr()),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () =>
                              GoRouter.maybeOf(context)?.push('/cards'),
                        ),
                      ),
                    );
                  },
                ),
              gap,
              if (readOnly) ...[
                Card(
                  margin: EdgeInsets.zero,
                  child: ListTile(
                    leading: const Icon(Icons.settings_outlined),
                    title: Text('dashboard.readOnlyBanner'.tr()),
                    trailing: TextButton(
                      onPressed: openSettings,
                      child: Text('settings.title'.tr()),
                    ),
                    onTap: openSettings,
                  ),
                ),
                gap,
                if (controller.stocked.isEmpty)
                  DashboardReadOnlyEmpty(onOpenSettings: openSettings)
                else
                  DashboardStoredItemsSection(
                    products: controller.stocked,
                    routes: getIt<IntentRoutes>(),
                    onOpenSettings: openSettings,
                    onChanged: reload,
                    onDelete: (product) async {
                      try {
                        await getIt<ProductService>().deleteProduct(
                          product.id,
                          userId: getIt<IAuthService>().getUserId(),
                        );
                        await reload();
                      } catch (e, stack) {
                        getIt<Logger>().w(
                          'Dashboard delete failed',
                          error: e,
                          stackTrace: stack,
                        );
                        if (!context.mounted) return;
                        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                          SnackBar(
                            content: Text('common.error_loading_data'.tr()),
                          ),
                        );
                      }
                    },
                  ),
              ] else ...[
                if (controller.isEmptyAccount) ...[
                  _AccountKickstartSection(
                    onRegisterOwned: registerOwned,
                    offerRegistration: expiryOn,
                    offerScanModule: _offersUi(
                      context,
                      FeatureModuleIds.receiptScan,
                    ),
                    offerAddProduct: inventoryWritesOn,
                    offerPasteList: shoppingListsOn,
                    onScanReceipt: () async {
                      if (await getIt<DashboardActions>().run(
                        context,
                        DashboardAction.scanReceipt,
                      )) {
                        await reload();
                      }
                    },
                    onAddProduct: () async {
                      if (await getIt<DashboardActions>().run(
                        context,
                        DashboardAction.addProduct,
                      )) {
                        await reload();
                      }
                    },
                    onPasteList: () async {
                      if (await getIt<QuickImportShopping>().show(context) ==
                          true) {
                        await reload();
                      }
                    },
                  ),
                  gap,
                ],
                if (useFirst) ...[
                  if (window.isCompact) ...[
                    if (expiredSection != null) ...[expiredSection, gap],
                    if (expiringSection != null) ...[expiringSection, gap],
                  ] else if (expiredSection != null ||
                      expiringSection != null) ...[
                    DashboardSectionGrid(
                      rows: [
                        [?expiredSection, ?expiringSection],
                      ],
                    ),
                    gap,
                  ],
                ],
                if (insightsOn) ...[insightsSection, gap],
                if (registerOwnedCard != null) ...[registerOwnedCard, gap],
                if (window.isCompact) ...[
                  if (!useFirst) ...[
                    if (expiredSection != null) ...[expiredSection, gap],
                    if (expiringSection != null) ...[expiringSection, gap],
                  ],
                  if (inventoryOn) inventorySection,
                  if (shoppingListsOn) ...[gap, shoppingLists],
                ] else
                  DashboardSectionGrid(
                    rows: [
                      if (!useFirst &&
                          (expiredSection != null || expiringSection != null))
                        [?expiredSection, ?expiringSection],
                      [
                        if (inventoryOn) inventorySection,
                        if (shoppingListsOn) shoppingLists,
                      ],
                    ],
                  ),
                PwaInstallBanner(
                  controller: getIt.isRegistered<PwaInstallController>()
                      ? getIt<PwaInstallController>()
                      : null,
                  margin: const EdgeInsets.only(top: 24),
                ),
              ],
            ],
          ),
        ),
      ),
    );
    return RefreshOnReturn(onReturn: reload, child: scaffold);
  }
}

/// The account kickstart card, with its scan action gated on the platform's
/// camera: a receipt scan is offered only where one can actually run (#1251).
class _AccountKickstartSection extends StatefulWidget {
  final VoidCallback onRegisterOwned;
  final bool offerRegistration;
  final bool offerScanModule;
  final bool offerAddProduct;
  final bool offerPasteList;
  final VoidCallback onScanReceipt;
  final VoidCallback onAddProduct;
  final VoidCallback onPasteList;

  const _AccountKickstartSection({
    required this.onRegisterOwned,
    required this.offerRegistration,
    required this.offerScanModule,
    required this.offerAddProduct,
    required this.offerPasteList,
    required this.onScanReceipt,
    required this.onAddProduct,
    required this.onPasteList,
  });

  @override
  State<_AccountKickstartSection> createState() =>
      _AccountKickstartSectionState();
}

class _AccountKickstartSectionState extends State<_AccountKickstartSection> {
  bool _canScanReceipts = false;

  @override
  void initState() {
    super.initState();
    getIt<CameraCapability>().canScanReceipts().then((canScan) {
      if (mounted) setState(() => _canScanReceipts = canScan);
    });
  }

  @override
  Widget build(BuildContext context) {
    return AccountKickstartCard(
      onRegisterOwned: widget.onRegisterOwned,
      offerRegistration: widget.offerRegistration,
      offerScan: widget.offerScanModule && _canScanReceipts,
      offerAddProduct: widget.offerAddProduct,
      offerPasteList: widget.offerPasteList,
      onScanReceipt: widget.onScanReceipt,
      onAddProduct: widget.onAddProduct,
      onPasteList: widget.onPasteList,
    );
  }
}
