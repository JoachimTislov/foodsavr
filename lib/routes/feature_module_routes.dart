import 'dart:async';

import 'package:flutter/foundation.dart';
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
  '/dashboard/expiry': FeatureModuleIds.expiryTracking,
  '/dashboard/my-products': FeatureModuleIds.inventoryData,
  '/dashboard/products': FeatureModuleIds.inventoryData,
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

/// Routes unlocked when at least one of their listed modules is enabled on
/// mobile/native platforms. On Web (`isWeb`), store-integration routes strictly
/// require [FeatureModuleIds.storePurchaseSync] (see [requiredFeatureModulesForRoute]).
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

/// Returns the candidate modules (any of which unlocks [path]), or `null` when
/// [path] is not feature-module gated.
///
/// On Web ([isWeb] == `true`), `/settings/integrations` and `/settings/web-view`
/// strictly require [FeatureModuleIds.storePurchaseSync] and never unlock just
/// because [FeatureModuleIds.loyaltyCards] is enabled.
List<String>? requiredFeatureModulesForRoute(
  String path, {
  bool isWeb = kIsWeb,
}) {
  if (isWeb &&
      (path == '/settings/integrations' || path == '/settings/web-view')) {
    return const [FeatureModuleIds.storePurchaseSync];
  }
  final anyOf = featureModuleRouteAnyOf[path];
  if (anyOf != null) return anyOf;
  final module = featureModuleRoutes[path];
  if (module != null) return [module];
  if (path.startsWith('/dashboard/registry/')) {
    return const [FeatureModuleIds.sharedCatalog];
  }
  return null;
}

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
    final required = requiredFeatureModulesForRoute(path);
    final isAllowed = required == null || required.any(modules.isEnabled);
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
