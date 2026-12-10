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

bool _isDocumentModal(String path) {
  final canonical = PublicRoutes.canonicalize(path);
  return canonical != null && _documentModals.contains(canonical);
}

/// Puts the page behind a directly opened document modal: once the auth state
/// is known, the router goes to the landing page or the dashboard and pushes the
/// modal over it, so closing it reveals that page.
void bindModalUnderlay(
  GoRouter router,
  UserController authController,
  IAuthService authService,
) {
  var applying = false;
  var attempts = 0;

  void apply() {
    if (applying || !authController.isInitialized) return;
    // A router that is no longer mounted (disposed or replaced) has no
    // navigator, so a queued task must not navigate with it.
    if (router.routerDelegate.navigatorKey.currentContext == null) return;
    final current = router.routerDelegate.currentConfiguration;
    final match = current.matches.singleOrNull;
    // A pushed modal has a page under it already.
    if (match == null || match is ImperativeRouteMatch) return;
    if (!_isDocumentModal(current.uri.path)) return;
    final canonical = PublicRoutes.canonicalize(current.uri.path)!;
    final modal = current.uri.replace(path: canonical).toString();
    final underlay = authService.getUserId() == null ? '/' : '/dashboard';
    applying = true;
    router.go(underlay);
    // Push only after `go` has replaced the stack. A same-turn push is dropped
    // when auth refresh redirects to the dashboard, which left Playwright on
    // `/dashboard` with no legal dialog (#757). The underlay itself can still
    // redirect (web-access gate → `/access`), so push onto whatever non-modal
    // page actually landed.
    scheduleMicrotask(() {
      if (router.routerDelegate.navigatorKey.currentContext == null) {
        applying = false;
        return;
      }
      final now = router.routerDelegate.currentConfiguration;
      if (now.matches.length > 1) {
        applying = false;
        return;
      }
      if (!_isDocumentModal(now.uri.path)) {
        unawaited(router.push<void>(modal));
        applying = false;
        return;
      }
      applying = false;
      if (attempts++ < 5) {
        scheduleMicrotask(apply);
      }
    });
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
