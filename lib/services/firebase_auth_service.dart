import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';
import 'package:flutter_facebook_auth/flutter_facebook_auth.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:injectable/injectable.dart';
import 'package:logger/logger.dart';

import '../interfaces/i_account_data_repository.dart';
import '../interfaces/i_auth_service.dart';
import '../interfaces/i_error_reporter.dart';
import '../utils/auth_error_handler.dart';
import 'secure_storage_service.dart';

@LazySingleton(as: IAuthService)
class AuthService implements IAuthService {
  static const defaultPopupTimeout = Duration(seconds: 30);

  final FirebaseAuth _firebaseAuth;
  final GoogleSignIn _googleSignIn;
  final FacebookAuth _facebookAuth;
  final bool _supportsPersistence;
  final bool _isWeb;
  final IAccountDataRepository _accountDataRepository;
  final SecureStorage _secureStorage;
  final Logger _logger;
  final IErrorReporter _errorReporter;
  final Duration _popupTimeout;

  AuthService(
    this._firebaseAuth, {
    required GoogleSignIn googleSignIn,
    required FacebookAuth facebookAuth,
    @Named('supportsPersistence') required bool supportsPersistence,
    @Named('isWeb') required bool isWeb,
    required IAccountDataRepository accountDataRepository,
    required SecureStorage secureStorage,
    required Logger logger,
    required IErrorReporter errorReporter,
  }) : _googleSignIn = googleSignIn,
       _facebookAuth = facebookAuth,
       _supportsPersistence = supportsPersistence,
       _isWeb = isWeb,
       _accountDataRepository = accountDataRepository,
       _secureStorage = secureStorage,
       _logger = logger,
       _errorReporter = errorReporter,
       _popupTimeout = defaultPopupTimeout;

  @visibleForTesting
  AuthService.withPopupTimeout(
    this._firebaseAuth, {
    required GoogleSignIn googleSignIn,
    required FacebookAuth facebookAuth,
    required bool supportsPersistence,
    required bool isWeb,
    required IAccountDataRepository accountDataRepository,
    required SecureStorage secureStorage,
    required Logger logger,
    required IErrorReporter errorReporter,
    Duration popupTimeout = defaultPopupTimeout,
  }) : _googleSignIn = googleSignIn,
       _facebookAuth = facebookAuth,
       _supportsPersistence = supportsPersistence,
       _isWeb = isWeb,
       _accountDataRepository = accountDataRepository,
       _secureStorage = secureStorage,
       _logger = logger,
       _errorReporter = errorReporter,
       _popupTimeout = popupTimeout;

  @override
  Stream<User?> get authStateChanges => _firebaseAuth.authStateChanges();

  @override
  /// Signs in a user with email and password.
  ///
  /// Throws:
  /// - [FirebaseAuthException] if sign-in fails.
  Future<UserCredential> signIn({
    required String email,
    required String password,
    bool rememberMe = false,
  }) => _reportingFailures('Email sign-in', () async {
    if (_supportsPersistence) {
      if (rememberMe) {
        await _firebaseAuth.setPersistence(Persistence.LOCAL);
      } else {
        await _firebaseAuth.setPersistence(Persistence.SESSION);
      }
    }
    return _firebaseAuth.signInWithEmailAndPassword(
      email: email,
      password: password,
    );
  });

  @override
  /// Signs up a user with email and password.
  ///
  /// Throws:
  /// - [FirebaseAuthException] if sign-up fails.
  Future<UserCredential> signUp({
    required String email,
    required String password,
  }) => _reportingFailures('Email sign-up', () async {
    final currentUser = _firebaseAuth.currentUser;
    if (currentUser?.isAnonymous == true) {
      final credential = EmailAuthProvider.credential(
        email: email,
        password: password,
      );
      return currentUser!.linkWithCredential(credential);
    }
    return _firebaseAuth.createUserWithEmailAndPassword(
      email: email,
      password: password,
    );
  });

  Future<void>? _googleSignInInitialization;

