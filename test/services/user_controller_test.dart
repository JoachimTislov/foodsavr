import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/models/collection_model.dart';
import 'package:foodsavr/controllers/user_controller.dart';
import 'package:foodsavr/services/collection_service.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';

class MockAuthService extends Mock implements IAuthService {}

class MockCollectionService extends Mock implements CollectionService {}

class MockLogger extends Mock implements Logger {}

class MockUser extends Mock implements User {}

class MockUserInfo extends Mock implements UserInfo {}

class MockUserCredential extends Mock implements UserCredential {}

class FakeCollection extends Fake implements Collection {}

void main() {
  setUpAll(() {
    registerFallbackValue(FakeCollection());
  });

  late MockAuthService mockAuthService;
  late MockCollectionService mockCollectionService;
  late MockLogger mockLogger;
  late UserController authController;
  late MockUser mockUser;
  late MockUserCredential mockUserCredential;

  setUp(() {
    mockAuthService = MockAuthService();
    mockCollectionService = MockCollectionService();
    mockLogger = MockLogger();
    mockUser = MockUser();
    mockUserCredential = MockUserCredential();

    when(() => mockUser.uid).thenReturn('test-uid');
    when(() => mockUser.isAnonymous).thenReturn(false);
    when(() => mockUserCredential.user).thenReturn(mockUser);
    when(() => mockAuthService.currentUser).thenReturn(mockUser);
    when(
      () => mockAuthService.authStateChanges,
    ).thenAnswer((_) => Stream<User?>.fromIterable([mockUser]));

    authController = UserController(
      mockAuthService,
      mockLogger,
      translate: (String key) => key,
    );
  });

  group('provider sign-in failures', () {
    final signIns =
        <String, (Future<UserCredential> Function(), Future<bool> Function())>{
          'google': (
            () => mockAuthService.signInWithGoogle(),
            () => authController.signInWithGoogle(),
          ),
          'facebook': (
            () => mockAuthService.signInWithFacebook(),
            () => authController.signInWithFacebook(),
          ),
          'guest': (
            () => mockAuthService.signInAsGuest(),
            () => authController.signInAsGuest(),
          ),
        };

    Future<void> expectError(
      String provider,
      Object error,
      String? expected,
    ) async {
      final (serviceCall, signIn) = signIns[provider]!;
      when(serviceCall).thenAnswer((_) => Future.error(error));

      expect(await signIn(), isFalse, reason: '$provider $error');

      expect(authController.errorMessage, expected, reason: '$provider $error');
      expect(authController.isLoading, isFalse);
    }

    for (final provider in ['google', 'facebook', 'guest']) {
      test('$provider setup errors say it is unavailable', () async {
        for (final code in [
          'operation-not-allowed',
          'admin-restricted-operation',
          'unauthorized-domain',
          'invalid-oauth-client-id',
          'invalid-api-key',
          'api-key-not-valid.-please-pass-a-valid-api-key.',
          'invalid-app-id',
          'app-not-authorized',
          'auth-domain-config-required',
          'configuration-not-found',
          'operation-not-supported-in-this-environment',
          'google-sdk-unavailable',
          'facebook-sdk-unavailable',
        ]) {
          await expectError(
            provider,
            FirebaseAuthException(code: code),
            'auth.error.${provider}_unavailable',
          );
        }
      });

      test('$provider unexpected errors never expose raw details', () async {
        for (final error in [
          FirebaseAuthException(code: 'internal-error', message: 'secret'),
          Exception('secret'),
          StateError('secret'),
        ]) {
          await expectError(provider, error, 'auth.error.${provider}_failed');
        }
      });

      test('$provider cancellation stays silent', () async {
        for (final code in [
          'ERROR_ABORTED_BY_USER',
          'popup-closed-by-user',
          'cancelled-popup-request',
          'web-context-canceled',
        ]) {
          await expectError(provider, FirebaseAuthException(code: code), null);
        }
      });
    }

    test('actionable errors have their own message', () async {
      for (final MapEntry(:key, :value) in {
        'popup-blocked': 'auth.error.popup_blocked',
        'web-storage-unsupported': 'auth.error.web_storage_unsupported',
        'network-request-failed': 'auth.error.network',
        'account-exists-with-different-credential': 'auth.error.account_exists',
        'user-disabled': 'auth.error.user_disabled',
      }.entries) {
        await expectError('google', FirebaseAuthException(code: key), value);
      }
    });

    test(
      'popup-timeout and TimeoutException report provider failures',
      () async {
        for (final provider in ['google', 'facebook', 'guest']) {
          await expectError(
            provider,
            FirebaseAuthException(code: 'popup-timeout'),
            'auth.error.${provider}_failed',
          );
          await expectError(
            provider,
            TimeoutException('timed out'),
            'auth.error.${provider}_failed',
          );
        }
      },
    );

    test(
      'cancelSocialSignIn clears loading and ignores late completion',
      () async {
        final completer = Completer<UserCredential>();
        when(
          () => mockAuthService.signInWithFacebook(),
        ).thenAnswer((_) => completer.future);

        final future = authController.signInWithFacebook();
        expect(authController.isLoading, isTrue);
        expect(authController.isSocialSignInLoading, isTrue);

        authController.cancelSocialSignIn();
        expect(authController.isLoading, isFalse);
        expect(authController.isSocialSignInLoading, isFalse);
        expect(authController.errorMessage, isNull);

        completer.completeError(FirebaseAuthException(code: 'popup-timeout'));
        expect(await future, isFalse);
        expect(authController.isLoading, isFalse);
        expect(authController.errorMessage, isNull);
      },
    );

    test('a retry clears the previous error', () async {
      await expectError(
        'guest',
        Exception('offline'),
        'auth.error.guest_failed',
      );
      when(
        () => mockAuthService.signInAsGuest(),
      ).thenAnswer((_) async => mockUserCredential);

      expect(await authController.signInAsGuest(), isTrue);

      expect(authController.errorMessage, isNull);
    });
  });

  group('AuthController', () {
    test(
      'Facebook provider misconfiguration sets an actionable error',
      () async {
        when(
          () => mockAuthService.signInWithFacebook(),
        ).thenThrow(FirebaseAuthException(code: 'operation-not-allowed'));

        await authController.signInWithFacebook();

        expect(authController.errorMessage, 'auth.error.facebook_unavailable');
        expect(authController.isLoading, false);
      },
    );

    test('initial state is correct', () {
      expect(authController.isLogin, true);
      expect(authController.isLoading, false);
      expect(authController.errorMessage, null);
      expect(authController.successMessage, null);
    });

    test('isLogin toggle clears messages', () {
      authController.isLogin = false;
      expect(authController.isLogin, false);
      expect(authController.errorMessage, null);
    });

    test('authenticate calls signIn when isLogin is true', () async {
      const email = 'test@test.com';
      const password = 'password';

      when(
        () => mockAuthService.signIn(
          email: email,
          password: password,
          rememberMe: any(named: 'rememberMe'),
        ),
      ).thenAnswer((_) async => mockUserCredential);

      await authController.authenticate(email: email, password: password);

      verify(
        () => mockAuthService.signIn(
          email: email,
          password: password,
          rememberMe: false,
        ),
      ).called(1);
      verifyNever(
        () => mockCollectionService.getCollectionsForUser('test-uid'),
      );
      verifyNever(() => mockCollectionService.addCollection(any()));
      expect(authController.isLoading, false);
    });

    test(
      'authenticate calls signUp without a separate terms agreement',
      () async {
        const email = 'test@test.com';
        const password = 'password';
        authController.isLogin = false;

        when(
          () => mockAuthService.signUp(email: email, password: password),
        ).thenAnswer((_) async => mockUserCredential);

        await authController.authenticate(email: email, password: password);

        verify(
          () => mockAuthService.signUp(email: email, password: password),
        ).called(1);
        verifyNever(
          () => mockCollectionService.getCollectionsForUser('test-uid'),
        );
        verifyNever(() => mockCollectionService.addCollection(any()));
      },
    );

    test('guest email upgrade leaves a registered session', () async {
      final guest = MockUser();
      when(() => guest.uid).thenReturn('guest-uid');
      when(() => guest.isAnonymous).thenReturn(true);
      final registered = MockUser();
      when(() => registered.uid).thenReturn('guest-uid');
      when(() => registered.isAnonymous).thenReturn(false);
      when(() => registered.email).thenReturn('new@example.com');

      when(() => mockAuthService.currentUser).thenReturn(guest);
      when(
        () => mockAuthService.authStateChanges,
      ).thenAnswer((_) => Stream<User?>.value(guest));

      final controller = UserController(
        mockAuthService,
        mockLogger,
        translate: (String key) => key,
      );
      addTearDown(controller.dispose);
      controller.isLogin = false;

      when(
        () => mockAuthService.signUp(
          email: 'new@example.com',
          password: 'password123',
        ),
      ).thenAnswer((_) async {
        when(() => mockAuthService.currentUser).thenReturn(registered);
        return mockUserCredential;
      });

      await controller.authenticate(
        email: 'new@example.com',
        password: 'password123',
      );

      expect(controller.errorMessage, isNull);
      expect(controller.isAnonymous, isFalse);
      expect(controller.email, 'new@example.com');
    });

    test(
      'guest email upgrade that stays anonymous surfaces an error',
      () async {
        final guest = MockUser();
        when(() => guest.uid).thenReturn('guest-uid');
        when(() => guest.isAnonymous).thenReturn(true);

        when(() => mockAuthService.currentUser).thenReturn(guest);
        when(
          () => mockAuthService.authStateChanges,
        ).thenAnswer((_) => Stream<User?>.value(guest));

        final controller = UserController(
          mockAuthService,
          mockLogger,
          translate: (String key) => key,
        );
        addTearDown(controller.dispose);
        controller.isLogin = false;

        when(() => mockUserCredential.user).thenReturn(guest);
        when(
          () => mockAuthService.signUp(
            email: 'new@example.com',
            password: 'password123',
          ),
        ).thenAnswer((_) async => mockUserCredential);

        await controller.authenticate(
          email: 'new@example.com',
          password: 'password123',
        );

        expect(controller.isAnonymous, isTrue);
        expect(controller.isLoading, isFalse);
        expect(controller.errorMessage, 'auth.error.guest_upgrade_incomplete');
      },
    );

    test('guest Google upgrade leaves a registered session', () async {
      final guest = MockUser();
      when(() => guest.uid).thenReturn('guest-uid');
      when(() => guest.isAnonymous).thenReturn(true);
      final registered = MockUser();
      when(() => registered.uid).thenReturn('guest-uid');
      when(() => registered.isAnonymous).thenReturn(false);
      when(() => registered.email).thenReturn('guest@example.com');
      when(() => registered.displayName).thenReturn('Guest User');

      when(() => mockAuthService.currentUser).thenReturn(guest);
      when(
        () => mockAuthService.authStateChanges,
      ).thenAnswer((_) => Stream<User?>.value(guest));

      final controller = UserController(
        mockAuthService,
        mockLogger,
        translate: (String key) => key,
      );
      addTearDown(controller.dispose);

      when(() => mockAuthService.signInWithGoogle()).thenAnswer((_) async {
        when(() => mockAuthService.currentUser).thenReturn(registered);
        return mockUserCredential;
      });

      expect(await controller.signInWithGoogle(), isTrue);
      expect(controller.errorMessage, isNull);
      expect(controller.isAnonymous, isFalse);
      expect(controller.email, 'guest@example.com');
    });

    test(
      'guest Google upgrade that stays anonymous surfaces an error',
      () async {
        final guest = MockUser();
        when(() => guest.uid).thenReturn('guest-uid');
        when(() => guest.isAnonymous).thenReturn(true);

        when(() => mockAuthService.currentUser).thenReturn(guest);
        when(
          () => mockAuthService.authStateChanges,
        ).thenAnswer((_) => Stream<User?>.value(guest));

        final controller = UserController(
          mockAuthService,
          mockLogger,
          translate: (String key) => key,
        );
        addTearDown(controller.dispose);

        when(
          () => mockAuthService.signInWithGoogle(),
        ).thenAnswer((_) async => mockUserCredential);

        expect(await controller.signInWithGoogle(), isFalse);
        expect(controller.isAnonymous, isTrue);
        expect(controller.errorMessage, 'auth.error.guest_upgrade_incomplete');
      },
    );

    test('guest Google already-in-use keeps the guest session', () async {
      final guest = MockUser();
      when(() => guest.uid).thenReturn('guest-uid');
      when(() => guest.isAnonymous).thenReturn(true);

      when(() => mockAuthService.currentUser).thenReturn(guest);
      when(
        () => mockAuthService.authStateChanges,
      ).thenAnswer((_) => Stream<User?>.value(guest));

      final controller = UserController(
        mockAuthService,
        mockLogger,
        translate: (String key) => key,
      );
      addTearDown(controller.dispose);

      when(() => mockAuthService.signInWithGoogle()).thenAnswer(
        (_) => Future.error(
          FirebaseAuthException(code: 'credential-already-in-use'),
        ),
      );

      expect(await controller.signInWithGoogle(), isFalse);
      expect(controller.isAnonymous, isTrue);
      expect(controller.errorMessage, 'auth.error.credential_already_in_use');
    });

    test('signInAsGuest calls auth service guest sign-in', () async {
      when(
        () => mockAuthService.signInAsGuest(),
      ).thenAnswer((_) async => mockUserCredential);

      expect(await authController.signInAsGuest(), isTrue);

      verify(() => mockAuthService.signInAsGuest()).called(1);
      verifyNever(
        () => mockCollectionService.getCollectionsForUser('test-uid'),
      );
      verifyNever(() => mockCollectionService.addCollection(any()));
      expect(authController.isLoading, false);
      expect(authController.errorMessage, null);
    });

    test('changeEmail sets success message on success', () async {
      when(
        () => mockAuthService.changeEmail(
          currentPassword: 'password',
          newEmail: 'new@test.com',
        ),
      ).thenAnswer((_) async {});

      await authController.changeEmail(
        currentPassword: 'password',
        newEmail: 'new@test.com',
      );

      verify(
        () => mockAuthService.changeEmail(
          currentPassword: 'password',
          newEmail: 'new@test.com',
        ),
      ).called(1);
      expect(authController.successMessage, 'profile.change_email_sent');
      expect(authController.errorMessage, null);
      expect(authController.isLoading, false);
    });

    test('changeEmail rejects empty email without calling service', () async {
      await authController.changeEmail(
        currentPassword: 'password',
        newEmail: '   ',
      );

      verifyNever(
        () => mockAuthService.changeEmail(
          currentPassword: any(named: 'currentPassword'),
          newEmail: any(named: 'newEmail'),
        ),
      );
      expect(authController.errorMessage, 'profile.new_email_prompt');
    });

    test('changeEmail sets error message on failure', () async {
      when(
        () => mockAuthService.changeEmail(
          currentPassword: 'password',
          newEmail: 'new@test.com',
        ),
      ).thenThrow(Exception('reauth failed'));

      await authController.changeEmail(
        currentPassword: 'password',
        newEmail: 'new@test.com',
      );

      expect(authController.errorMessage, isNotNull);
      expect(authController.successMessage, null);
      expect(authController.isLoading, false);
    });

    test('forgotPassword sets success message on success', () async {
      when(
        () => mockAuthService.sendPasswordResetEmail('test@test.com'),
      ).thenAnswer((_) async {});

      await authController.forgotPassword('test@test.com');

      expect(authController.successMessage, 'auth.reset.email_sent');
      expect(authController.errorMessage, null);
    });
  });

  test('deletion asks for a password linked without an auth event', () {
    final linked = MockUser();
    final password = MockUserInfo();
    when(() => password.providerId).thenReturn('password');
    when(() => mockUser.providerData).thenReturn([]);
    when(() => linked.providerData).thenReturn([password]);
    expect(authController.deletionRequiresPassword, isFalse);

    when(() => mockAuthService.currentUser).thenReturn(linked);

    expect(authController.deletionRequiresPassword, isTrue);
  });

  group('hasPasswordProvider', () {
    MockUserInfo provider(String id) {
      final info = MockUserInfo();
      when(() => info.providerId).thenReturn(id);
      return info;
    }

    test('is true for a password account', () {
      final password = provider(EmailAuthProvider.PROVIDER_ID);
      when(() => mockUser.providerData).thenReturn([password]);

      expect(authController.hasPasswordProvider, isTrue);
    });

    test('is false for a provider-only account', () {
      final google = provider(GoogleAuthProvider.PROVIDER_ID);
      when(() => mockUser.providerData).thenReturn([google]);

      expect(authController.hasPasswordProvider, isFalse);
    });

    test('is false for a guest', () {
      when(() => mockUser.isAnonymous).thenReturn(true);
      when(() => mockUser.providerData).thenReturn([]);

      expect(authController.hasPasswordProvider, isFalse);
    });

    test('picks up a password linked without an auth event', () {
      final linked = MockUser();
      final password = provider(EmailAuthProvider.PROVIDER_ID);
      when(() => mockUser.providerData).thenReturn([]);
      when(() => linked.providerData).thenReturn([password]);
      expect(authController.hasPasswordProvider, isFalse);

      when(() => mockAuthService.currentUser).thenReturn(linked);

      expect(authController.hasPasswordProvider, isTrue);
    });
  });

  group('deleteAccount', () {
    setUp(() {
      when(() => mockAuthService.getUserId()).thenReturn('test-uid');
    });

    test(
      'first attempt reauthenticates and deletes in a single call',
      () async {
        when(
          () => mockAuthService.deleteAccount(password: any(named: 'password')),
        ).thenAnswer((_) async {});

        expect(
          await authController.deleteAccount(password: 'test-input-value'),
          isTrue,
        );
        verify(
          () => mockAuthService.deleteAccount(password: 'test-input-value'),
        ).called(1);
        expect(authController.errorMessage, isNull);
        expect(authController.isLoading, isFalse);
      },
    );

    test(
      'provider account deletes in a single attempt without a password',
      () async {
        when(
          () => mockAuthService.deleteAccount(password: any(named: 'password')),
        ).thenAnswer((_) async {});

        expect(await authController.deleteAccount(), isTrue);
        verify(() => mockAuthService.deleteAccount(password: null)).called(1);
        expect(authController.errorMessage, isNull);
      },
    );

    test('wrong password aborts with a clear error message', () async {
      when(
        () => mockAuthService.deleteAccount(password: any(named: 'password')),
      ).thenThrow(FirebaseAuthException(code: 'wrong-password'));

      expect(await authController.deleteAccount(password: 'wrong'), isFalse);
      expect(authController.errorMessage, 'auth.error.wrong_password');
      expect(authController.isLoading, isFalse);
    });

    test('cancelling reauthentication aborts with a clear message', () async {
      when(
        () => mockAuthService.deleteAccount(password: any(named: 'password')),
      ).thenThrow(FirebaseAuthException(code: 'ERROR_ABORTED_BY_USER'));

      expect(await authController.deleteAccount(), isFalse);
      expect(authController.errorMessage, 'profile.delete_account_cancelled');
      expect(authController.isLoading, isFalse);
    });

    test('a generic failure returns false with an error message', () async {
      when(
        () => mockAuthService.deleteAccount(password: any(named: 'password')),
      ).thenThrow(Exception('network'));

      expect(await authController.deleteAccount(), isFalse);
      expect(authController.errorMessage, 'profile.error_delete_account');
    });

    test('every false return produces visible feedback', () async {
      for (final error in [
        FirebaseAuthException(code: 'requires-recent-login'),
        FirebaseAuthException(code: 'ERROR_ABORTED_BY_USER'),
        FirebaseAuthException(code: 'wrong-password'),
        FirebaseAuthException(code: 'user-mismatch'),
        Exception('network'),
      ]) {
        when(
          () => mockAuthService.deleteAccount(password: any(named: 'password')),
        ).thenThrow(error);

        expect(await authController.deleteAccount(), isFalse);
        expect(
          authController.errorMessage,
          isNotNull,
          reason: 'false return for $error must produce visible feedback',
        );
      }
    });
  });
}
