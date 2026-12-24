import 'package:flutter/material.dart';
import 'package:foodsavr/app/route_intents.dart';
import 'package:foodsavr/domains/inventory/api.dart';
import 'package:foodsavr/domains/suggestions/api.dart';
import 'package:foodsavr/platform/feature_modules/feature_module_scope.dart';
import 'package:foodsavr/features/third_party_integration/oauth_controller.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/camera_capability.dart';
import 'package:foodsavr/services/data_export_service.dart';
import 'package:foodsavr/utils/collection_create_flow.dart';
import 'package:foodsavr/utils/collection_types.dart';
import 'package:foodsavr/utils/dashboard_actions.dart';
import 'package:foodsavr/utils/product_add_helper.dart';
import 'package:foodsavr/utils/user_error.dart';
import 'package:foodsavr/views/dashboard_view.dart';
import 'package:foodsavr/widgets/collection/account_kickstart_card.dart';
import 'package:foodsavr/widgets/collection/collection_kickstart_card.dart';
import 'package:foodsavr/widgets/collection/quick_import_shopping_dialog.dart';
import 'package:foodsavr/widgets/common/kickstart_card.dart';
import 'package:foodsavr/widgets/dashboard/dashboard_action_button.dart';
import 'package:foodsavr/widgets/dashboard/dashboard_collections_section.dart';
import 'package:foodsavr/widgets/dashboard/dashboard_entry_points.dart';
import 'package:foodsavr/widgets/dashboard/dashboard_insights_section.dart';
import 'package:foodsavr/widgets/dashboard/dashboard_section_grid.dart';
import 'package:foodsavr/widgets/dashboard/estimated_count_banner.dart';
import 'package:foodsavr/widgets/dashboard/expired_items_section.dart';
import 'package:foodsavr/widgets/dashboard/expiring_item_card.dart';
import 'package:foodsavr/widgets/dashboard/expiring_soon_section.dart';
import 'package:foodsavr/widgets/dashboard/insight_tile.dart';
import 'package:foodsavr/widgets/insights/waste_insight_card.dart';
import 'package:foodsavr/widgets/product/stock_actions.dart';
import 'package:logger/logger.dart';
import 'package:widgetbook/widgetbook.dart';

import '../addons/feature_module_knob.dart';
import '../fixtures/kitchen_fixtures.dart';
import '../fixtures/widgetbook_di.dart';
import '../frames/design_comparison_frame.dart';