  @override
  /// Signs in a user with Google.
  ///
  /// An anonymous guest is linked in place so the same account and data stay.
  /// Web uses the Firebase popup flow; native platforms use `google_sign_in`,
  /// which must be initialized once before [GoogleSignIn.authenticate].
  Future<UserCredential> signInWithGoogle() =>
      _reportingFailures('Google sign-in', () async {
        final guest = _anonymousGuest();
        if (guest != null) {
          return _linkGoogleGuest(guest);
        }
        if (_isWeb) {
          return _signInWithPopup(GoogleAuthProvider());
        }
        final credential = await _googleCredential();
        return _firebaseAuth.signInWithCredential(credential);
      });

  User? _anonymousGuest() {
    final user = _firebaseAuth.currentUser;
    return user?.isAnonymous == true ? user : null;
  }

  /// Links Google to [guest]. Already-in-use failures propagate; the guest
  /// session is left unchanged.
  Future<UserCredential> _linkGoogleGuest(User guest) async {
    if (_isWeb) {
      return _runWebPopup(() => guest.linkWithPopup(GoogleAuthProvider()));
    }
    return guest.linkWithCredential(await _googleCredential());
  }

  /// Throws [FirebaseAuthException] with `google-sdk-unavailable` when the
  /// native SDK is missing or has no usable client ID.
  Future<OAuthCredential> _googleCredential() async {
    final GoogleSignInAccount googleUser;
    try {
      await (_googleSignInInitialization ??= _initializeGoogleSignIn());
      googleUser = await _googleSignIn.authenticate();
    } on GoogleSignInException catch (e, stack) {
      final code = switch (e.code) {
        GoogleSignInExceptionCode.canceled => 'ERROR_ABORTED_BY_USER',
        GoogleSignInExceptionCode.clientConfigurationError ||
        GoogleSignInExceptionCode.providerConfigurationError =>
          'google-sdk-unavailable',
        _ => null,
      };
      if (code == null) rethrow;
      Error.throwWithStackTrace(
        FirebaseAuthException(code: code, message: e.description),
        stack,
      );
    } on MissingPluginException catch (_, stack) {
      _throwGoogleUnavailable(stack);
    } on UnimplementedError catch (_, stack) {
      _throwGoogleUnavailable(stack);
    }

    // Without a server client ID, Google returns an account but no ID token.
    final idToken = googleUser.authentication.idToken;
    if (idToken == null || idToken.isEmpty) {
      _throwGoogleUnavailable(StackTrace.current);
    }
    return GoogleAuthProvider.credential(idToken: idToken);
  }

  Never _throwGoogleUnavailable(StackTrace stack) {
    Error.throwWithStackTrace(
      FirebaseAuthException(code: 'google-sdk-unavailable'),
      stack,
    );
  }

  Future<void> _initializeGoogleSignIn() async {
    try {
      await _googleSignIn.initialize();
    } catch (_) {
      // Allow a retry on the next attempt instead of caching the failure.
      _googleSignInInitialization = null;
      rethrow;
    }
  }

  @override
  /// Signs in a user with Facebook.
  ///
  /// Throws:
  /// - [FirebaseAuthException] if sign-in fails or is aborted by the user.
  Future<UserCredential> signInWithFacebook() => _reportingFailures(
    'Facebook sign-in',
    () => _isWeb
        ? _signInWithPopup(FacebookAuthProvider())
        : _signInWithFacebookSdk(),
  );

  /// Logs and reports a failed [attempt], naming App Check rejections apart
  /// from authentication failures, then rethrows it.
  Future<UserCredential> _reportingFailures(
    String method,
    Future<UserCredential> Function() attempt,
  ) async {
    try {
      return await attempt();
    } catch (error, stack) {
      if (AuthErrorHandler.isReportable(error)) {
        final code = error is FirebaseAuthException
            ? error.code
            : error.runtimeType.toString();
        final isAppCheck = AuthErrorHandler.isAppCheckFailure(error);
        // SDK error messages and credentials can contain OAuth tokens.
        final failure = StateError(
          isAppCheck
              ? 'App Check rejected $method ($code)'
              : '$method failed ($code)',
        );
        _logger.e(failure.message, stackTrace: stack);
        unawaited(
          _errorReporter.recordError(
            failure,
            stack,
            reason: isAppCheck ? 'App Check' : method,
          ),
        );
      }
      rethrow;
    }
  }

