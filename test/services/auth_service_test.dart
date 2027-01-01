import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_facebook_auth/flutter_facebook_auth.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/interfaces/i_collection_repository.dart';
import 'package:foodsavr/interfaces/i_error_reporter.dart';
import 'package:foodsavr/interfaces/i_account_data_repository.dart';
import 'package:foodsavr/services/secure_storage_service.dart';
import 'package:foodsavr/services/collection_service.dart';
import 'package:foodsavr/validation/validators/collection_model_validator.dart';
import 'package:foodsavr/services/firebase_auth_service.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late MockAccountDataRepository dataRepository;
  late MockSecureStorage secureStorage;
  late MockFirebaseAuth mockFirebaseAuth;
  late MockGoogleSignIn mockGoogleSignIn;
  late MockFacebookAuth mockFacebookAuth;
  late AuthService authService;
  late MockUserCredential mockUserCredential;
  late MockLogger mockLogger;
  late MockErrorReporter errorReporter;

  setUpAll(() {
    registerFallbackValue(FakeAuthCredential());
    registerFallbackValue(Uri());
    registerFallbackValue(GoogleAuthProvider());
  });

  setUp(() {
    dataRepository = MockAccountDataRepository();
    when(() => dataRepository.deleteForUser(any())).thenAnswer((_) async {});
    secureStorage = MockSecureStorage();
    when(() => secureStorage.clearStoreTokens()).thenAnswer((_) async {});
    mockFirebaseAuth = MockFirebaseAuth();
    mockGoogleSignIn = MockGoogleSignIn();
    mockFacebookAuth = MockFacebookAuth();
    mockUserCredential = MockUserCredential();
    mockLogger = MockLogger();
    errorReporter = MockErrorReporter();
    when(
      () =>
          errorReporter.recordError(any(), any(), reason: any(named: 'reason')),
    ).thenAnswer((_) async {});
    when(() => mockGoogleSignIn.initialize()).thenAnswer((_) async {});
    when(() => mockFirebaseAuth.currentUser).thenReturn(null);
    authService = AuthService(
      mockFirebaseAuth,
      googleSignIn: mockGoogleSignIn,
      facebookAuth: mockFacebookAuth,
      supportsPersistence: true,
      isWeb: false,
      accountDataRepository: dataRepository,
      secureStorage: secureStorage,
      logger: mockLogger,
      errorReporter: errorReporter,
    );
  });

  group('account linking', () {
    late MockUser user;

    setUp(() {
      user = MockUser();
      when(() => user.isAnonymous).thenReturn(false);
      when(
        () => user.linkWithCredential(any()),
      ).thenAnswer((_) async => mockUserCredential);
      when(() => mockFirebaseAuth.currentUser).thenReturn(user);
    });

    AuthCredential linkedCredential() =>
        verify(() => user.linkWithCredential(captureAny())).captured.single
            as AuthCredential;

    test('links an email and password to the current user', () async {
      await authService.linkPasswordCredential(
        email: 'kari@example.com',
        password: 'secret-123',
      );

      expect(linkedCredential().providerId, EmailAuthProvider.PROVIDER_ID);
    });

    test('links Google through the native SDK', () async {
      final account = MockGoogleSignInAccount();
      when(
        () => account.authentication,
      ).thenReturn(MockGoogleSignInAuthentication());
      when(
        () => mockGoogleSignIn.authenticate(),
      ).thenAnswer((_) async => account);

      await authService.linkGoogleProvider();

      expect(linkedCredential().providerId, GoogleAuthProvider.PROVIDER_ID);
    });

    test('a canceled Facebook login links nothing', () async {
      final result = MockLoginResult();
      when(() => result.status).thenReturn(LoginStatus.cancelled);
      when(() => mockFacebookAuth.login()).thenAnswer((_) async => result);

      await expectLater(
        authService.linkFacebookProvider(),
        throwsAuthCode('ERROR_ABORTED_BY_USER'),
      );
      verifyNever(() => user.linkWithCredential(any()));
    });

    test('refuses to link a guest or a signed-out session', () async {
      for (final current in [user, null]) {
        when(() => user.isAnonymous).thenReturn(true);
        when(() => mockFirebaseAuth.currentUser).thenReturn(current);

        for (final link in [
          () => authService.linkPasswordCredential(
            email: 'kari@example.com',
            password: 'secret-123',
          ),
          authService.linkGoogleProvider,
          authService.linkFacebookProvider,
        ]) {
          await expectLater(link(), throwsAuthCode('no-current-user'));
        }
      }
      verifyNever(() => user.linkWithCredential(any()));
    });
  });

  group('changeEmail', () {
    const email = 'old@example.com';
    late MockUser user;

    setUp(() {
      user = MockUser();
      when(() => user.isAnonymous).thenReturn(false);
      when(() => user.email).thenReturn(email);
      when(
        () => user.reauthenticateWithCredential(any()),
      ).thenAnswer((_) async => mockUserCredential);
      when(() => user.verifyBeforeUpdateEmail(any())).thenAnswer((_) async {});
      when(() => mockFirebaseAuth.currentUser).thenReturn(user);
    });

    test(
      'a password account reauthenticates and verifies the new email',
      () async {
        final password = MockUserInfo();
        when(
          () => password.providerId,
        ).thenReturn(EmailAuthProvider.PROVIDER_ID);
        when(() => user.providerData).thenReturn([password]);

        await authService.changeEmail(
          currentPassword: 'secret-123',
          newEmail: 'new@example.com',
        );

        final credential =
            verify(
                  () => user.reauthenticateWithCredential(captureAny()),
                ).captured.single
                as AuthCredential;
        expect(credential.providerId, EmailAuthProvider.PROVIDER_ID);
        verify(() => user.verifyBeforeUpdateEmail('new@example.com')).called(1);
      },
    );

    test(
      'a provider-only account is rejected before any reauthentication',
      () async {
        final google = MockUserInfo();
        when(
          () => google.providerId,
        ).thenReturn(GoogleAuthProvider.PROVIDER_ID);
        when(() => user.providerData).thenReturn([google]);

        await expectLater(
          authService.changeEmail(
            currentPassword: 'anything',
            newEmail: 'new@example.com',
          ),
          throwsAuthCode('operation-not-allowed-in-current-mode'),
        );

        verifyNever(() => user.reauthenticateWithCredential(any()));
        verifyNever(() => user.verifyBeforeUpdateEmail(any()));
      },
    );

    test('a guest or signed-out session is rejected', () async {
      when(() => user.providerData).thenReturn([]);
      when(() => user.isAnonymous).thenReturn(true);
      await expectLater(
        authService.changeEmail(
          currentPassword: 'secret-123',
          newEmail: 'new@example.com',
        ),
        throwsAuthCode('no-current-user'),
      );

      when(() => mockFirebaseAuth.currentUser).thenReturn(null);
      await expectLater(
        authService.changeEmail(
          currentPassword: 'secret-123',
          newEmail: 'new@example.com',
        ),
        throwsAuthCode('no-current-user'),
      );

      verifyNever(() => user.reauthenticateWithCredential(any()));
      verifyNever(() => user.verifyBeforeUpdateEmail(any()));
    });
  });

  group('AuthService on web', () {
    late AuthService webAuthService;

    setUp(() {
      webAuthService = AuthService(
        mockFirebaseAuth,
        googleSignIn: mockGoogleSignIn,
        facebookAuth: mockFacebookAuth,
        supportsPersistence: true,
        isWeb: true,
        accountDataRepository: dataRepository,
        secureStorage: secureStorage,
        logger: mockLogger,
        errorReporter: errorReporter,
      );
      when(
        () => mockFirebaseAuth.signInWithPopup(any()),
      ).thenAnswer((_) async => mockUserCredential);
    });

    test('signInWithGoogle uses the Firebase popup', () async {
      final result = await webAuthService.signInWithGoogle();

      expect(result, mockUserCredential);
      final provider =
          verify(
                () => mockFirebaseAuth.signInWithPopup(captureAny()),
              ).captured.single
              as AuthProvider;
      expect(provider.providerId, GoogleAuthProvider.PROVIDER_ID);
      verifyNever(() => mockGoogleSignIn.initialize());
      verifyNever(() => mockGoogleSignIn.authenticate());
    });

    test('guest Google upgrade links through the web popup', () async {
      final guest = MockUser();
      when(() => guest.isAnonymous).thenReturn(true);
      when(() => mockFirebaseAuth.currentUser).thenReturn(guest);
      when(
        () => guest.linkWithPopup(any()),
      ).thenAnswer((_) async => mockUserCredential);

      final result = await webAuthService.signInWithGoogle();

      expect(result, mockUserCredential);
      final provider =
          verify(() => guest.linkWithPopup(captureAny())).captured.single
              as AuthProvider;
      expect(provider.providerId, GoogleAuthProvider.PROVIDER_ID);
      verifyNever(() => mockFirebaseAuth.signInWithPopup(any()));
      verifyNever(() => mockGoogleSignIn.authenticate());
    });

    test(
      'web guest Google upgrade surfaces already-in-use without replacing the session',
      () async {
        final guest = MockUser();
        when(() => guest.isAnonymous).thenReturn(true);
        when(() => mockFirebaseAuth.currentUser).thenReturn(guest);
        when(
          () => guest.linkWithPopup(any()),
        ).thenThrow(FirebaseAuthException(code: 'credential-already-in-use'));

        await expectLater(
          webAuthService.signInWithGoogle(),
          throwsAuthCode('credential-already-in-use'),
        );
        verifyNever(() => mockFirebaseAuth.signInWithPopup(any()));
        expect(mockFirebaseAuth.currentUser, same(guest));
      },
    );

    test('signInWithFacebook uses the Firebase popup', () async {
      final result = await webAuthService.signInWithFacebook();

      expect(result, mockUserCredential);
      final provider =
          verify(
                () => mockFirebaseAuth.signInWithPopup(captureAny()),
              ).captured.single
              as AuthProvider;
      expect(provider.providerId, FacebookAuthProvider.PROVIDER_ID);
      verifyNever(() => mockFacebookAuth.login());
    });

    test(
      'Facebook reports a disabled web provider without OAuth details',
      () async {
        when(() => mockFirebaseAuth.signInWithPopup(any())).thenThrow(
          FirebaseAuthException(
            code: 'operation-not-allowed',
            message: 'sensitive provider response',
          ),
        );

        await expectLater(
          webAuthService.signInWithFacebook(),
          throwsA(isA<FirebaseAuthException>()),
        );

        final report = verify(
          () => errorReporter.recordError(
            captureAny(),
            any(),
            reason: 'Facebook sign-in',
          ),
        ).captured.single;
        expect(report.toString(), contains('operation-not-allowed'));
        expect(
          report.toString(),
          isNot(contains('sensitive provider response')),
        );
        verifyNever(() => mockFacebookAuth.login());
      },
    );

    test('closing the popup maps to an aborted sign-in', () async {
      when(
        () => mockFirebaseAuth.signInWithPopup(any()),
      ).thenThrow(FirebaseAuthException(code: 'popup-closed-by-user'));

      expect(
        () => webAuthService.signInWithGoogle(),
        throwsA(
          isA<FirebaseAuthException>().having(
            (e) => e.code,
            'code',
            'ERROR_ABORTED_BY_USER',
          ),
        ),
      );
    });

    test(
      'signInWithFacebook times out with popup-timeout on hanging popup',
      () async {
        final fastTimeoutWebAuth = AuthService.withPopupTimeout(
          mockFirebaseAuth,
          googleSignIn: mockGoogleSignIn,
          facebookAuth: mockFacebookAuth,
          supportsPersistence: true,
          isWeb: true,
          accountDataRepository: dataRepository,
          secureStorage: secureStorage,
          logger: mockLogger,
          errorReporter: errorReporter,
          popupTimeout: const Duration(milliseconds: 20),
        );
        when(
          () => mockFirebaseAuth.signInWithPopup(any()),
        ).thenAnswer((_) => Completer<UserCredential>().future);

        await expectLater(
          fastTimeoutWebAuth.signInWithFacebook(),
          throwsAuthCode('popup-timeout'),
        );
        verify(
          () => errorReporter.recordError(
            any(),
            any(),
            reason: 'Facebook sign-in',
          ),
        ).called(1);
      },
    );

    test(
      'linkFacebookProvider and linkGoogleProvider normalize popup cancel and time out',
      () async {
        final fastTimeoutWebAuth = AuthService.withPopupTimeout(
          mockFirebaseAuth,
          googleSignIn: mockGoogleSignIn,
          facebookAuth: mockFacebookAuth,
          supportsPersistence: true,
          isWeb: true,
          accountDataRepository: dataRepository,
          secureStorage: secureStorage,
          logger: mockLogger,
          errorReporter: errorReporter,
          popupTimeout: const Duration(milliseconds: 20),
        );
        final user = MockUser();
        when(() => user.isAnonymous).thenReturn(false);
        when(() => mockFirebaseAuth.currentUser).thenReturn(user);

        for (final link in [
          fastTimeoutWebAuth.linkFacebookProvider,
          fastTimeoutWebAuth.linkGoogleProvider,
        ]) {
          for (final cancelCode in [
            'popup-closed-by-user',
            'cancelled-popup-request',
          ]) {
            when(
              () => user.linkWithPopup(any()),
            ).thenThrow(FirebaseAuthException(code: cancelCode));

            await expectLater(link(), throwsAuthCode('ERROR_ABORTED_BY_USER'));
          }

          when(
            () => user.linkWithPopup(any()),
          ).thenAnswer((_) => Completer<UserCredential>().future);

          await expectLater(link(), throwsAuthCode('popup-timeout'));
        }
      },
    );

    test(
      'deleteAccount web reauthenticate normalizes cancel and times out',
      () async {
        final fastTimeoutWebAuth = AuthService.withPopupTimeout(
          mockFirebaseAuth,
          googleSignIn: mockGoogleSignIn,
          facebookAuth: mockFacebookAuth,
          supportsPersistence: true,
          isWeb: true,
          accountDataRepository: dataRepository,
          secureStorage: secureStorage,
          logger: mockLogger,
          errorReporter: errorReporter,
          popupTimeout: const Duration(milliseconds: 20),
        );
        final user = MockUser();
        final facebookInfo = MockUserInfo();
        when(
          () => facebookInfo.providerId,
        ).thenReturn(FacebookAuthProvider.PROVIDER_ID);
        when(() => user.isAnonymous).thenReturn(false);
        when(() => user.uid).thenReturn('uid-1');
        when(() => user.providerData).thenReturn([facebookInfo]);
        when(() => mockFirebaseAuth.currentUser).thenReturn(user);

        when(
          () => user.reauthenticateWithPopup(any()),
        ).thenThrow(FirebaseAuthException(code: 'popup-closed-by-user'));
        await expectLater(
          fastTimeoutWebAuth.deleteAccount(),
          throwsAuthCode('ERROR_ABORTED_BY_USER'),
        );

        when(
          () => user.reauthenticateWithPopup(any()),
        ).thenAnswer((_) => Completer<UserCredential>().future);
        await expectLater(
          fastTimeoutWebAuth.deleteAccount(),
          throwsAuthCode('popup-timeout'),
        );
      },
    );
  });

  group('default provisioning', () {
    const uid = 'test-user';
    const email = 'test@example.com';
    const password = 'password123';
    late MockCollectionRepository repository;
    late CollectionService collections;

    setUp(() {
      repository = MockCollectionRepository();
      when(() => repository.getCollections(uid)).thenAnswer((_) async => []);
      collections = CollectionService(
        repository,
        CollectionModelValidator(),
        mockLogger,
      );
      final user = MockUser();
      when(() => user.uid).thenReturn(uid);
      when(() => user.isAnonymous).thenReturn(true);
      when(() => mockUserCredential.user).thenReturn(user);
      when(() => mockFirebaseAuth.currentUser).thenReturn(user);
      when(
        () => mockFirebaseAuth.setPersistence(Persistence.SESSION),
      ).thenAnswer((_) async {});
      when(
        () => mockFirebaseAuth.signInAnonymously(),
      ).thenAnswer((_) async => mockUserCredential);
      when(
        () => user.linkWithCredential(any()),
      ).thenAnswer((_) async => mockUserCredential);
      when(
        () => mockFirebaseAuth.signInWithEmailAndPassword(
          email: email,
          password: password,
        ),
      ).thenAnswer((_) async => mockUserCredential);
      when(
        () => mockFirebaseAuth.createUserWithEmailAndPassword(
          email: email,
          password: password,
        ),
      ).thenAnswer((_) async => mockUserCredential);
    });

    for (final method in ['sign-up', 'sign-in', 'guest', 'guest-to-email']) {
      test('$method creates no inventory or shopping list', () async {
        if (method == 'sign-up') {
          when(() => mockFirebaseAuth.currentUser).thenReturn(null);
        }
        final signIn = switch (method) {
          'sign-in' => () => authService.signIn(
            email: email,
            password: password,
          ),
          'guest' => authService.signInAsGuest,
          _ => () => authService.signUp(email: email, password: password),
        };

        expect(await signIn(), mockUserCredential);

        expect(await collections.getCollectionsForUser(uid), isEmpty);
        // The only repository call is the read above.
        verify(() => repository.getCollections(uid)).called(1);
        verifyNoMoreInteractions(repository);
        verifyZeroInteractions(dataRepository);
      });
    }
  });

  group('AuthService', () {
    const email = 'test@example.com';
    const password = 'password123';

    test(
      'signIn with rememberMe=false (default) sets Persistence.SESSION',
      () async {
        when(
          () => mockFirebaseAuth.signInWithEmailAndPassword(
            email: email,
            password: password,
          ),
        ).thenAnswer((_) async => mockUserCredential);

        when(
          () => mockFirebaseAuth.setPersistence(Persistence.SESSION),
        ).thenAnswer((_) async {});

        await authService.signIn(email: email, password: password);

        verify(
          () => mockFirebaseAuth.setPersistence(Persistence.SESSION),
        ).called(1);
        verify(
          () => mockFirebaseAuth.signInWithEmailAndPassword(
            email: email,
            password: password,
          ),
        ).called(1);
      },
    );

    test('signIn with rememberMe=true sets Persistence.LOCAL', () async {
      when(
        () => mockFirebaseAuth.signInWithEmailAndPassword(
          email: email,
          password: password,
        ),
      ).thenAnswer((_) async => mockUserCredential);

      when(
        () => mockFirebaseAuth.setPersistence(Persistence.LOCAL),
      ).thenAnswer((_) async {});

      await authService.signIn(
        email: email,
        password: password,
        rememberMe: true,
      );

      verify(
        () => mockFirebaseAuth.setPersistence(Persistence.LOCAL),
      ).called(1);
      verify(
        () => mockFirebaseAuth.signInWithEmailAndPassword(
          email: email,
          password: password,
        ),
      ).called(1);
    });

    test('signUp calls createUserWithEmailAndPassword', () async {
      const uid = 'some-uid';
      final mockUser = MockUser();
      when(() => mockUser.uid).thenReturn(uid);
      when(() => mockUserCredential.user).thenReturn(mockUser);
      when(() => mockFirebaseAuth.currentUser).thenReturn(null);
      when(
        () => mockFirebaseAuth.createUserWithEmailAndPassword(
          email: email,
          password: password,
        ),
      ).thenAnswer((_) async => mockUserCredential);

      final result = await authService.signUp(email: email, password: password);

      expect(result, mockUserCredential);
      verify(
        () => mockFirebaseAuth.createUserWithEmailAndPassword(
          email: email,
          password: password,
        ),
      ).called(1);
    });

    test('signUp links credentials when current user is anonymous', () async {
      final mockUser = MockUser();
      when(() => mockFirebaseAuth.currentUser).thenReturn(mockUser);
      when(() => mockUser.isAnonymous).thenReturn(true);
      when(
        () => mockUser.linkWithCredential(any()),
      ).thenAnswer((_) async => mockUserCredential);

      final result = await authService.signUp(email: email, password: password);

      expect(result, mockUserCredential);
      verify(() => mockUser.linkWithCredential(any())).called(1);
      verifyNever(
        () => mockFirebaseAuth.createUserWithEmailAndPassword(
          email: email,
          password: password,
        ),
      );
    });

    test('guest email upgrade surfaces a link failure', () async {
      final mockUser = MockUser();
      when(() => mockFirebaseAuth.currentUser).thenReturn(mockUser);
      when(() => mockUser.isAnonymous).thenReturn(true);
      when(
        () => mockUser.linkWithCredential(any()),
      ).thenThrow(FirebaseAuthException(code: 'email-already-in-use'));

      await expectLater(
        authService.signUp(email: email, password: password),
        throwsAuthCode('email-already-in-use'),
      );
      verifyNever(
        () => mockFirebaseAuth.createUserWithEmailAndPassword(
          email: email,
          password: password,
        ),
      );
    });

    test('sendPasswordResetEmail calls FirebaseAuth', () async {
      when(
        () => mockFirebaseAuth.sendPasswordResetEmail(email: email),
      ).thenAnswer((_) async {});

      await authService.sendPasswordResetEmail(email);

      verify(
        () => mockFirebaseAuth.sendPasswordResetEmail(email: email),
      ).called(1);
    });

    test('signInWithGoogle signs in with Firebase credential', () async {
      final mockAccount = MockGoogleSignInAccount();
      final mockAuth = MockGoogleSignInAuthentication();

      when(() => mockFirebaseAuth.currentUser).thenReturn(null);
      when(
        () => mockGoogleSignIn.authenticate(),
      ).thenAnswer((_) async => mockAccount);
      when(() => mockAccount.authentication).thenReturn(mockAuth);
      when(
        () => mockFirebaseAuth.signInWithCredential(any()),
      ).thenAnswer((_) async => mockUserCredential);

      final result = await authService.signInWithGoogle();

      expect(result, mockUserCredential);
      verifyInOrder([
        () => mockGoogleSignIn.initialize(),
        () => mockGoogleSignIn.authenticate(),
      ]);
      verify(() => mockFirebaseAuth.signInWithCredential(any())).called(1);
    });

    test('guest Google upgrade links the credential in place', () async {
      final guest = MockUser();
      final account = MockGoogleSignInAccount();
      when(() => guest.isAnonymous).thenReturn(true);
      when(() => mockFirebaseAuth.currentUser).thenReturn(guest);
      when(
        () => mockGoogleSignIn.authenticate(),
      ).thenAnswer((_) async => account);
      when(
        () => account.authentication,
      ).thenReturn(MockGoogleSignInAuthentication());
      when(
        () => guest.linkWithCredential(any()),
      ).thenAnswer((_) async => mockUserCredential);

      final result = await authService.signInWithGoogle();

      expect(result, mockUserCredential);
      expect(
        (verify(() => guest.linkWithCredential(captureAny())).captured.single
                as AuthCredential)
            .providerId,
        GoogleAuthProvider.PROVIDER_ID,
      );
      verifyNever(() => mockFirebaseAuth.signInWithCredential(any()));
    });

    test(
      'guest Google upgrade surfaces already-in-use without replacing the session',
      () async {
        final guest = MockUser();
        final account = MockGoogleSignInAccount();
        when(() => guest.isAnonymous).thenReturn(true);
        when(() => mockFirebaseAuth.currentUser).thenReturn(guest);
        when(
          () => mockGoogleSignIn.authenticate(),
        ).thenAnswer((_) async => account);
        when(
          () => account.authentication,
        ).thenReturn(MockGoogleSignInAuthentication());
        when(
          () => guest.linkWithCredential(any()),
        ).thenThrow(FirebaseAuthException(code: 'credential-already-in-use'));

        await expectLater(
          authService.signInWithGoogle(),
          throwsAuthCode('credential-already-in-use'),
        );
        verifyNever(() => mockFirebaseAuth.signInWithCredential(any()));
        verifyNever(() => mockFirebaseAuth.signInWithPopup(any()));
        expect(mockFirebaseAuth.currentUser, same(guest));
      },
    );

    test('signInWithGoogle retries initialization after a failure', () async {
      final mockAccount = MockGoogleSignInAccount();
      final mockAuth = MockGoogleSignInAuthentication();
      var calls = 0;
      when(() => mockGoogleSignIn.initialize()).thenAnswer((_) async {
        if (calls++ == 0) throw Exception('init failed');
      });
      when(
        () => mockGoogleSignIn.authenticate(),
      ).thenAnswer((_) async => mockAccount);
      when(() => mockAccount.authentication).thenReturn(mockAuth);
      when(
        () => mockFirebaseAuth.signInWithCredential(any()),
      ).thenAnswer((_) async => mockUserCredential);

      await expectLater(authService.signInWithGoogle(), throwsException);
      expect(await authService.signInWithGoogle(), mockUserCredential);
      verify(() => mockGoogleSignIn.initialize()).called(2);
    });

    test('signInWithGoogle throws a clear error when canceled', () async {
      when(() => mockGoogleSignIn.authenticate()).thenThrow(
        GoogleSignInException(
          code: GoogleSignInExceptionCode.canceled,
          description: 'The user canceled the sign-in flow.',
        ),
      );

      await expectLater(
        () => authService.signInWithGoogle(),
        throwsA(isA<FirebaseAuthException>()),
      );

      verifyNever(() => mockFirebaseAuth.signInWithCredential(any()));
    });

    for (final code in [
      GoogleSignInExceptionCode.clientConfigurationError,
      GoogleSignInExceptionCode.providerConfigurationError,
    ]) {
      test('signInWithGoogle reports ${code.name} as unavailable', () async {
        when(
          () => mockGoogleSignIn.authenticate(),
        ).thenThrow(GoogleSignInException(code: code));

        await expectLater(
          authService.signInWithGoogle(),
          throwsAuthCode('google-sdk-unavailable'),
        );
        verifyNever(() => mockFirebaseAuth.signInWithCredential(any()));
      });
    }

    for (final error in <Object>[
      MissingPluginException(),
      UnimplementedError(),
    ]) {
      test(
        'signInWithGoogle reports ${error.runtimeType} as unavailable',
        () async {
          when(
            () => mockGoogleSignIn.initialize(),
          ).thenAnswer((_) => Future.error(error));

          await expectLater(
            authService.signInWithGoogle(),
            throwsAuthCode('google-sdk-unavailable'),
          );
          verifyNever(() => mockGoogleSignIn.authenticate());
        },
      );
    }

    test('signInWithGoogle requires an ID token', () async {
      final account = MockGoogleSignInAccount();
      when(
        () => mockGoogleSignIn.authenticate(),
      ).thenAnswer((_) async => account);
      when(
        () => account.authentication,
      ).thenReturn(const GoogleSignInAuthentication(idToken: null));

      await expectLater(
        authService.signInWithGoogle(),
        throwsAuthCode('google-sdk-unavailable'),
      );
      verifyNever(() => mockFirebaseAuth.signInWithCredential(any()));
    });

    test('signInWithGoogle keeps other SDK failures', () async {
      const failure = GoogleSignInException(
        code: GoogleSignInExceptionCode.unknownError,
      );
      when(() => mockGoogleSignIn.authenticate()).thenThrow(failure);

      await expectLater(authService.signInWithGoogle(), throwsA(same(failure)));
    });

    test('signInAsGuest propagates disabled anonymous sign-in', () async {
      when(
        () => mockFirebaseAuth.signInAnonymously(),
      ).thenThrow(FirebaseAuthException(code: 'admin-restricted-operation'));

      await expectLater(
        authService.signInAsGuest(),
        throwsAuthCode('admin-restricted-operation'),
      );
    });

    test(
      'an App Check rejection is reported apart from auth failures',
      () async {
        when(() => mockFirebaseAuth.signInAnonymously()).thenThrow(
          FirebaseAuthException(code: 'firebase-app-check-token-is-invalid.'),
        );

        await expectLater(
          authService.signInAsGuest(),
          throwsAuthCode('firebase-app-check-token-is-invalid.'),
        );

        final report = verify(
          () => errorReporter.recordError(
            captureAny(),
            any(),
            reason: 'App Check',
          ),
        ).captured.single;
        expect(report.toString(), contains('App Check rejected Guest sign-in'));
        verifyNoMoreInteractions(errorReporter);
      },
    );

    test('a rejected guest sign-in is reported as a sign-in failure', () async {
      when(
        () => mockFirebaseAuth.signInAnonymously(),
      ).thenThrow(FirebaseAuthException(code: 'internal-error'));

      await expectLater(
        authService.signInAsGuest(),
        throwsAuthCode('internal-error'),
      );

      verify(
        () => errorReporter.recordError(any(), any(), reason: 'Guest sign-in'),
      ).called(1);
      verifyNoMoreInteractions(errorReporter);
    });

    test('a wrong password is not reported', () async {
      when(
        () => mockFirebaseAuth.setPersistence(Persistence.SESSION),
      ).thenAnswer((_) async {});
      when(
        () => mockFirebaseAuth.signInWithEmailAndPassword(
          email: email,
          password: password,
        ),
      ).thenThrow(FirebaseAuthException(code: 'wrong-password'));

      await expectLater(
        authService.signIn(email: email, password: password),
        throwsAuthCode('wrong-password'),
      );

      verifyZeroInteractions(errorReporter);
    });

    test('signInWithFacebook signs in with Firebase credential', () async {
      final mockResult = MockLoginResult();
      final mockToken = MockAccessToken();

      when(() => mockFacebookAuth.login()).thenAnswer((_) async => mockResult);
      when(() => mockResult.status).thenReturn(LoginStatus.success);
      when(() => mockResult.accessToken).thenReturn(mockToken);
      when(() => mockToken.tokenString).thenReturn('token-string');
      when(
        () => mockFirebaseAuth.signInWithCredential(any()),
      ).thenAnswer((_) async => mockUserCredential);

      final result = await authService.signInWithFacebook();

      expect(result, mockUserCredential);
      verify(() => mockFacebookAuth.login()).called(1);
      verify(() => mockFirebaseAuth.signInWithCredential(any())).called(1);
    });

    test('Facebook SDK failure is distinct from cancellation', () async {
      when(
        () => mockFacebookAuth.login(),
      ).thenAnswer((_) async => LoginResult(status: LoginStatus.failed));

      await expectLater(
        authService.signInWithFacebook(),
        throwsA(
          isA<FirebaseAuthException>().having(
            (e) => e.code,
            'code',
            'facebook-sdk-failed',
          ),
        ),
      );
      verifyNever(() => mockFirebaseAuth.signInWithCredential(any()));
    });

    test(
      'Facebook SDK unavailable after native registration failure',
      () async {
        when(
          () => mockFacebookAuth.login(),
        ).thenThrow(MissingPluginException());

        await expectLater(
          authService.signInWithFacebook(),
          throwsA(
            isA<FirebaseAuthException>().having(
              (e) => e.code,
              'code',
              'facebook-sdk-unavailable',
            ),
          ),
        );
        verify(
          () => errorReporter.recordError(
            any(),
            any(),
            reason: 'Facebook sign-in',
          ),
        ).called(1);
        verifyNever(() => mockFirebaseAuth.signInWithCredential(any()));
      },
    );

    test('signInWithFacebook throws when the user cancels', () async {
      when(
        () => mockFacebookAuth.login(),
      ).thenAnswer((_) async => LoginResult(status: LoginStatus.cancelled));

      await expectLater(
        authService.signInWithFacebook(),
        throwsA(
          isA<FirebaseAuthException>().having(
            (e) => e.code,
            'code',
            'ERROR_ABORTED_BY_USER',
          ),
        ),
      );

      verify(() => mockFacebookAuth.login()).called(1);
      verifyNever(() => mockFirebaseAuth.signInWithCredential(any()));
      verifyZeroInteractions(errorReporter);
    });

    test(
      'guest deletion commits data cleanup before deleting the Auth user',
      () async {
        final user = MockUser();
        when(() => mockFirebaseAuth.currentUser).thenReturn(user);
        when(() => user.isAnonymous).thenReturn(true);
        when(() => user.uid).thenReturn('some-uid');
        when(() => user.delete()).thenAnswer((_) async {});
        await authService.deleteAccount();
        verifyInOrder([
          () => dataRepository.deleteForUser('some-uid'),
          () => user.delete(),
          () => secureStorage.clearStoreTokens(),
        ]);
      },
    );

    test(
      'deletion removes the Auth account even when data cleanup fails',
      () async {
        final user = MockUser();
        when(() => mockFirebaseAuth.currentUser).thenReturn(user);
        when(() => user.isAnonymous).thenReturn(true);
        when(() => user.uid).thenReturn('some-uid');
        when(() => user.delete()).thenAnswer((_) async {});
        final denied = FirebaseException(
          plugin: 'cloud_firestore',
          code: 'permission-denied',
        );
        when(() => dataRepository.deleteForUser('some-uid')).thenThrow(denied);

        await authService.deleteAccount();

        verify(() => dataRepository.deleteForUser('some-uid')).called(1);
        verify(() => user.delete()).called(1);
        verify(() => secureStorage.clearStoreTokens()).called(1);
      },
    );

    test(
      'first deletion attempt reauthenticates before deleting anything',
      () async {
        final user = MockUser();
        final passwordProvider = MockUserInfo();
        when(() => passwordProvider.providerId).thenReturn('password');
        when(() => mockFirebaseAuth.currentUser).thenReturn(user);
        when(() => user.isAnonymous).thenReturn(false);
        when(() => user.uid).thenReturn('some-uid');
        when(() => user.email).thenReturn('user@example.com');
        when(() => user.providerData).thenReturn([passwordProvider]);
        when(() => user.delete()).thenAnswer((_) async {});

        // A password account without a password cannot reauthenticate, and
        // nothing may be deleted in that case.
        await expectLater(
          authService.deleteAccount(),
          throwsAuthCode('requires-recent-login'),
        );
        final rejected = FirebaseAuthException(code: 'wrong-password');
        when(
          () => user.reauthenticateWithCredential(any()),
        ).thenThrow(rejected);
        await expectLater(
          authService.deleteAccount(password: 'wrong'),
          throwsA(same(rejected)),
        );
        verifyZeroInteractions(dataRepository);
        verifyZeroInteractions(secureStorage);
        verifyNever(() => user.delete());

        when(
          () => user.reauthenticateWithCredential(any()),
        ).thenAnswer((_) async => mockUserCredential);
        await authService.deleteAccount(password: 'test-input-value');

        verifyInOrder([
          () => user.reauthenticateWithCredential(any()),
          () => dataRepository.deleteForUser('some-uid'),
          () => user.delete(),
          () => secureStorage.clearStoreTokens(),
        ]);
      },
    );

    test(
      'Google provider account reauthenticates and deletes in a single attempt',
      () async {
        final user = MockUser();
        final googleProvider = MockUserInfo();
        when(
          () => googleProvider.providerId,
        ).thenReturn(GoogleAuthProvider.PROVIDER_ID);
        when(() => mockFirebaseAuth.currentUser).thenReturn(user);
        when(() => user.isAnonymous).thenReturn(false);
        when(() => user.uid).thenReturn('uid-google');
        when(() => user.providerData).thenReturn([googleProvider]);
        when(() => user.delete()).thenAnswer((_) async {});

        final account = MockGoogleSignInAccount();
        when(
          () => mockGoogleSignIn.authenticate(),
        ).thenAnswer((_) async => account);
        when(
          () => account.authentication,
        ).thenReturn(MockGoogleSignInAuthentication());
        AuthCredential? reauthCredential;
        when(() => user.reauthenticateWithCredential(any())).thenAnswer((
          invocation,
        ) async {
          reauthCredential =
              invocation.positionalArguments.first as AuthCredential;
          return mockUserCredential;
        });

        await authService.deleteAccount();

        expect(reauthCredential?.providerId, GoogleAuthProvider.PROVIDER_ID);
        verifyInOrder([
          () => user.reauthenticateWithCredential(any()),
          () => dataRepository.deleteForUser('uid-google'),
          () => user.delete(),
          () => secureStorage.clearStoreTokens(),
        ]);
      },
    );

    test(
      'cancelling provider reauthentication aborts before any data deletion',
      () async {
        final user = MockUser();
        final googleProvider = MockUserInfo();
        when(
          () => googleProvider.providerId,
        ).thenReturn(GoogleAuthProvider.PROVIDER_ID);
        when(() => mockFirebaseAuth.currentUser).thenReturn(user);
        when(() => user.isAnonymous).thenReturn(false);
        when(() => user.uid).thenReturn('uid-cancel');
        when(() => user.providerData).thenReturn([googleProvider]);
        when(() => user.delete()).thenAnswer((_) async {});
        when(() => mockGoogleSignIn.authenticate()).thenThrow(
          GoogleSignInException(code: GoogleSignInExceptionCode.canceled),
        );

        await expectLater(
          authService.deleteAccount(),
          throwsAuthCode('ERROR_ABORTED_BY_USER'),
        );

        verifyNever(() => user.reauthenticateWithCredential(any()));
        verifyNever(() => dataRepository.deleteForUser(any()));
        verifyNever(() => user.delete());
        verifyNever(() => secureStorage.clearStoreTokens());
      },
    );

    test('deleteAccount with no current user does nothing', () async {
      when(() => mockFirebaseAuth.currentUser).thenReturn(null);
      await authService.deleteAccount();
      verifyNever(() => mockFirebaseAuth.signOut());
    });
    test('signOut calls signOut', () async {
      final mockUser = MockUser();
      when(() => mockFirebaseAuth.currentUser).thenReturn(mockUser);
      when(() => mockUser.isAnonymous).thenReturn(false);
      when(() => mockFirebaseAuth.signOut()).thenAnswer((_) async {});

      await authService.signOut();

      verify(() => mockFirebaseAuth.signOut()).called(1);
    });

    test('signInAsGuest calls signInAnonymously', () async {
      when(
        () => mockFirebaseAuth.signInAnonymously(),
      ).thenAnswer((_) async => mockUserCredential);

      final result = await authService.signInAsGuest();

      expect(result, mockUserCredential);
      verify(() => mockFirebaseAuth.signInAnonymously()).called(1);
    });
  });
}

