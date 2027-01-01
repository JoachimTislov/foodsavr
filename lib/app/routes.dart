import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:foodsavr/constants/legal_docs.dart';
import 'package:foodsavr/constants/public_routes.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/controllers/list_query.dart';
import 'package:foodsavr/domains/catalog/api.dart';
import 'package:foodsavr/features/third_party_integration/widgets/web_view.dart';
import 'package:foodsavr/features/third_party_integration/oauth_controller.dart';
import 'package:foodsavr/injection.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/routes/feature_module_routes.dart';
import 'package:foodsavr/routes/page_trail.dart';
import 'package:foodsavr/services/barcode_lookup_queue.dart';
import 'package:foodsavr/services/app_mode_service.dart';
import 'package:foodsavr/services/mode_switcher_preferences.dart';
import 'package:foodsavr/services/feature_module_registry.dart';
import 'package:foodsavr/services/feature_module_resolver.dart';
import 'package:foodsavr/services/sync_status.dart';
import 'package:foodsavr/utils/collection_types.dart';
import 'package:foodsavr/utils/sign_out_flow.dart';
import 'package:foodsavr/utils/theme_notifier.dart';
import 'package:foodsavr/views/activity_view.dart';
import 'package:foodsavr/views/auth_view.dart';
import 'package:foodsavr/views/beta_redeem_view.dart';
import 'package:foodsavr/views/barcode_scan_view.dart';
import 'package:foodsavr/views/catalog_hub_view.dart';
import 'package:foodsavr/views/catalog_jobs_view.dart';
import 'package:foodsavr/views/catalog_product_detail_view.dart';
import 'package:foodsavr/views/catalog_review_queue_view.dart';
import 'package:foodsavr/views/changelog_view.dart';
import 'package:foodsavr/views/open_source_licenses_view.dart';
import 'package:foodsavr/views/dashboard_view.dart';
import 'package:foodsavr/views/import_view.dart';
import 'package:foodsavr/views/dynamic_collection_view.dart';
import 'package:foodsavr/views/expiry_tracking_view.dart';
import 'package:foodsavr/views/landing_page_view.dart';
import 'package:foodsavr/views/legal_document_view.dart';
import 'package:foodsavr/views/loyalty_cards_view.dart';
import 'package:foodsavr/views/main_navigation_view.dart';
import 'package:foodsavr/views/pending_items_view.dart';
import 'package:foodsavr/views/personal_products_view.dart';
import 'package:foodsavr/views/product_list_view.dart';
import 'package:foodsavr/views/purchase_history_view.dart';
import 'package:foodsavr/views/receipt_list_view.dart';
import 'package:foodsavr/views/select_products_view.dart';
import 'package:foodsavr/views/settings_view.dart';
import 'package:foodsavr/views/splash_view.dart';
import 'package:foodsavr/views/stock_lookup_view.dart';
import 'package:foodsavr/views/transfer_management_view.dart';
import 'package:foodsavr/views/waste_insight_view.dart';
import 'package:foodsavr/widgets/common/adaptive_route.dart';
import 'package:foodsavr/widgets/common/feature_module_resolver_scope.dart';
import 'package:foodsavr/widgets/common/pending_sync_banner.dart';
import 'package:foodsavr/widgets/common/url_modal_dialog.dart';
import 'package:foodsavr/widgets/settings/settings_section_id.dart';
import 'package:foodsavr/widgets/settings/settings_task_bar.dart';
import 'package:go_router/go_router.dart';
import 'package:foodsavr/constants/stock_status.dart';

// The app's route groups, composed into one plain dynamic GoRouter by
// router.dart (ADR 0013, A2). Every URL path is the one the typed routes
// of go_router_builder served before, so external links and deep links
// keep working.

/// The URL-backed privacy modal. Top level so tests reuse it as a
/// `pageBuilder`.
Page<void> privacyPage(BuildContext context, GoRouterState state) =>
    ModalDialogPage<void>(
      key: state.pageKey,
      name: state.matchedLocation,
      child: const LegalDocumentView(document: LegalDoc.privacy),
    );

/// The URL-backed terms modal.
Page<void> termsPage(BuildContext context, GoRouterState state) =>
    ModalDialogPage<void>(
      key: state.pageKey,
      name: state.matchedLocation,
      child: const LegalDocumentView(document: LegalDoc.terms),
    );

/// The URL-backed changelog modal.
Page<void> changelogPage(BuildContext context, GoRouterState state) =>
    ModalDialogPage<void>(
      key: state.pageKey,
      name: state.matchedLocation,
      child: const ChangelogView(),
    );

/// Redirects a module-gated route to [fallback] while [moduleId] is off.
String? Function(BuildContext context, GoRouterState state)
featureModuleRedirect(String moduleId, {String fallback = '/dashboard'}) =>
    anyFeatureModuleRedirect([moduleId], fallback: fallback);

