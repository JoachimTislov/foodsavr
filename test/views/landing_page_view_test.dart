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

void main() {
  late TestTranslationLoader translations;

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
    final auth = _Auth();
    when(() => auth.authStateChanges).thenAnswer((_) => const Stream.empty());
    when(() => auth.currentUser).thenReturn(null);
    getIt
      ..registerSingleton<Logger>(logger)
      ..registerSingleton<IAuthService>(auth)
      ..registerSingleton<UserController>(UserController(auth, logger))
      ..registerSingleton<PwaInstallController>(
        PwaInstallController(
          bridge: _FakePwaBridge(),
          os: TargetPlatform.android,
        ),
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
        expect(screen.contains(banner.topLeft), isTrue);
        expect(screen.contains(banner.bottomRight), isTrue);

        final install = tester.getRect(
          find.widgetWithText(FilledButton, 'Install'),
        );
        expect(screen.contains(install.topLeft), isTrue);
        expect(screen.contains(install.bottomRight), isTrue);

        final close = tester.getRect(find.byIcon(Icons.close));
        expect(screen.contains(close.topLeft), isTrue);
        expect(screen.contains(close.bottomRight), isTrue);

        // The scrollable content ends above the pinned banner, so primary
        // actions stay reachable by scrolling and are never covered by it.
        final body = tester.getRect(find.byType(SingleChildScrollView));
        expect(body.bottom, lessThanOrEqualTo(banner.top));
        expect(find.text('Get started'), findsOneWidget);
      },
    );
  }
}
