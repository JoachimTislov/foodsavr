import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/constants/public_routes.dart';
import 'package:foodsavr/controllers/user_controller.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/views/auth_view.dart';
import 'package:foodsavr/views/landing_page_view.dart';
import 'package:foodsavr/widgets/auth/auth_status_messages.dart';
import 'package:go_router/go_router.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockAuthService extends Mock implements IAuthService {}

class _MockUser extends Mock implements User {}

class _MockUserCredential extends Mock implements UserCredential {}

void main() {
  late _MockAuthService authService;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    EasyLocalization.logger.enableBuildModes = [];
    await EasyLocalization.ensureInitialized();
  });

  setUp(() async {
    // A translation future cached by an earlier test never completes here.
    rootBundle.clear();
    await getIt.reset();
    authService = _MockAuthService();
    when(() => authService.currentUser).thenReturn(null);
    when(
      () => authService.authStateChanges,
    ).thenAnswer((_) => const Stream.empty());
    getIt.registerFactory<UserController>(
      () => UserController(authService, Logger(level: Level.off)),
    );
  });

  tearDown(() => getIt.reset());

  Future<void> pumpView(
    WidgetTester tester,
    Widget view, {
    String at = '/',
  }) async {
    tester.view.physicalSize = const Size(1000, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final router = GoRouter(
      initialLocation: at,
      routes: [
        GoRoute(path: at, builder: (_, _) => view),
        if (at != '/')
          GoRoute(
            path: '/',
            builder: (_, _) => const Scaffold(body: Text('page /')),
          ),
        GoRoute(
          path: '/auth',
          builder: (_, state) => Scaffold(body: Text('page ${state.uri}')),
        ),
        for (final path in [
          '/dashboard',
          PublicRoutes.terms,
          PublicRoutes.privacy,
          PublicRoutes.deleteAccount,
        ])
          GoRoute(
            path: path,
            builder: (_, _) => Scaffold(body: Text('page $path')),
          ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      EasyLocalization(
        supportedLocales: const [Locale('en')],
        path: 'assets/translations',
        saveLocale: false,
        child: Builder(
          builder: (context) => MaterialApp.router(
            locale: context.locale,
            supportedLocales: context.supportedLocales,
            localizationsDelegates: context.localizationDelegates,
            routerConfig: router,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder notice(String action) => find.text(
    'By $action, you agree to our Terms of Service and Privacy Policy',
    findRichText: true,
  );

  void tapLink(WidgetTester tester, Finder text, String label) {
    TapGestureRecognizer? recognizer;
    tester.widget<RichText>(text).text.visitChildren((span) {
      if (span is TextSpan && span.text == label) {
        recognizer = span.recognizer as TapGestureRecognizer?;
      }
      return true;
    });
    recognizer!.onTap!();
  }

  final guestButton = find.text('Continue as guest');
  final backButton = find.text('Back to start');

  testWidgets('login shows the LettMat brand, a back link and the notice', (
    tester,
  ) async {
    await pumpView(tester, const AuthView());

    expect(find.text('LettMat'), findsOneWidget);
    expect(find.byIcon(Icons.eco), findsOneWidget);
    expect(backButton, findsOneWidget);
    expect(guestButton, findsNothing);
    expect(notice('signing in'), findsOneWidget);
    expect(find.text('Delete Account'), findsNothing);
    expect(find.text('Privacy Notice'), findsNothing);
    expect(find.text('Terms of Service'), findsNothing);
  });

  testWidgets('signup has only the implicit agreement notice', (tester) async {
    await pumpView(tester, const AuthView(isLogin: false));

    expect(find.text('LettMat'), findsOneWidget);
    expect(notice('creating an account'), findsOneWidget);
    expect(find.byType(Checkbox), findsNothing);
    expect(guestButton, findsNothing);
    expect(find.text('OR'), findsNothing);
    expect(find.text('Delete Account'), findsNothing);
    expect(find.text('Privacy Notice'), findsNothing);
    expect(find.text('Terms of Service'), findsNothing);
  });

  testWidgets('signup submits without ticking anything', (tester) async {
    when(
      () => authService.signUp(email: 'a@b.com', password: 'password123'),
    ).thenAnswer((_) async => _MockUserCredential());
    await pumpView(tester, const AuthView(isLogin: false));

    await tester.enterText(find.byType(TextFormField).first, 'a@b.com');
    await tester.enterText(find.byType(TextFormField).last, 'password123');
    await tester.tap(find.text('Register'));
    await tester.pumpAndSettle();

    verify(
      () => authService.signUp(email: 'a@b.com', password: 'password123'),
    ).called(1);
  });

  for (final (label, path) in [
    ('Terms of Service', PublicRoutes.terms),
    ('Privacy Policy', PublicRoutes.privacy),
  ]) {
    testWidgets('the $label link opens $path', (tester) async {
      await pumpView(tester, const AuthView(isLogin: false));

      tapLink(tester, notice('creating an account'), label);
      await tester.pumpAndSettle();

      expect(find.text('page $path'), findsOneWidget);
    });
  }

  testWidgets('the back link returns to the landing page', (tester) async {
    await pumpView(tester, const AuthView(), at: '/auth-view');

    await tester.tap(backButton);
    await tester.pumpAndSettle();

    expect(find.text('page /'), findsOneWidget);
  });

  testWidgets('landing guest sign-in opens the dashboard', (tester) async {
    when(
      () => authService.signInAsGuest(),
    ).thenAnswer((_) async => _MockUserCredential());
    await pumpView(tester, const LandingPageView());

    await tester.tap(guestButton);
    await tester.pumpAndSettle();

    verify(() => authService.signInAsGuest()).called(1);
    expect(find.text('page /dashboard'), findsOneWidget);
  });

  Finder findRetryButton() => find.ancestor(
    of: find.byWidgetPredicate((w) {
      if (w is! Text) return false;
      final t = (w.data ?? w.textSpan?.toPlainText() ?? '').toLowerCase();
      return t.contains('try again') || t.contains('retry');
    }),
    matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
  );

  List<String> visibleTexts(WidgetTester tester) => tester
      .widgetList<Text>(find.byType(Text))
      .map((t) => (t.data ?? t.textSpan?.toPlainText() ?? '').trim())
      .where((s) => s.isNotEmpty)
      .toList();

  testWidgets(
    'landing guest sign-in failures stay on screen with distinct messages and retry',
    (tester) async {
      final capturedMessages = <String, Set<String>>{};

      for (final code in [
        'operation-not-allowed',
        'internal-error',
        'firebase-app-check-token-is-invalid.',
      ]) {
        final attempt = Completer<UserCredential>();
        when(
          () => authService.signInAsGuest(),
        ).thenAnswer((_) => attempt.future);
        await pumpView(tester, const LandingPageView());
        final baselineTexts = visibleTexts(tester).toSet();

        await tester.tap(guestButton);
        await tester.pump();
        final guestButtons = tester
            .widgetList<ButtonStyleButton>(
              find.byWidgetPredicate((w) => w is ButtonStyleButton),
            )
            .toList();
        final showsSpinner = find
            .byType(CircularProgressIndicator)
            .evaluate()
            .isNotEmpty;
        final disablesButton = guestButtons.any((b) => b.onPressed == null);
        expect(
          showsSpinner || disablesButton,
          isTrue,
          reason:
              'Expected loading indicator or disabled guest button while pending',
        );

        attempt.completeError(FirebaseAuthException(code: code));
        await tester.pumpAndSettle();

        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(find.text('page /dashboard'), findsNothing);
        // Must stay on screen (not just a transient SnackBar)
        expect(find.byType(SnackBar), findsNothing);

        final afterTexts = visibleTexts(
          tester,
        ).toSet().difference(baselineTexts);
        expect(
          afterTexts,
          isNotEmpty,
          reason: 'Expected visible inline error for $code',
        );

        // A rebuild must not discard the error.
        tester.view.physicalSize = const Size(900, 1900);
        await tester.pumpAndSettle();
        final afterResizeTexts = visibleTexts(
          tester,
        ).toSet().difference(baselineTexts);
        expect(
          afterResizeTexts.intersection(afterTexts),
          isNotEmpty,
          reason: 'Inline error for $code disappeared after rebuild',
        );
        capturedMessages[code] = afterResizeTexts;

        final retry = findRetryButton();
        expect(
          retry,
          findsOneWidget,
          reason: 'Expected retry button for $code',
        );
        when(
          () => authService.signInAsGuest(),
        ).thenAnswer((_) async => _MockUserCredential());
        await tester.tap(retry);
        await tester.pumpAndSettle();
        expect(find.text('page /dashboard'), findsOneWidget);
      }

      // App Check and disabled-provider errors must be distinct from generic guest error.
      expect(
        capturedMessages['firebase-app-check-token-is-invalid.'],
        isNot(equals(capturedMessages['internal-error'])),
      );
      expect(
        capturedMessages['operation-not-allowed'],
        isNot(equals(capturedMessages['internal-error'])),
      );
    },
  );

  testWidgets('a failed email sign-in shows an error and retries', (
    tester,
  ) async {
    when(
      () => authService.signIn(email: 'a@b.com', password: 'password123'),
    ).thenAnswer((_) => Future.error(Exception('offline')));
    await pumpView(tester, const AuthView());

    await tester.enterText(find.byType(TextFormField).first, 'a@b.com');
    await tester.enterText(find.byType(TextFormField).last, 'password123');
    await tester.tap(find.widgetWithText(ElevatedButton, 'Login'));
    await tester.pumpAndSettle();

    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(
      find.descendant(
        of: find.byType(AuthStatusMessages),
        matching: find.byType(Text),
      ),
      findsWidgets,
    );

    final retry = findRetryButton();
    expect(retry, findsOneWidget);
    await tester.tap(retry);
    await tester.pumpAndSettle();

    verify(
      () => authService.signIn(email: 'a@b.com', password: 'password123'),
    ).called(2);
  });

  for (final (button, serviceCall) in [
    ('Continue with Google', (_MockAuthService s) => s.signInWithGoogle()),
    ('Continue with Facebook', (_MockAuthService s) => s.signInWithFacebook()),
  ]) {
    testWidgets('login: $button shows an error and retries', (tester) async {
      when(() => serviceCall(authService)).thenAnswer(
        (_) =>
            Future.error(FirebaseAuthException(code: 'operation-not-allowed')),
      );
      await pumpView(tester, const AuthView());

      await tester.tap(find.text(button));
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: find.byType(AuthStatusMessages),
          matching: find.byType(Text),
        ),
        findsWidgets,
      );
      expect(find.byType(CircularProgressIndicator), findsNothing);

      final retry = findRetryButton();
      expect(retry, findsOneWidget);
      await tester.tap(retry);
      await tester.pumpAndSettle();
      verify(() => serviceCall(authService)).called(2);
    });
  }

  testWidgets('a password reset message offers no retry', (tester) async {
    when(
      () => authService.sendPasswordResetEmail('a@b.com'),
    ).thenAnswer((_) => Future.error(Exception('offline')));
    await pumpView(tester, const AuthView());

    await tester.enterText(find.byType(TextFormField).first, 'a@b.com');
    await tester.tap(find.text('Forgot Password?'));
    await tester.pumpAndSettle();

    expect(
      find.descendant(
        of: find.byType(AuthStatusMessages),
        matching: find.byType(Text),
      ),
      findsWidgets,
    );
    expect(findRetryButton(), findsNothing);
  });

  for (final width in [390.0, 1280.0]) {
    testWidgets('landing at $width offers sign-up and sign-in', (tester) async {
      await pumpView(tester, const LandingPageView());
      tester.view.physicalSize = Size(width, 1400);
      await tester.pumpAndSettle();

      expect(find.text('LettMat'), findsOneWidget);
      expect(find.text('Get started'), findsOneWidget);
      expect(find.text('I already have an account'), findsOneWidget);
      expect(guestButton, findsOneWidget);
      expect(find.text('Privacy Notice'), findsOneWidget);
      expect(find.text('Delete Account'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  for (final (label, mode) in [
    ('Get started', 'signup'),
    ('I already have an account', 'login'),
  ]) {
    testWidgets('landing "$label" opens $mode', (tester) async {
      await pumpView(tester, const LandingPageView());

      await tester.tap(find.text(label));
      await tester.pumpAndSettle();

      expect(find.text('page /auth?mode=$mode'), findsOneWidget);
    });
  }

  testWidgets('an existing guest goes back to the dashboard', (tester) async {
    final guest = _MockUser();
    when(() => guest.isAnonymous).thenReturn(true);
    when(() => authService.currentUser).thenReturn(guest);

    await pumpView(tester, const AuthView());

    expect(guestButton, findsNothing);
    expect(backButton, findsNothing);
    await tester.tap(find.text('Dashboard'));
    await tester.pumpAndSettle();
    expect(find.text('page /dashboard'), findsOneWidget);
  });

  testWidgets('hanging Facebook sign-in can be cancelled on AuthView', (
    tester,
  ) async {
    final completer = Completer<UserCredential>();
    when(
      () => authService.signInWithFacebook(),
    ).thenAnswer((_) => completer.future);
    await pumpView(tester, const AuthView());

    await tester.tap(find.text('Continue with Facebook'));
    await tester.pump();

    expect(find.text('Cancel'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pump();

    expect(find.text('Cancel'), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing);

    completer.completeError(FirebaseAuthException(code: 'popup-timeout'));
    await tester.pumpAndSettle();

    expect(
      find.descendant(
        of: find.byType(AuthStatusMessages),
        matching: find.byType(Text),
      ),
      findsNothing,
    );
  });

  testWidgets('deletion sign-in offers no guest access or back link', (
    tester,
  ) async {
    await pumpView(tester, const AuthView(deletionOnly: true));

    expect(guestButton, findsNothing);
    expect(backButton, findsNothing);
    expect(notice('signing in'), findsOneWidget);
  });
}