/// Redirects a route to [fallback] when none of [moduleIds] allow access.
String? Function(BuildContext context, GoRouterState state)
anyFeatureModuleRedirect(
  Iterable<String> moduleIds, {
  String fallback = '/dashboard',
}) => (BuildContext context, GoRouterState state) {
  final resolver = getIt.isRegistered<FeatureModuleResolver>()
      ? getIt<FeatureModuleResolver>()
      : null;
  final modes = getIt.isRegistered<AppModeService>()
      ? getIt<AppModeService>()
      : null;
  final allowed = moduleIds.any(
    (id) => (resolver?.isEnabled(id) ?? true) && (modes?.showsUi(id) ?? true),
  );
  return allowed ? null : fallback;
};

/// Redirects `/barcode-scan` away while its feature module is off.
String? barcodeScanRedirect(BuildContext context, GoRouterState state) =>
    featureModuleRedirect(FeatureModuleIds.barcodeScan)(context, state);

/// Redirects a viewing route from the module map, so inventory viewing stays
/// on [FeatureModuleIds.inventoryData] while `inventory` is off.
String? mappedFeatureModuleRedirect(
  BuildContext context,
  GoRouterState state, {
  bool isWeb = kIsWeb,
}) {
  final required = requiredFeatureModulesForRoute(state.uri.path, isWeb: isWeb);
  if (required == null) return null;
  return anyFeatureModuleRedirect(required)(context, state);
}

/// Redirects `/settings/integrations` away when integration access is disabled
/// (strictly [FeatureModuleIds.storePurchaseSync] on Web), or forwards allowed
/// requests to `/settings/functionality`.
String? integrationsSettingsRedirect(
  BuildContext context,
  GoRouterState state, {
  bool isWeb = kIsWeb,
}) {
  final required = requiredFeatureModulesForRoute(
    '/settings/integrations',
    isWeb: isWeb,
  )!;
  final blocked = anyFeatureModuleRedirect(required)(context, state);
  return blocked ?? '/settings/functionality';
}

/// Redirects `/dashboard/registry` away while shared-catalog present is off.
String? sharedCatalogRegistryRedirect(
  BuildContext context,
  GoRouterState state,
) => featureModuleRedirect(FeatureModuleIds.sharedCatalog)(context, state);

/// Redirects admin catalog review routes to `/settings` for non-admin users.
Future<String?> catalogReviewRedirect(
  BuildContext context,
  GoRouterState state,
) async {
  if (!getIt.isRegistered<CatalogApi>() ||
      !getIt.isRegistered<IAuthService>()) {
    return '/settings';
  }
  final userId = getIt<IAuthService>().getUserId();
  if (userId == null || userId.isEmpty) return '/settings';
  try {
    final allowed = await getIt<CatalogApi>().canReviewGlobalCandidates(
      OwnerId(userId),
    );
    return allowed ? null : '/settings';
  } catch (_) {
    return '/settings';
  }
}

/// The public entry: the landing page and the sign-in it links to.
final List<RouteBase> landingRoutes = [
  GoRoute(
    path: '/',
    builder: (context, state) => const LandingPageView(),
    routes: [
      GoRoute(
        path: 'auth',
        builder: (context, state) {
          final mode = state.uri.queryParameters['mode'] ?? 'login';
          final deletionOnly = PublicRoutes.isDeletionSignIn(state.uri);
          return AuthView(
            isLogin: deletionOnly || mode == 'login',
            deletionOnly: deletionOnly,
            returnTo: state.uri.queryParameters[PublicRoutes.returnToParameter],
          );
        },
      ),
    ],
  ),
];

/// The URL-backed document modals a public link can open directly.
final List<RouteBase> documentRoutes = [
  GoRoute(path: PublicRoutes.privacy, pageBuilder: privacyPage),
  GoRoute(path: PublicRoutes.terms, pageBuilder: termsPage),
  GoRoute(path: PublicRoutes.changelog, pageBuilder: changelogPage),
];

/// The startup screen the auth state resolves through.
final List<RouteBase> startupRoutes = [
  GoRoute(path: '/splash', builder: (context, state) => const SplashView()),
];

/// The beta invite redemption screen (#863 follow-up): `/beta/redeem` with
/// an `invite` query parameter consumes a single-use invite for a feature
/// group. Signing in first is handled by the router's auth redirect, and
/// the invite id survives the returnTo round-trip.
final List<RouteBase> betaRoutes = [
  GoRoute(
    path: '/beta/redeem',
    builder: (context, state) =>
        BetaRedeemView(inviteId: state.uri.queryParameters['invite']),
  ),
];

