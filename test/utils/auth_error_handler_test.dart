import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/utils/auth_error_handler.dart';

void main() {
  String identity(String key) => key;

  group('AuthErrorHandler.isAppCheckFailure', () {
    test('recognizes web and native App Check rejections', () {
      for (final error in [
        FirebaseAuthException(code: 'firebase-app-check-token-is-invalid.'),
        FirebaseAuthException(
          code: 'internal-error',
          message: 'Firebase App Check token is invalid.',
        ),
        FirebaseAuthException(
          code: 'unknown',
          message: 'App Check token is missing.',
        ),
        FirebaseAuthException(
          code: 'unknown',
          message: 'appCheck/fetch-status-error',
        ),
      ]) {
        expect(AuthErrorHandler.isAppCheckFailure(error), isTrue);
      }
    });

    test('leaves auth failures alone', () {
      for (final error in <Object>[
        FirebaseAuthException(code: 'app-not-authorized'),
        FirebaseAuthException(code: 'internal-error'),
        FirebaseAuthException(code: 'wrong-password', message: 'App Check'),
        Exception('App Check'),
      ]) {
        expect(AuthErrorHandler.isAppCheckFailure(error), isFalse);
      }
    });
  });

  group('AuthErrorHandler.getProviderErrorMessage', () {
    test('maps popup-timeout to the provider failure message', () {
      expect(
        AuthErrorHandler.getProviderErrorMessage(
          SignInProvider.facebook,
          FirebaseAuthException(code: 'popup-timeout'),
          identity,
        ),
        'auth.error.facebook_failed',
      );
      expect(
        AuthErrorHandler.getProviderErrorMessage(
          SignInProvider.google,
          FirebaseAuthException(code: 'popup-timeout'),
          identity,
        ),
        'auth.error.google_failed',
      );
      expect(
        AuthErrorHandler.getProviderErrorMessage(
          SignInProvider.guest,
          FirebaseAuthException(code: 'popup-timeout'),
          identity,
        ),
        'auth.error.guest_failed',
      );
    });

    test('maps TimeoutException to the provider failure message', () {
      expect(
        AuthErrorHandler.getProviderErrorMessage(
          SignInProvider.facebook,
          TimeoutException('timed out'),
          identity,
        ),
        'auth.error.facebook_failed',
      );
      expect(
        AuthErrorHandler.getProviderErrorMessage(
          SignInProvider.google,
          TimeoutException('timed out'),
          identity,
        ),
        'auth.error.google_failed',
      );
    });

    test('treats explicit user cancellations as silent', () {
      for (final code in [
        'ERROR_ABORTED_BY_USER',
        'popup-closed-by-user',
        'cancelled-popup-request',
      ]) {
        expect(
          AuthErrorHandler.getProviderErrorMessage(
            SignInProvider.facebook,
            FirebaseAuthException(code: code),
            identity,
          ),
          isNull,
          reason: code,
        );
      }
    });

    test('maps already-in-use Google credentials to a dedicated message', () {
      for (final code in [
        'credential-already-in-use',
        'email-already-in-use',
      ]) {
        expect(
          AuthErrorHandler.getProviderErrorMessage(
            SignInProvider.google,
            FirebaseAuthException(code: code),
            identity,
          ),
          'auth.error.credential_already_in_use',
          reason: code,
        );
      }
    });

    test('maps too-many-requests to the rate-limit message', () {
      expect(
        AuthErrorHandler.getProviderErrorMessage(
          SignInProvider.google,
          FirebaseAuthException(code: 'too-many-requests'),
          identity,
        ),
        'auth.error.too_many_requests',
      );
    });

    test('maps App Check failures to the native device message', () {
      expect(
        AuthErrorHandler.getProviderErrorMessage(
          SignInProvider.guest,
          FirebaseAuthException(
            code: 'internal-error',
            message: 'Firebase App Check token is invalid.',
          ),
          identity,
        ),
        'auth.error.app_check_native',
      );
    });
  });

  group('AuthErrorHandler.getErrorMessage', () {
    test('maps invalid-credential and invalid-login-credentials cleanly', () {
      for (final code in ['invalid-credential', 'invalid-login-credentials']) {
        expect(
          AuthErrorHandler.getErrorMessage(FirebaseAuthException(code: code)),
          'auth.error.invalid_credential',
          reason: code,
        );
      }
    });

    test('maps too-many-requests cleanly', () {
      expect(
        AuthErrorHandler.getErrorMessage(
          FirebaseAuthException(code: 'too-many-requests'),
        ),
        'auth.error.too_many_requests',
      );
    });
  });
}
