import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:watch_it/watch_it.dart';

import '../app/route_intents.dart';
import '../constants/adaptive_layout.dart';
import '../constants/material3_config.dart';
import '../controllers/dashboard_controller.dart';
import '../domains/intake/api.dart';
import '../domains/inventory/api.dart';
import '../platform/feature_modules/feature_module_scope.dart';
import '../service_locator.dart';
import '../services/feature_module_registry.dart';
import '../services/product_service.dart';
import '../utils/expiry_capture.dart';
import '../utils/startup_loader.dart';
import '../utils/user_error.dart';
import '../widgets/common/content_constraint.dart';
import '../widgets/common/empty_state_widget.dart';
import '../widgets/common/feature_module_resolver_scope.dart';
import '../widgets/common/retry_scaffold.dart';
import '../widgets/dashboard/estimated_count_banner.dart';
import '../widgets/dashboard/expired_items_section.dart';
import '../widgets/dashboard/expiring_soon_section.dart';
import '../widgets/product/stock_actions.dart';
import 'batch_expiry_view.dart';
import 'expiry_review_view.dart';

/// The standalone expiry surface (#1158): expiring-soon and expired items,
/// the estimated-date review, and the batch-expiry entry point, with no
/// personal-product management UI. Reached through the `expiry` app mode's
/// shell destination at `/dashboard/expiry`.
class ExpiryTrackingView extends WatchingWidget {
  const ExpiryTrackingView({super.key});

  Future<void> _reload(DashboardController controller) async {
    try {
      await controller.load();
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
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final expiryOn = _offersUi(context, FeatureModuleIds.expiryTracking);

    Future<void> reload() => _reload(controller);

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

    Future<void> registerExpiry() async {
      if (!_offersUi(context, FeatureModuleIds.expiryTracking)) return;
      if (await BatchExpiryView.show(context) == true) {
        await reload();
      }
    }

    Future<void> reviewEstimated() async {
      if (!_offersUi(context, FeatureModuleIds.expiryTracking)) return;
      final resolverScope = context
          .findAncestorWidgetOfExactType<FeatureModuleResolverScope>();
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
    }

    final window = WindowSize.of(context);
    final padding = window.isExpanded
        ? Material3Config.spacing32
        : Material3Config.spacing24;
    const gap = SizedBox(height: Material3Config.spacing24);
    final estimated = controller.estimatedProducts;
    final hasItems =
        controller.expired.isNotEmpty || controller.expiringSoon.isNotEmpty;

    return RetryScaffold(
      fetchOnInit: true,
      onRefresh: reload,
      isBodyScrollable: true,
      floatingActionButton: expiryOn
          ? FloatingActionButton.extended(
              heroTag: 'expiry_tracking_fab',
              onPressed: registerExpiry,
              icon: const Icon(Icons.event_available),
              label: Text('batchExpiry.registerOwned'.tr()),
            )
          : null,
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
                'dashboard.expiry'.tr(),
                style: theme.textTheme.headlineMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: colorScheme.onSurface,
                ),
              ),
              gap,
              if (expiryOn && estimated.isNotEmpty)
                EstimatedCountBanner(
                  count: estimated.length,
                  onReview: reviewEstimated,
                ),
              if (expiryOn && estimated.isNotEmpty) gap,
              if (!hasItems)
                EmptyStateWidget(
                  icon: Icons.schedule,
                  title: 'expiryView.emptyTitle'.tr(),
                  subtitle: 'expiryView.emptySubtitle'.tr(),
                )
              else ...[
                ExpiredItemsSection(
                  stockActions: stockActions,
                  products: controller.expired,
                  onChanged: reload,
                  routes: getIt<IntentRoutes>(),
                ),
                if (controller.expired.isNotEmpty &&
                    controller.expiringSoon.isNotEmpty)
                  gap,
                ExpiringSoonSection(
                  stockActions: stockActions,
                  products: controller.expiringSoon,
                  onChanged: reload,
                  routes: getIt<IntentRoutes>(),
                  showOpenAll: false,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