/// The capture flows outside the shell: barcode scanning, the receipt lines
/// awaiting a decision, and the product picker of a transfer.
final List<RouteBase> captureRoutes = [
  GoRoute(
    path: '/barcode-scan',
    redirect: barcodeScanRedirect,
    builder: (context, state) {
      final view = BarcodeScanView(
        collectionId: state.uri.queryParameters['collection'],
        allowSeveral: state.uri.queryParameters['single'] != '1',
      );
      // Capture routes sit outside the shell, so they keep the live resolver.
      return _captureScope(view);
    },
  ),
  GoRoute(
    path: PendingItemsView.path,
    redirect: featureModuleRedirect(FeatureModuleIds.receiptScan),
    builder: (context, state) {
      const view = PendingItemsView();
      return _captureScope(view);
    },
  ),
  GoRoute(
    path: StockLookupView.path,
    builder: (context, state) => _captureScope(const StockLookupView()),
  ),
  GoRoute(
    path: '/select-products',
    redirect: featureModuleRedirect(FeatureModuleIds.transfers),
    builder: (context, state) {
      final extra = state.extra as Map<String, String>? ?? {};
      final view = SelectProductsView(
        fromLocationId: extra['fromLocationId'] ?? '',
        toLocationId: extra['toLocationId'] ?? '',
        fromLocationName: extra['fromLocationName'] ?? '',
        toLocationName: extra['toLocationName'] ?? '',
      );
      return _captureScope(view);
    },
  ),
  GoRoute(
    path: '/import',
    pageBuilder: (context, state) => AdaptivePage<void>(
      key: state.pageKey,
      name: state.matchedLocation,
      child: _captureScope(const ImportView()),
    ),
  ),
  GoRoute(
    path: '/cards',
    redirect: mappedFeatureModuleRedirect,
    builder: (context, state) {
      final view = LoyaltyCardsView(
        initialSourceId: state.uri.queryParameters['source'],
        initialCardId: state.uri.queryParameters['card'],
      );
      return _captureScope(view);
    },
  ),
];

/// Capture routes sit outside the shell, so they reinstall the live resolver
/// and the current app-mode UI selection.
Widget _captureScope(Widget child) {
  if (!getIt.isRegistered<FeatureModuleResolver>()) return child;
  return FeatureModuleResolverScope(
    resolver: getIt<FeatureModuleResolver>(),
    appModes: getIt.isRegistered<AppModeService>()
        ? getIt<AppModeService>()
        : null,
    child: child,
  );
}

Widget _shellBuilder(
  BuildContext context,
  GoRouterState state,
  StatefulNavigationShell navigationShell,
) {
  final shell = MainNavigationView(
    navigationShell: navigationShell,
    // The task bar only renders in the extended shell, so it uses the wide
    // bar styling (#1243).
    taskBar: SettingsTaskBar(
      themeNotifier: getIt<ThemeNotifier>(),
      onSignOut: (context) {
        getIt<SignOutFlow>().run(context);
      },
      extended: true,
    ),
    statusBanner: PendingSyncBanner(
      syncStatus: getIt<SyncStatus>(),
      lookupQueue: getIt<BarcodeLookupQueue>(),
    ),
    modes: getIt.isRegistered<ModeSwitcherService>()
        ? getIt<ModeSwitcherService>()
        : null,
  );
  if (!getIt.isRegistered<FeatureModuleResolver>()) return shell;
  return FeatureModuleResolverScope(
    resolver: getIt<FeatureModuleResolver>(),
    appModes: getIt.isRegistered<AppModeService>()
        ? getIt<AppModeService>()
        : null,
    child: shell,
  );
}