/// Baseline `WIDGETS` catalog for Dashboard & Adaptive Variants (`design/WIDGETS.md §2`).
WidgetbookCategory buildDashboardStories() {
  return WidgetbookCategory(
    name: 'Dashboard',
    children: [
      WidgetbookComponent(
        name: 'DashboardView',
        useCases: [
          WidgetbookUseCase(
            name: 'Full (Active ADR 0008 Preset)',
            builder: (context) {
              ensureWidgetbookDependencies();
              final presetOverride = adr0008PresetOverrideKnob(context);
              final effectivePreset =
                  presetOverride ?? WidgetbookFeaturePresetScope.of(context);
              final targetSubdir = switch (effectivePreset) {
                Adr0008Preset.full => 'dashboard/full',
                Adr0008Preset.partialNoExpiry => 'dashboard/partial-no-expiry',
                Adr0008Preset.singleModeInventory =>
                  'dashboard/single-mode-inventory',
                Adr0008Preset.allOffReadOnly => 'dashboard/all-off-readonly',
                Adr0008Preset.emptyFirstRun => 'dashboard/empty-first-run',
                Adr0008Preset.emptyAllOff => 'dashboard/empty-all-off',
              };
              return WidgetbookScenarioHost(
                emptyAccount: effectivePreset.isEmptyAccount,
                child: FeatureModuleScopeOverrideIfNeeded(
                  preset: presetOverride,
                  child: DesignComparisonFrame(
                    widgetPath: 'lib/views/dashboard_view.dart',
                    targetSubdir: targetSubdir,
                    child: const DashboardView(),
                  ),
                ),
              );
            },
          ),
          WidgetbookUseCase(
            name: 'Empty First Run',
            builder: (context) {
              ensureWidgetbookDependencies();
              return WidgetbookScenarioHost(
                emptyAccount: true,
                child: DesignComparisonFrame(
                  widgetPath: 'lib/views/dashboard_view.dart',
                  targetSubdir: 'dashboard/empty-first-run',
                  child: const DashboardView(),
                ),
              );
            },
          ),
        ],
      ),
      WidgetbookComponent(
        name: 'DashboardInsightsSection',
        useCases: [
          WidgetbookUseCase(
            name: 'Populated & Waste Card',
            builder: (context) {
              ensureWidgetbookDependencies();
              return WidgetbookScenarioHost(
                emptyAccount: false,
                child: DesignComparisonFrame(
                  widgetPath:
                      'lib/widgets/dashboard/dashboard_insights_section.dart',
                  targetSubdir: 'dashboard/full',
                  child: Scaffold(
                    body: SingleChildScrollView(
                      padding: const EdgeInsets.all(16),
                      child: DashboardInsightsSection(
                        actions: getIt<DashboardActions>(),
                        camera: getIt<CameraCapability>(),
                        insights: KitchenFixtures.dashboardInsights,
                        waste: KitchenFixtures.wasteInsight(),
                        suggestionsApi: getIt<SuggestionsApi>(),
                        userId: KitchenFixtures.userId,
                        onChanged: () async {},
                        useFirst: true,
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      ),
      WidgetbookComponent(
        name: 'Expiry Sections',
        useCases: [
          WidgetbookUseCase(
            name: 'ExpiringSoon & Expired',
            builder: (context) {
              ensureWidgetbookDependencies();
              final stockActions = StockActions.inventory(
                getIt<InventoryApi>(),
                getIt<UserErrors>(),
                entries: getIt<InventoryEntryApi>(),
              );
              return WidgetbookScenarioHost(
                emptyAccount: false,
                child: DesignComparisonFrame(
                  widgetPath:
                      'lib/widgets/dashboard/expiring_soon_section.dart',
                  targetSubdir: 'dashboard/full',
                  child: Scaffold(
                    body: SingleChildScrollView(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          ExpiredItemsSection(
                            products: KitchenFixtures.expiredProducts(),
                            stockActions: stockActions,
                            onChanged: () {},
                            routes: getIt<IntentRoutes>(),
                          ),
                          const SizedBox(height: 16),
                          ExpiringSoonSection(
                            products: KitchenFixtures.expiringSoonProducts(),
                            stockActions: stockActions,
                            onChanged: () {},
                            routes: getIt<IntentRoutes>(),
                          ),
                          const SizedBox(height: 16),
                          ExpiringItemCard(
                            product:
                                KitchenFixtures.expiringSoonProducts().first,
                            onTap: () {},
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      ),
      WidgetbookComponent(
        name: 'DashboardCollectionsSection',
        useCases: [
          WidgetbookUseCase(
            name: 'Inventories & Shopping',
            builder: (context) {
              ensureWidgetbookDependencies();
              final counts = {
                for (final col in KitchenFixtures.collections)
                  col.id: col.itemCount,
              };
              return WidgetbookScenarioHost(
                emptyAccount: false,
                child: DesignComparisonFrame(
                  widgetPath:
                      'lib/widgets/dashboard/dashboard_collections_section.dart',
                  targetSubdir: 'dashboard/full',
                  child: Scaffold(
                    body: SingleChildScrollView(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          DashboardCollectionsSection(
                            createFlow: getIt<CollectionCreateFlow>(),
                            productAdd: getIt<ProductAddHelper>(),
                            quickImport: getIt<QuickImportShopping>(),
                            routes: getIt<IntentRoutes>(),
                            type: CollectionType.inventory,
                            collections: [
                              KitchenFixtures.fridgeCollection,
                              KitchenFixtures.pantryCollection,
                              KitchenFixtures.freezerCollection,
                            ],
                            productCounts: counts,
                            onChanged: () async {},
                          ),
                          const SizedBox(height: 24),
                          DashboardCollectionsSection(
                            createFlow: getIt<CollectionCreateFlow>(),
                            productAdd: getIt<ProductAddHelper>(),
                            quickImport: getIt<QuickImportShopping>(),
                            routes: getIt<IntentRoutes>(),
                            type: CollectionType.shoppingList,
                            collections: [
                              KitchenFixtures.weekendShoppingCollection,
                            ],
                            productCounts: counts,
                            onChanged: () async {},
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      ),
      WidgetbookComponent(
        name: 'AccountKickstartCard',
        useCases: [
          WidgetbookUseCase(
            name: 'First-Run Card',
            builder: (context) {
              return DesignComparisonFrame(
                widgetPath:
                    'lib/widgets/collection/account_kickstart_card.dart',
                targetSubdir: 'dashboard/empty-first-run',
                child: Scaffold(
                  body: Padding(
                    padding: const EdgeInsets.all(16),
                    child: AccountKickstartCard(onRegisterOwned: () {}),
                  ),
                ),
              );
            },
          ),
        ],
      ),
      WidgetbookComponent(
        name: 'DashboardEntryPoints',
        useCases: [
          WidgetbookUseCase(
            name: 'Quick Actions',
            builder: (context) {
              ensureWidgetbookDependencies();
              return WidgetbookScenarioHost(
                emptyAccount: false,
                child: DesignComparisonFrame(
                  widgetPath:
                      'lib/widgets/dashboard/dashboard_entry_points.dart',
                  targetSubdir: 'dashboard/full',
                  child: Scaffold(
                    body: Padding(
                      padding: const EdgeInsets.all(16),
                      child: DashboardEntryPoints(
                        actions: getIt<DashboardActions>(),
                        createFlow: getIt<CollectionCreateFlow>(),
                        quickImport: getIt<QuickImportShopping>(),
                        camera: getIt<CameraCapability>(),
                        newIntegrations: () => getIt<OAuthController>(),
                        logger: getIt<Logger>(),
                        exportService: getIt<DataExportService>(),
                        authService: getIt<IAuthService>(),
                        onChanged: () async {},
                        canTransfer: true,
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      ),
      WidgetbookComponent(
        name: 'Dashboard supporting cards',
        useCases: [
          WidgetbookUseCase(
            name: 'Tiles, banners & kickstarts',
            builder: (context) {
              ensureWidgetbookDependencies();
              return WidgetbookScenarioHost(
                emptyAccount: false,
                child: DesignComparisonFrame(
                  widgetPath: 'lib/widgets/dashboard/insight_tile.dart',
                  targetSubdir: 'dashboard/full',
                  child: Scaffold(
                    body: SingleChildScrollView(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          InsightTile(
                            icon: Icons.inventory_2_outlined,
                            label: 'Products',
                            value:
                                '${KitchenFixtures.dashboardInsights.productCount}',
                            onTap: () {},
                          ),
                          const SizedBox(height: 12),
                          DashboardActionButton(
                            icon: Icons.qr_code_scanner,
                            label: 'Scan receipt',
                            onTap: () {},
                            primary: true,
                          ),
                          const SizedBox(height: 12),
                          EstimatedCountBanner(count: 2, onReview: () {}),
                          const SizedBox(height: 12),
                          WasteInsightCard(
                            insight: KitchenFixtures.wasteInsight(),
                            onTap: () {},
                          ),
                          const SizedBox(height: 12),
                          DashboardSectionGrid(
                            rows: [
                              [
                                CollectionKickstartCard(
                                  type: CollectionType.inventory,
                                  onChanged: () async {},
                                  productAdd: getIt<ProductAddHelper>(),
                                  createFlow: getIt<CollectionCreateFlow>(),
                                ),
                                KickstartCard(
                                  icon: Icons.playlist_add,
                                  title: 'Start a list',
                                  message:
                                      'Add one product or paste a shopping list.',
                                  actions: [
                                    FilledButton(
                                      onPressed: () {},
                                      child: const Text('Add one product'),
                                    ),
                                  ],
                                ),
                              ],
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      ),
    ],
  );
}

/// Applies the story-level [preset] to [FeatureModuleScope] when the user
/// explicitly selects an ADR 0008 override in the Knobs panel.
class FeatureModuleScopeOverrideIfNeeded extends StatelessWidget {
  const FeatureModuleScopeOverrideIfNeeded({
    super.key,
    required this.preset,
    required this.child,
  });

  final Adr0008Preset? preset;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final override = preset;
    if (override == null) return child;
    return WidgetbookFeaturePresetScope(
      preset: override,
      child: FeatureModuleScope(
        modules: buildWidgetbookFeatureModules(preset: override),
        child: child,
      ),
    );
  }
}
