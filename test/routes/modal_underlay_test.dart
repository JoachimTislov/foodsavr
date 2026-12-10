import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/controllers/user_controller.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/routes/modal_underlay.dart';
import 'package:foodsavr/widgets/common/url_modal_dialog.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';

class _Auth extends Mock implements IAuthService {}

class _Users extends Mock implements UserController {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    GoRouter.optionURLReflectsImperativeAPIs = true;
  });

  testWidgets(
    'a signed-in cold load of /legal/terms keeps the modal over the dashboard',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final auth = _Auth();
      when(() => auth.getUserId()).thenReturn('user-1');
      final users = _Users();
      when(() => users.isInitialized).thenReturn(true);

      final router = GoRouter(
        initialLocation: '/legal/terms',
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) => const Scaffold(body: Text('Landing')),
          ),
          GoRoute(
            path: '/dashboard',
            builder: (_, _) => const Scaffold(body: Text('Dashboard underlay')),
          ),
          GoRoute(
            path: '/legal/terms',
            pageBuilder: (_, state) => ModalDialogPage<void>(
              key: state.pageKey,
              name: state.matchedLocation,
              child: const UrlModalDialog(
                title: 'Terms of Service',
                icon: Icons.description,
                child: Text('Terms body'),
              ),
            ),
          ),
        ],
      );
      addTearDown(router.dispose);
      bindModalUnderlay(router, users, auth);

      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();

      expect(find.text('Terms of Service'), findsOneWidget);
      expect(find.text('Dashboard underlay'), findsOneWidget);
      expect(router.routeInformationProvider.value.uri.path, '/legal/terms');
    },
  );

  testWidgets(
    'a public legal alias stays open when the unsigned underlay redirects',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final auth = _Auth();
      when(() => auth.getUserId()).thenReturn(null);
      final users = _Users();
      when(() => users.isInitialized).thenReturn(true);

      final router = GoRouter(
        initialLocation: '/privacy',
        redirect: (context, state) {
          if (state.uri.path == '/') return '/access';
          if (state.uri.path == '/privacy') return '/legal/privacy';
          return null;
        },
        routes: [
          GoRoute(
            path: '/access',
            builder: (_, _) => const Scaffold(body: Text('Access gate')),
          ),
          GoRoute(
            path: '/',
            builder: (_, _) => const Scaffold(body: Text('Landing')),
          ),
          GoRoute(
            path: '/legal/privacy',
            pageBuilder: (_, state) => ModalDialogPage<void>(
              key: state.pageKey,
              name: state.matchedLocation,
              child: const UrlModalDialog(
                title: 'Privacy Policy',
                icon: Icons.privacy_tip,
                child: Text('Privacy body'),
              ),
            ),
          ),
        ],
      );
      addTearDown(router.dispose);
      bindModalUnderlay(router, users, auth);

      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();

      expect(find.text('Privacy Policy'), findsOneWidget);
      expect(find.text('Access gate'), findsOneWidget);
      expect(router.routeInformationProvider.value.uri.path, '/legal/privacy');
    },
  );
}