// Each branch reports its pushed pages to its [PageTrail] for the
// breadcrumbs.
final List<StatefulShellBranch> shellBranches = [
  StatefulShellBranch(
    observers: [PageTrail.branches[0]],
    routes: [
      GoRoute(
        path: '/dashboard',
        builder: (context, state) => const DashboardView(),
        routes: [
          GoRoute(
            path: 'expiry',
            redirect: featureModuleRedirect(FeatureModuleIds.expiryTracking),
            builder: (context, state) => const ExpiryTrackingView(),
          ),
          GoRoute(
            path: 'my-products',
            redirect: mappedFeatureModuleRedirect,
            builder: (context, state) => ProductListView(
              key: ValueKey(state.uri.query),
              initialSort: ListSort.values
                  .asNameMap()[state.uri.queryParameters['sort']],
              initialStatus: switch (state.uri.queryParameters['status']) {
                'expiring' => ProductStatus.expiringSoon,
                'expired' => ProductStatus.expired,
                'fresh' => ProductStatus.fresh,
                _ => null,
              },
            ),
          ),
          GoRoute(
            path: 'products',
            redirect: mappedFeatureModuleRedirect,
            builder: (context, state) => const PersonalProductsView(),
          ),
          GoRoute(
            path: 'registry',
            redirect: sharedCatalogRegistryRedirect,
            builder: (context, state) => const CatalogHubView(),
            routes: [
              GoRoute(
                path: ':id',
                redirect: sharedCatalogRegistryRedirect,
                builder: (context, state) => CatalogProductDetailView(
                  entryId: state.pathParameters['id'],
                ),
              ),
            ],
          ),
          GoRoute(
            path: 'catalog-jobs',
            redirect: sharedCatalogRegistryRedirect,
            builder: (context, state) => const CatalogJobsView(),
          ),
          GoRoute(
            path: 'receipts',
            redirect: featureModuleRedirect(FeatureModuleIds.receiptScan),
            builder: (context, state) => const ReceiptListView(),
          ),
          GoRoute(
            path: PurchaseHistoryView.segment,
            redirect: featureModuleRedirect(FeatureModuleIds.purchaseHistory),
            builder: (context, state) => const PurchaseHistoryView(),
          ),
          GoRoute(
            path: 'transfer',
            redirect: featureModuleRedirect(FeatureModuleIds.transfers),
            builder: (context, state) => const TransferManagementView(),
          ),
          GoRoute(
            path: 'waste',
            redirect: featureModuleRedirect(FeatureModuleIds.basicInsights),
            builder: (context, state) => const WasteInsightView(),
          ),
          GoRoute(
            path: 'activity',
            redirect: featureModuleRedirect(FeatureModuleIds.activity),
            builder: (context, state) => const ActivityView(),
          ),
        ],
      ),
    ],
  ),
  StatefulShellBranch(
    observers: [PageTrail.branches[1]],
    routes: [
      GoRoute(
        path: '/my-inventory',
        redirect: mappedFeatureModuleRedirect,
        builder: (context, state) =>
            const DynamicCollectionView(type: CollectionType.inventory),
      ),
    ],
  ),
  StatefulShellBranch(
    observers: [PageTrail.branches[2]],
    routes: [
      GoRoute(
        path: '/shopping-lists',
        redirect: featureModuleRedirect(FeatureModuleIds.shoppingLists),
        builder: (context, state) =>
            const DynamicCollectionView(type: CollectionType.shoppingList),
      ),
    ],
  ),
  StatefulShellBranch(
    observers: [PageTrail.branches[3]],
    routes: [
      GoRoute(
        path: '/profile',
        redirect: (context, state) => '/settings/profile',
      ),
    ],
  ),
  StatefulShellBranch(
    observers: [PageTrail.branches[4]],
    routes: [
      GoRoute(
        path: '/settings',
        builder: (context, state) => const SettingsView(),
        routes: [
          for (final section in SettingsSectionId.values)
            GoRoute(
              path: section.path,
              redirect: switch (section) {
                SettingsSectionId.integrations => integrationsSettingsRedirect,
                SettingsSectionId.catalog => catalogReviewRedirect,
                _ => null,
              },
              builder: (context, state) => SettingsView(section: section),
            ),
          GoRoute(
            path: 'licenses',
            builder: (context, state) => const OpenSourceLicensesView(),
            routes: [
              GoRoute(
                path: ':package',
                builder: (context, state) => OpenSourceLicensesView(
                  packageName: state.pathParameters['package'],
                ),
              ),
            ],
          ),
          GoRoute(
            path: 'catalog-review',
            redirect: catalogReviewRedirect,
            builder: (context, state) => const CatalogReviewQueueView(),
          ),
          // Legacy British path (#866); keep bookmarks working.
          GoRoute(
            path: 'catalogue-review',
            redirect: (context, state) => '/settings/catalog-review',
          ),
          // Pre-compaction section paths; keep bookmarks working.
          for (final legacy in ['language', 'theme'])
            GoRoute(
              path: legacy,
              redirect: (context, state) => '/settings/appearance',
            ),
          for (final legacy in ['changelog', 'legal'])
            GoRoute(
              path: legacy,
              redirect: (context, state) => '/settings/about',
            ),
          GoRoute(
            path: 'web-view',
            redirect: anyFeatureModuleRedirect(
              requiredFeatureModulesForRoute('/settings/web-view')!,
            ),
            builder: (context, state) => WebView(
              sourceId:
                  state.uri.queryParameters['source'] ??
                  state.uri.queryParameters['provider'] ??
                  '',
              controller: getIt<OAuthController>(),
            ),
          ),
        ],
      ),
    ],
  ),
];

/// The navigation shell with one branch per main section. `routes.dart` in a
/// domain later adds its own branch or sub-route here.
final RouteBase shellRoute = StatefulShellRoute.indexedStack(
  builder: _shellBuilder,
  branches: shellBranches,
);