Matcher throwsAuthCode(String code) =>
    throwsA(isA<FirebaseAuthException>().having((e) => e.code, 'code', code));

class FakeAuthCredential extends Fake implements AuthCredential {}

class MockAccessToken extends Mock implements AccessToken {}

class MockFacebookAuth extends Mock implements FacebookAuth {}

class MockAccountDataRepository extends Mock
    implements IAccountDataRepository {}

class MockSecureStorage extends Mock implements SecureStorage {}

class MockUserInfo extends Mock implements UserInfo {}

class MockFirebaseAuth extends Mock implements FirebaseAuth {}

class MockGoogleSignIn extends Mock implements GoogleSignIn {}

class MockGoogleSignInAccount extends Mock implements GoogleSignInAccount {}

/// Overrides [idToken] with a plain getter instead of a `when()` stub:
/// stubbing a real (non-Mock) getter inside `when()` throws
/// "No method stub was called".
class MockGoogleSignInAuthentication extends Mock
    implements GoogleSignInAuthentication {
  @override
  String? get idToken => 'id-token';
}

class MockLoginResult extends Mock implements LoginResult {}

class MockUser extends Mock implements User {}

class MockUserCredential extends Mock implements UserCredential {}

class MockLogger extends Mock implements Logger {}

class MockCollectionRepository extends Mock implements ICollectionRepository {}

class MockErrorReporter extends Mock implements IErrorReporter {}
