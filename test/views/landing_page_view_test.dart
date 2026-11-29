import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/controllers/pwa_install_controller.dart';
import 'package:foodsavr/controllers/user_controller.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/utils/app_theme.dart';
import 'package:foodsavr/views/landing_page_view.dart';
import 'package:foodsavr/widgets/common/dismissible_banner.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../helpers/test_translation_loader.dart';

class _Auth extends Mock implements IAuthService {}

class _FakePwaBridge implements PwaBridge {
  @override
  bool isSupported = true;

  @override
  bool isInstalled = false;

  @override
  bool canPrompt = true;

  @override
  PwaPlatformHint platformHint = PwaPlatformHint.standard;

  @override
  Stream<void> get onStateChanged => const Stream.empty();

  @override
  Future<PwaPromptResult> promptInstall() async => PwaPromptResult.accepted;

  @override
  void dispose() {}
}

const _height = 844.0;

/// Edges count as inside, unlike [Rect.contains].
void expectWithin(Rect screen, Rect rect) {
  expect(rect.left, greaterThanOrEqualTo(screen.left));
  expect(rect.top, greaterThanOrEqualTo(screen.top));
  expect(rect.right, lessThanOrEqualTo(screen.right));
  expect(rect.bottom, lessThanOrEqualTo(screen.bottom));
}

void main() {
  late TestTranslationLoader translations;
  late _FakePwaBridge bridge;

  Future<void> pumpLanding(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      EasyLocalization(
        supportedLocales: const [Locale('en')],
        startLocale: const Locale('en'),
        saveLocale: false,
        path: 'assets/translations',
        assetLoader: translations,
        child: Builder(
          builder: (context) => MaterialApp(
            localizationsDelegates: context.localizationDelegates,
            supportedLocales: context.supportedLocales,
            locale: context.locale,
            theme: AppTheme.lightTheme,
            home: const LandingPageView(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    translations = TestTranslationLoader();
    EasyLocalization.logger.enableLevels = [];
    EasyLocalization.logger.enableBuildModes = [];
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
  });

  setUp(() async {
    await getIt.reset();
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final logger = Logger(level: Level.off);
    bridge = _FakePwaBridge();
    final auth = _Auth();
    when(() => auth.authStateChanges).thenAnswer((_) => const Stream.empty());
    when(() => auth.currentUser).thenReturn(null);
    getIt
      ..registerSingleton<Logger>(logger)
      ..registerSingleton<IAuthService>(auth)
      ..registerSingleton<UserController>(UserController(auth, logger))
      ..registerSingleton<PwaInstallController>(
        PwaInstallController(bridge: bridge, os: TargetPlatform.android),
      );
  });

  tearDown(() => getIt.reset());

  for (final width in [360.0, 430.0]) {
    testWidgets(
      'landing page shows the install banner fully at ${width.toInt()}px',
      (tester) async {
        tester.view.physicalSize = Size(width, _height);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          EasyLocalization(
            supportedLocales: const [Locale('en')],
            startLocale: const Locale('en'),
            saveLocale: false,
            path: 'assets/translations',
            assetLoader: translations,
            child: Builder(
              builder: (context) => MaterialApp(
                localizationsDelegates: context.localizationDelegates,
                supportedLocales: context.supportedLocales,
                locale: context.locale,
                theme: AppTheme.lightTheme,
                home: const LandingPageView(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);

        final screen = Offset.zero & Size(width, _height);
        final banner = tester.getRect(find.byType(DismissibleBanner));
        expectWithin(screen, banner);

        final install = tester.getRect(
          find.widgetWithText(FilledButton, 'Install'),
        );
        expectWithin(screen, install);

        final close = tester.getRect(find.byIcon(Icons.close));
        expectWithin(screen, close);

        // The scrollable content ends above the pinned banner, so primary
        // actions stay reachable by scrolling and are never covered by it.
        final body = tester.getRect(find.byType(SingleChildScrollView));
        expect(body.bottom, lessThanOrEqualTo(banner.top));
        expect(find.text('Get started'), findsOneWidget);
      },
    );
  }

  testWidgets('a short 360x640 viewport keeps the banner and scrolls to the '
      'primary actions', (tester) async {
    const size = Size(360, 640);
    await pumpLanding(tester, size);
    expect(tester.takeException(), isNull);

    final screen = Offset.zero & size;
    final banner = tester.getRect(find.byType(DismissibleBanner));
    expectWithin(screen, banner);

    await tester.ensureVisible(find.text('Get started'));
    await tester.pumpAndSettle();
    final getStarted = tester.getRect(find.text('Get started'));
    expect(getStarted.bottom, lessThanOrEqualTo(banner.top));
  });

  testWidgets('a hidden banner reserves no space', (tester) async {
    bridge.isInstalled = true;
    getIt.unregister<PwaInstallController>();
    getIt.registerSingleton<PwaInstallController>(
      PwaInstallController(bridge: bridge, os: TargetPlatform.android),
    );
    const size = Size(360, _height);
    await pumpLanding(tester, size);

    expect(find.byIcon(Icons.install_mobile_outlined), findsNothing);
    final body = tester.getRect(find.byType(SingleChildScrollView));
    expect(body.bottom, size.height);
  });

  testWidgets('closing the banner removes it', (tester) async {
    await pumpLanding(tester, const Size(360, _height));
    expect(find.byIcon(Icons.install_mobile_outlined), findsOneWidget);

    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.install_mobile_outlined), findsNothing);
  });
}