  Future<UserCredential> _signInWithFacebookSdk() async {
    final credential = await _facebookCredential();
    return _firebaseAuth.signInWithCredential(credential);
  }

  Future<OAuthCredential> _facebookCredential() async {
    final LoginResult result;
    try {
      result = await _facebookAuth.login();
    } on MissingPluginException catch (_, stack) {
      // Android's plugin registration fails when the Meta SDK could not initialize.
      Error.throwWithStackTrace(
        FirebaseAuthException(code: 'facebook-sdk-unavailable'),
        stack,
      );
    }

    switch (result.status) {
      case LoginStatus.cancelled:
        throw FirebaseAuthException(code: 'ERROR_ABORTED_BY_USER');
      case LoginStatus.failed:
        throw FirebaseAuthException(code: 'facebook-sdk-failed');
      case LoginStatus.operationInProgress:
        throw FirebaseAuthException(code: 'facebook-sdk-in-progress');
      case LoginStatus.success:
        break;
    }
    final token = result.accessToken?.tokenString;
    if (token == null || token.isEmpty) {
      throw FirebaseAuthException(code: 'facebook-sdk-failed');
    }

    return FacebookAuthProvider.credential(token);
  }

  Future<UserCredential> _signInWithPopup(AuthProvider provider) =>
      _runWebPopup(() => _firebaseAuth.signInWithPopup(provider));

  Future<T> _runWebPopup<T>(Future<T> Function() action) async {
    try {
      return await action().timeout(
        _popupTimeout,
        onTimeout: () => throw FirebaseAuthException(
          code: 'popup-timeout',
          message: 'Authentication popup timed out',
        ),
      );
    } on FirebaseAuthException catch (e) {
      if (e.code == 'popup-closed-by-user' ||
          e.code == 'cancelled-popup-request') {
        throw FirebaseAuthException(
          code: 'ERROR_ABORTED_BY_USER',
          message: 'Sign in aborted by user',
        );
      }
      rethrow;
    }
  }

  @override
  Future<UserCredential> signInAsGuest() =>
      _reportingFailures('Guest sign-in', _firebaseAuth.signInAnonymously);

  @override
  Future<void> sendPasswordResetEmail(String email) async {
    await _firebaseAuth.sendPasswordResetEmail(email: email);
  }

  @override
  Future<void> changeEmail({
    required String currentPassword,
    required String newEmail,
  }) async {
    final user = _firebaseAuth.currentUser;
    if (user == null || user.isAnonymous || user.email == null) {
      throw FirebaseAuthException(
        code: 'no-current-user',
        message: 'No signed-in email account to update.',
      );
    }

    final hasPasswordProvider = user.providerData.any(
      (info) => info.providerId == EmailAuthProvider.PROVIDER_ID,
    );
    if (!hasPasswordProvider) {
      throw FirebaseAuthException(
        code: 'operation-not-allowed-in-current-mode',
        message:
            'Email change requires an account with a linked password provider.',
      );
    }
    final credential = EmailAuthProvider.credential(
      email: user.email!,
      password: currentPassword,
    );
    await user.reauthenticateWithCredential(credential);
    await user.verifyBeforeUpdateEmail(newEmail);
    _logger.i('Verification email sent for email change.');
  }

  @override
  Future<void> signOut() {
    final currentUser = _firebaseAuth.currentUser;
    if (currentUser?.isAnonymous == true) {
      return _cleanupAndSignOutAnonymousUser(currentUser!);
    }
    return _firebaseAuth.signOut();
  }

  @override
  User? get currentUser => _firebaseAuth.currentUser;

  @override
  String? getUserId() {
    return _firebaseAuth.currentUser?.uid;
  }

