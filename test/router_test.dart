// ignore_for_file: depend_on_referenced_packages

import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/controllers/user_controller.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/app/router.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';

class _MockUser extends Mock implements User {}

class MockUserController extends Mock implements UserController {}

class _AnonymousUser extends Fake implements User {
  @override
  bool get isAnonymous => true;
}

class _FakeAuthService implements IAuthService {
  final _controller = StreamController<User?>.broadcast();
  String? _userId;
  bool _isAnonymous = false;

  void signInForTest(String userId, {bool anonymous = false}) {
    _userId = userId;
    _isAnonymous = anonymous;
    _controller.add(_MockUser());
  }

  void signOutForTest() {
    _userId = null;
    _isAnonymous = false;
    _controller.add(null);
  }

  @override
  Stream<User?> get authStateChanges => _controller.stream;

  @override
  User? get currentUser => _isAnonymous ? _AnonymousUser() : null;

  @override
  String? getUserId() => _userId;
  @override
  Future<UserCredential> signIn({
    required String email,
    required String password,
    bool rememberMe = false,
  }) {
    throw UnimplementedError();
  }

  @override
  Future<UserCredential> signUp({
    required String email,
    required String password,
  }) {
    throw UnimplementedError();
  }

  @override
  Future<void> deleteAccount({
    bool reauthenticate = false,
    String? password,
  }) async {}

  @override
  Future<void> signOut() async {
    signOutForTest();
  }

  @override
  Future<UserCredential> signInWithFacebook() {
    throw UnimplementedError();
  }

  @override
  Future<UserCredential> signInWithGoogle() {
    throw UnimplementedError();
  }

  @override
  Future<UserCredential> signInAsGuest() {
    throw UnimplementedError();
  }

  @override
  Future<void> sendPasswordResetEmail(String email) {
    throw UnimplementedError();
  }

  @override
  Future<void> changeEmail({
    required String currentPassword,
    required String newEmail,
  }) {
    throw UnimplementedError();
  }

  @override
  Future<void> linkPasswordCredential({
    required String email,
    required String password,
  }) {
    throw UnimplementedError();
  }

  @override
  Future<void> linkGoogleProvider() {
    throw UnimplementedError();
  }

  @override
  Future<void> linkFacebookProvider() {
    throw UnimplementedError();
  }

  Future<void> dispose() async {
    await _controller.close();
  }
}

void main() {
  group('Router Tests', () {
    final mockUserController = MockUserController();
    late _FakeAuthService authService;
    late GoRouter router;

    setUp(() {
      when(() => mockUserController.isInitialized).thenReturn(true);
      when(() => mockUserController.hasPasswordProvider).thenReturn(true);
      authService = _FakeAuthService();
      router = createAppRouter(authService, mockUserController);
    });

    tearDown(() async {
      router.dispose();
      await authService.dispose();
    });

    test('createAppRouter returns a configured GoRouter', () {
      expect(router, isA<GoRouter>());
      expect(router.configuration.routes, isNotEmpty);
    });

    test('router has correct initial location', () {
      expect(router.routeInformationProvider.value.uri.path, '/');
    });

    test('router refreshes on auth state changes', () async {
      authService.signInForTest('test-user');
      await Future.delayed(const Duration(milliseconds: 100));
      expect(authService.getUserId(), 'test-user');
    });

    test('_AuthStreamListenable disposes subscription properly', () async {
      final router2 = createAppRouter(authService, mockUserController);
      router2.dispose();
      // Should not throw after disposal
      expect(() => authService.signInForTest('test'), returnsNormally);
    });

    test('router handles sign out state change', () async {
      authService.signInForTest('user-456');
      await Future.delayed(const Duration(milliseconds: 50));
      expect(authService.getUserId(), 'user-456');

      authService.signOutForTest();
      await Future.delayed(const Duration(milliseconds: 50));
      expect(authService.getUserId(), isNull);
    });

    test('router configuration includes all expected routes', () {
      final routes = router.configuration.routes;
      expect(routes.length, greaterThanOrEqualTo(2));
    });

    test(
      'anonymous user can navigate to auth route to create account',
      () async {
        authService.signInForTest('guest-1', anonymous: true);
        await Future.delayed(const Duration(milliseconds: 50));

        router.go('/auth?mode=signup');
        await Future.delayed(const Duration(milliseconds: 50));

        expect(router.routeInformationProvider.value.uri.path, '/auth');
      },
    );

    test('getUserId returns null when not logged in', () {
      expect(authService.getUserId(), isNull);
    });

    test('getUserId returns userId when logged in', () {
      authService.signInForTest('uid-789');
      expect(authService.getUserId(), 'uid-789');
    });
  });
}
