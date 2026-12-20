import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:foodsavr/controllers/user_controller.dart';
import 'package:foodsavr/utils/config.dart';
import 'package:go_router/go_router.dart';

import '../constants/public_routes.dart';
import '../interfaces/i_auth_service.dart';
import '../services/feature_module_resolver.dart';
import '../services/web_access.dart';
import '../utils/startup_loader.dart';
import '../views/delete_account_view.dart';
import '../views/not_found_view.dart';
import '../views/web_access_view.dart';
import '../widgets/common/url_modal_dialog.dart';
import '../routes/feature_module_routes.dart';
import '../routes/hash_route_bridge.dart';
import '../routes/modal_underlay.dart';
import '../routes/redirect.dart';
import 'routes.dart';

/// Builds the app router from the route groups of routes.dart. Routing is
/// re-evaluated when the auth state, [webAccess] or [featureModules] change,
/// so a module switched off while its route is open redirects away. Each
/// settled route is reported to [startupLoader].
GoRouter createAppRouter(
  IAuthService authService,
  UserController authController, {
  WebAccess? webAccess,
  FeatureModuleResolver? featureModules,
  StartupLoaderGate? startupLoader,
  Uri? initialUri,
}) {
  GoRouter.optionURLReflectsImperativeAPIs = true;
  final effectiveInitialUri = initialUri ?? (kIsWeb ? Uri.base : null);
  final initialHashRoute = PublicRoutes.resolveHashRoute(effectiveInitialUri);
  var wasSignedIn = false;

  // Several listenables fan into the router refresh (auth controller, beta
  // groups, feature modules), so a sign-out can trigger more than one
  // redirect evaluation. The landing intent must survive all of them until
  // it is used, or the first one consumes it and a later one sends the
  // signed-out user to /auth instead of the landing page.
  var signedOutLandingPending = false;

  final router = GoRouter(
    debugLogDiagnostics: Config.isDevelopment,
    navigatorKey: GlobalKey<NavigatorState>(debugLabel: 'root'),
    initialLocation: initialHashRoute ?? '/',
    overridePlatformDefaultLocation: initialHashRoute != null,
    refreshListenable: Listenable.merge([
      authController,
      webAccess,
      featureModules,
    ]),
    redirect: (context, state) {
      final isSignedIn = authService.getUserId() != null;
      if (isSignedIn) wasSignedIn = true;
      if (wasSignedIn && !isSignedIn) signedOutLandingPending = true;
      final justSignedOut = signedOutLandingPending && !isSignedIn;
      return redirect(
        context,
        state,
        authController,
        authService,
        webAccess,
        justSignedOut: justSignedOut,
        onSignedOutLandingShown: () => signedOutLandingPending = false,
      );
    },
    errorBuilder: (_, _) => const NotFoundView(),
    routes: [
      ...landingRoutes,
      ...documentRoutes,
      ...startupRoutes,
      ...captureRoutes,
      ...betaRoutes,
      shellRoute,
      GoRoute(
        path: PublicRoutes.deleteAccount,
        pageBuilder: (context, state) => ModalDialogPage<void>(
          key: state.pageKey,
          name: state.matchedLocation,
          child: DeleteAccountView(controller: authController),
        ),
      ),
      // Legacy public aliases kept for external links (e.g. Facebook policy URLs).
      GoRoute(
        path: PublicRoutes.legacyPrivacy,
        redirect: (_, _) => PublicRoutes.privacy,
      ),
      GoRoute(
        path: PublicRoutes.legacyTerms,
        redirect: (_, _) => PublicRoutes.terms,
      ),
      GoRoute(
        path: PublicRoutes.legacyDeleteAccount,
        redirect: (_, _) => PublicRoutes.deleteAccount,
      ),
      if (webAccess != null)
        GoRoute(
          path: PublicRoutes.webAccess,
          builder: (_, _) => WebAccessView(access: webAccess),
        ),
    ],
  );

  if (startupLoader != null) {
    final delegate = router.routerDelegate;
    delegate.addListener(
      () => startupLoader.routeSettled(delegate.currentConfiguration.uri.path),
    );
  }
  bindModalUnderlay(router, authController, authService);
  if (featureModules != null) bindFeatureModuleRoutes(router, featureModules);

  if (kIsWeb) {
    bindHashRouteListener(router.go);
  }

  return router;
}
