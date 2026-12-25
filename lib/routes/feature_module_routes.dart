import 'dart:async';

import 'package:go_router/go_router.dart';

import '../services/feature_module_registry.dart';
import '../services/feature_module_resolver.dart';

/// The feature module each module-gated route belongs to. Go-router
/// redirects in `lib/app/routes.dart` send users away when the module API is
/// off or when app-mode UI visibility hides the surface; this map stays the
/// presentation gate, while [bindFeatureModuleRoutes] only reacts to API
/// kill switches.
const featureModuleRoutes = {
  '/barcode-scan': FeatureModuleIds.barcodeScan,
  '/pending-items': FeatureModuleIds.receiptScan,
  '/dashboard/my-products': FeatureModuleIds.inventoryData,
  '/dashboard/registry': FeatureModuleIds.sharedCatalog,
  '/dashboard/receipts': FeatureModuleIds.receiptScan,
  '/dashboard/purchases': FeatureModuleIds.purchaseHistory,
  '/dashboard/transfer': FeatureModuleIds.transfers,
  '/dashboard/waste': FeatureModuleIds.basicInsights,
  '/dashboard/activity': FeatureModuleIds.activity,
  '/select-products': FeatureModuleIds.transfers,
  '/my-inventory': FeatureModuleIds.inventoryData,
  '/shopping-lists': FeatureModuleIds.shoppingLists,
  '/cards': FeatureModuleIds.loyaltyCards,
};

/// Routes unlocked when at least one of their listed modules is enabled.
const featureModuleRouteAnyOf = {
  '/settings/integrations': [
    FeatureModuleIds.loyaltyCards,
    FeatureModuleIds.storePurchaseSync,
  ],
  '/settings/web-view': [
    FeatureModuleIds.loyaltyCards,
    FeatureModuleIds.storePurchaseSync,
  ],
};

/// Closes an open page whose feature module went off, as by a Remote Config
/// kill switch. The router refreshes when [modules] changes, but a refresh
/// keeps a page pushed over an unchanged location, so the router goes back to
/// that location instead; a route that is itself the location redirects away.
void bindFeatureModuleRoutes(GoRouter router, FeatureModuleResolver modules) {
  var closingPath = '';
  void apply() {
    // A router that is no longer mounted has no navigator to close pages in.
    if (router.routerDelegate.navigatorKey.currentContext == null) return;
    final path = router.state.uri.path;
    final anyOf = featureModuleRouteAnyOf[path];
    final module = featureModuleRoutes[path];
    final isAllowed = anyOf != null
        ? anyOf.any(modules.isEnabled)
        : (module == null || modules.isEnabled(module));
    if (isAllowed) {
      closingPath = '';
      return;
    }
    // A missing redirect leaves this path in place; going again would loop.
    if (closingPath == path) return;
    closingPath = path;
    // Going, unlike popping, supersedes a refresh that is still resolving.
    router.go(router.routerDelegate.currentConfiguration.uri.toString());
  }

  // Module changes reach the route information provider through the router's
  // refreshListenable; listening there lets GoRouter.dispose() remove it.
  // Deferred, so a route is never changed while the router applies one.
  router.routeInformationProvider.addListener(() => scheduleMicrotask(apply));
}
