import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:foodsavr/controllers/user_controller.dart';
import 'package:go_router/go_router.dart';

import '../constants/public_routes.dart';
import '../interfaces/i_auth_service.dart';
import '../services/web_access.dart';
import 'loyalty_deep_link.dart';

FutureOr<String?> redirect(
  BuildContext context,
  GoRouterState state,
  UserController authController,
  IAuthService authService,
  WebAccess? webAccess, {
  bool justSignedOut = false,
}) {
  final uri = state.uri;
  final hashTarget = PublicRoutes.resolveHashRoute(uri);
  if (hashTarget != null) return hashTarget;
  final canonicalPublic = PublicRoutes.canonicalize(uri.path);
  if (canonicalPublic != null) {
    return uri.path == canonicalPublic ? null : canonicalPublic;
  }
  final loyaltyDeepLink = resolveLoyaltyCardsDeepLink(uri);
  if (loyaltyDeepLink != null && loyaltyDeepLink != uri.toString()) {
    return loyaltyDeepLink;
  }
  final isDeletionSignIn = PublicRoutes.isDeletionSignIn(uri);
  if (uri.path == PublicRoutes.webAccess) {
    if (webAccess?.isLocked ?? false) return null;
    final target = _localTarget(uri, 'target');
    return target == null || Uri.parse(target).path == PublicRoutes.webAccess
        ? '/'
        : target;
  }
  final isOAuthCallbackRoute = uri.path.startsWith('/callback/');
  if ((webAccess?.isLocked ?? false) &&
      !isDeletionSignIn &&
      uri.path != '/splash') {
    return Uri(
      path: PublicRoutes.webAccess,
      queryParameters: {'target': uri.toString()},
    ).toString();
  }
  // An unknown path stays put, so the router shows the not-found view.
  if (state.error != null && !isOAuthCallbackRoute) return null;
  // On web refresh, the initial state is 'not logged in' until Firebase initializes.
  // We check if we're still 'loading' the initial auth state.
  if (!authController.isInitialized) {
    if (state.uri.path != '/splash') {
      final originalUri = state.uri.toString();
      return state.uri.path == '/' && state.uri.queryParameters.isEmpty
          ? '/splash'
          : '/splash?target=${Uri.encodeComponent(originalUri)}';
    }
    return null; // Stay on splash while loading
  }

  final isLoggedIn = authService.getUserId() != null;
  final isAnonymousUser = authService.currentUser?.isAnonymous ?? false;
  final isAuthRoute = state.uri.path == '/auth';
  final isLandingRoute = state.uri.path == '/';
  final isSplashRoute = state.uri.path == '/splash';

  if (isSplashRoute) {
    // Once initialized, proceed to the intended target.
    // GoRouter will re-evaluate redirect for that target automatically.
    // Validate target to prevent infinite loops or open redirects
    final target = _localTarget(uri, 'target');
    return target == null || Uri.parse(target).path == '/splash' ? '/' : target;
  }

  if (isOAuthCallbackRoute || (kIsWeb && uri.path == '/settings/web-view')) {
    return '/settings';
  }

  if (!isLoggedIn) {
    if (isLandingRoute || isAuthRoute) return null;
    // Signing out leads to the landing page. Only a signed-out visit keeps the
    // path, so the next account does not land on the previous one's page.
    if (justSignedOut) return '/';
    return Uri(
      path: '/auth',
      queryParameters: {PublicRoutes.returnToParameter: uri.toString()},
    ).toString();
  } else if (isLandingRoute || (isAuthRoute && !isAnonymousUser)) {
    if (isDeletionSignIn) return PublicRoutes.deleteAccount;
    return (isAuthRoute
            ? _localTarget(uri, PublicRoutes.returnToParameter)
            : null) ??
        '/dashboard';
  }
  return null;
}

/// The in-app location in the [parameter] query of [uri], or `null` when it is
/// missing or points outside the app.
String? _localTarget(Uri uri, String parameter) {
  final target = uri.queryParameters[parameter];
  if (target == null || !target.startsWith('/') || target.contains('\\')) {
    return null;
  }
  final parsed = Uri.tryParse(target);
  return parsed != null && !parsed.hasAuthority && !parsed.hasScheme
      ? target
      : null;
}
