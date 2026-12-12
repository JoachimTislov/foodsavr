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
  var ticket = 0;
  // The modal a cold load still owes. An auth refresh can replace the stack
  // with the dashboard after the first push, so the debt stays until the
  // pushed route is actually popped (#757, #845).
  String? owedModal;

  String underlayPath() => authService.getUserId() == null ? '/' : '/dashboard';

  bool showing(String modal) {
    final now = router.routerDelegate.currentConfiguration;
    if (now.matches.length < 2) return false;
    final canonical = PublicRoutes.canonicalize(now.uri.path);
    final owed = PublicRoutes.canonicalize(Uri.parse(modal).path);
    return canonical != null && canonical == owed;
  }

  bool onUnderlay(String path) {
    final underlay = underlayPath();
    return path == underlay ||
        path == PublicRoutes.webAccess ||
        path == '/splash';
  }

  void apply() {
    if (applying || !authController.isInitialized) return;
    // A router that is no longer mounted (disposed or replaced) has no
    // navigator, so a queued task must not navigate with it.
    if (router.routerDelegate.navigatorKey.currentContext == null) return;
    final current = router.routerDelegate.currentConfiguration;
    final path = current.uri.path;
    final owed = owedModal;
    // Still on the pushed modal. The debt is cleared when that route is
    // popped, which is a different event from a refresh that replaces it.
    if (owed != null && showing(owed)) return;

    final match = current.matches.singleOrNull;
    if (match != null &&
        match is! ImperativeRouteMatch &&
        _isDocumentModal(path)) {
      final canonical = PublicRoutes.canonicalize(path)!;
      owedModal = current.uri.replace(path: canonical).toString();
      attempts = 0;
      applying = true;
      router.go(underlayPath());
      applying = false;
      // Push only after `go` has replaced the stack. A same-turn push is
      // dropped when auth refresh redirects to the dashboard (#757).
      scheduleMicrotask(apply);
      return;
    }

    if (owed == null || !onUnderlay(path) || current.matches.length != 1) {
      // The user left the underlay for some other page. Closing the modal
      // lands on the underlay only after [showing] has cleared the debt.
      if (owed != null && !_isDocumentModal(path) && !onUnderlay(path)) {
        owedModal = null;
      }
      return;
    }
    if (attempts++ >= 5) return;
    final mine = ++ticket;
    applying = true;
    unawaited(
      router.push<void>(owed).whenComplete(() {
        if (ticket != mine) return;
        owedModal = null;
        attempts = 0;
      }),
    );
    applying = false;
    scheduleMicrotask(apply);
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