  Future<void> _cleanupAndSignOutAnonymousUser(User user) async {
    try {
      await _deleteUser(user);
    } finally {
      await _firebaseAuth.signOut();
    }
  }

  @override
  Future<void> deleteAccount({String? password}) async {
    final user = _firebaseAuth.currentUser;
    if (user == null) return;
    if (!user.isAnonymous) {
      // Deletion is sensitive: reauthenticate up front so the first attempt
      // never fails back with requires-recent-login, and no account data is
      // erased before the user has proven control of the account.
      await _reauthenticate(user, password);
    }
    await _deleteUser(user);
  }

  Future<void> _deleteUser(User user) async {
    _requireCurrentUser(user);
    try {
      await _accountDataRepository.deleteForUser(user.uid);
    } catch (error, stack) {
      _logger.e(
        'Account data erasure failed for ${user.uid}',
        error: error,
        stackTrace: stack,
      );
    }
    _requireCurrentUser(user);
    await user.delete();
    try {
      await _secureStorage.clearStoreTokens();
    } catch (error, stack) {
      _logger.w(
        'Could not clear deleted account store tokens',
        error: error,
        stackTrace: stack,
      );
    }
    _logger.i('User account deleted: ${user.uid}');
  }

  void _requireCurrentUser(User user) {
    if (_firebaseAuth.currentUser?.uid != user.uid) {
      throw FirebaseAuthException(code: 'user-mismatch');
    }
  }

  Future<void> _reauthenticate(User user, String? password) async {
    final providers = user.providerData.map((info) => info.providerId).toSet();
    if (providers.contains(EmailAuthProvider.PROVIDER_ID) &&
        user.email != null) {
      if (password == null) {
        throw FirebaseAuthException(code: 'requires-recent-login');
      }
      await user.reauthenticateWithCredential(
        EmailAuthProvider.credential(email: user.email!, password: password),
      );
    } else if (providers.contains(GoogleAuthProvider.PROVIDER_ID)) {
      if (_isWeb) {
        await _runWebPopup(
          () => user.reauthenticateWithPopup(GoogleAuthProvider()),
        );
      } else {
        await user.reauthenticateWithCredential(await _googleCredential());
      }
    } else if (providers.contains(FacebookAuthProvider.PROVIDER_ID)) {
      if (_isWeb) {
        await _runWebPopup(
          () => user.reauthenticateWithPopup(FacebookAuthProvider()),
        );
      } else {
        await user.reauthenticateWithCredential(await _facebookCredential());
      }
    } else {
      throw FirebaseAuthException(
        code: 'operation-not-allowed-in-current-mode',
      );
    }
  }

  @override
  Future<void> linkPasswordCredential({
    required String email,
    required String password,
  }) async {
    await _linkableUser().linkWithCredential(
      EmailAuthProvider.credential(email: email, password: password),
    );
    _logger.i('Password sign-in linked.');
  }

  @override
  Future<void> linkGoogleProvider() async {
    final user = _linkableUser();
    if (_isWeb) {
      await _runWebPopup(() => user.linkWithPopup(GoogleAuthProvider()));
    } else {
      await user.linkWithCredential(await _googleCredential());
    }
    _logger.i('Google sign-in linked.');
  }

  @override
  Future<void> linkFacebookProvider() async {
    final user = _linkableUser();
    if (_isWeb) {
      await _runWebPopup(() => user.linkWithPopup(FacebookAuthProvider()));
    } else {
      await user.linkWithCredential(await _facebookCredential());
    }
    _logger.i('Facebook sign-in linked.');
  }

  /// The signed-in account that another sign-in method can be added to. A
  /// guest upgrades through [signUp] or [signInWithGoogle] instead.
  User _linkableUser() {
    final user = _firebaseAuth.currentUser;
    if (user == null || user.isAnonymous) {
      throw FirebaseAuthException(
        code: 'no-current-user',
        message: 'No signed-in account to link.',
      );
    }
    return user;
  }
}
