import 'dart:async';

import 'package:go_router/go_router.dart';

import '../constants/public_routes.dart';
import '../controllers/user_controller.dart';
import '../interfaces/i_auth_service.dart';

/// Read-only modals that a link can open directly. Account deletion stays on its
/// own: signing out would replace the page under it before it can confirm.
const _documentModals = {
  PublicRoutes.privacy,
  PublicRoutes.terms,
  PublicRoutes.changelog,
};

/// Puts the page behind a directly opened document modal: once the auth state
/// is known, the router goes to the landing page or the dashboard and pushes the
/// modal over it, so closing it reveals that page.
void bindModalUnderlay(
  GoRouter router,
  UserController authController,
  IAuthService authService,
) {
  void apply() {
    if (!authController.isInitialized) return;
    // A router that is no longer mounted (disposed or replaced) has no
    // navigator, so a queued task must not navigate with it.
    if (router.routerDelegate.navigatorKey.currentContext == null) return;
    final current = router.routerDelegate.currentConfiguration;
    final match = current.matches.singleOrNull;
    // A pushed modal has a page under it already.
    if (match == null || match is ImperativeRouteMatch) return;
    if (!_documentModals.contains(current.uri.path)) return;
    router.go(authService.getUserId() == null ? '/' : '/dashboard');
    unawaited(router.push<void>(current.uri.toString()));
  }

  // Deferred, so a route is never changed while the router is still applying
  // one. The configuration is read when the task runs, so repeats are no-ops.
  void schedule() => scheduleMicrotask(apply);
  router.routerDelegate.addListener(schedule);
  // Auth changes reach the route information provider through the router's
  // refreshListenable. Listening there instead of on the long-lived auth
  // controller means GoRouter.dispose() removes both listeners.
  router.routeInformationProvider.addListener(schedule);
}
