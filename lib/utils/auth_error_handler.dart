import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show kIsWeb;

enum SignInProvider { google, facebook, guest }

/// Codes meaning the provider is disabled or not set up for this build or
/// domain, so retrying cannot help.
const _setupErrorCodes = {
  'admin-restricted-operation', // Anonymous sign-in is disabled.
  'operation-not-allowed',
  'unauthorized-domain',
  'invalid-oauth-client-id',
  'invalid-oauth-provider',
  'invalid-api-key',
  'invalid-app-id',
  'invalid-app-credential',
  'invalid-cert-hash',
  'missing-client-identifier',
  'app-not-authorized',
  'auth-domain-config-required',
  'configuration-not-found',
  'operation-not-supported-in-this-environment',
  'google-sdk-unavailable',
  'facebook-sdk-unavailable',
};

const _accountExistsCode = 'account-exists-with-different-credential';

const _cancelledCodes = {
  'ERROR_ABORTED_BY_USER',
  'popup-closed-by-user',
  'cancelled-popup-request',
  'web-context-canceled',
  'web-context-cancelled',
  'user-cancelled',
};

/// Failures the user caused or can fix, which are not worth reporting.
const _unreportedCodes = {
  ..._cancelledCodes,
  'facebook-sdk-in-progress',
  'user-not-found',
  'wrong-password',
  'invalid-credential',
  'invalid-email',
  'email-already-in-use',
  'credential-already-in-use',
  'weak-password',
  'invalid-login-credentials',
  'too-many-requests',
  'user-disabled',
};

class AuthErrorHandler {
  /// Whether the backend rejected the request because of the App Check token,
  /// as opposed to the credentials or the provider. Web reports a dedicated
  /// code; native SDKs report a generic code and name App Check in the message.
  static bool isAppCheckFailure(Object error) {
    if (error is! FirebaseAuthException) return false;
    if (error.code.contains('app-check')) return true;
    return const {'internal-error', 'unknown'}.contains(error.code) &&
        (error.message
                ?.toLowerCase()
                .replaceAll(RegExp(r'[\s_-]'), '')
                .contains('appcheck') ??
            false);
  }

  static bool isReportable(Object error) =>
      error is! FirebaseAuthException || !_unreportedCodes.contains(error.code);

  /// Whether [error] means the user deliberately aborted the flow (a provider
  /// popup was closed or the SDK sign-in was cancelled).
  static bool isCancellation(Object error) =>
      error is FirebaseAuthException && _cancelledCodes.contains(error.code);

  static String _appCheckMessage(String Function(String) tr) {
    if (kIsWeb) return tr('auth.error.app_check');
    return tr('auth.error.app_check_native');
  }

  /// Explains why signing in with [provider] failed, or returns null when the
  /// user canceled and there is nothing to report.
  static String? getProviderErrorMessage(
    SignInProvider provider,
    Object error,
    String Function(String) tr,
  ) {
    final code = error is FirebaseAuthException ? error.code : null;
    if (_cancelledCodes.contains(code)) return null;
    if (isAppCheckFailure(error)) return _appCheckMessage(tr);
    // Firebase appends the full explanation to the invalid API key code.
    if (_setupErrorCodes.contains(code) ||
        (code?.startsWith('api-key-not-valid') ?? false)) {
      return switch (provider) {
        SignInProvider.google => tr('auth.error.google_unavailable'),
        SignInProvider.facebook => tr('auth.error.facebook_unavailable'),
        SignInProvider.guest => tr('auth.error.guest_unavailable'),
      };
    }
    if (error is TimeoutException || code == 'popup-timeout') {
      return switch (provider) {
        SignInProvider.google => tr('auth.error.google_failed'),
        SignInProvider.facebook => tr('auth.error.facebook_failed'),
        SignInProvider.guest => tr('auth.error.guest_failed'),
      };
    }
    return switch (code) {
      'popup-blocked' => tr('auth.error.popup_blocked'),
      'web-storage-unsupported' => tr('auth.error.web_storage_unsupported'),
      'network-request-failed' => tr('auth.error.network'),
      'too-many-requests' => tr('auth.error.too_many_requests'),
      _accountExistsCode => tr('auth.error.account_exists'),
      'credential-already-in-use' ||
      'email-already-in-use' => tr('auth.error.credential_already_in_use'),
      'user-disabled' => tr('auth.error.user_disabled'),
      _ => switch (provider) {
        SignInProvider.google => tr('auth.error.google_failed'),
        SignInProvider.facebook => tr('auth.error.facebook_failed'),
        SignInProvider.guest => tr('auth.error.guest_failed'),
      },
    };
  }

  static String getErrorMessage(Object error) {
    if (isAppCheckFailure(error)) {
      return _appCheckMessage((key) => key.tr());
    }
    if (error is FirebaseAuthException) {
      switch (error.code) {
        case 'user-not-found':
          return 'auth.error.user_not_found'.tr();
        case 'wrong-password':
          return 'auth.error.wrong_password'.tr();
        case 'invalid-credential':
        case 'invalid-login-credentials':
          return 'auth.error.invalid_credential'.tr();
        case 'email-already-in-use':
          return 'auth.error.email_already_in_use'.tr();
        case 'invalid-email':
          return 'auth.error.invalid_email'.tr();
        case 'weak-password':
          return 'auth.error.weak_password'.tr();
        case 'operation-not-allowed':
          return 'auth.error.operation_not_allowed'.tr();
        case 'user-disabled':
          return 'auth.error.user_disabled'.tr();
        case 'too-many-requests':
          return 'auth.error.too_many_requests'.tr();
        case 'network-request-failed':
          return 'auth.error.network'.tr();
        case 'requires-recent-login':
          return 'auth.error.requires_recent_login'.tr();
        case 'operation-not-allowed-in-current-mode':
          return 'profile.change_email_federated'.tr();
        default:
          return 'auth.error.unknown'.tr();
      }
    }
    return 'auth.error.unknown'.tr();
  }
}
