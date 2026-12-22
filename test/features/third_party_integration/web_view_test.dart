import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/i_oauth_service.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/source_adapter.dart';
import 'package:foodsavr/features/third_party_integration/models/connection_model.dart';
import 'package:foodsavr/features/third_party_integration/oauth_controller.dart';
import 'package:foodsavr/features/third_party_integration/oauth_util.dart';
import 'package:foodsavr/features/third_party_integration/services/source_adapter_registry.dart';
import 'package:foodsavr/features/third_party_integration/widgets/web_view.dart';
import 'package:go_router/go_router.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart'; // ignore: depend_on_referenced_packages

import '../../helpers/test_translation_loader.dart';

class _MockOAuthService extends Mock implements IOAuthService {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  EasyLocalization.logger.enableBuildModes = [];
  EasyLocalization.logger.enableLevels = [];

  final logger = Logger(level: Level.off);
  late _MockOAuthService oauth;
  late _TrackingPlatform platform;
  late WebViewController webview;
  late _FakeSource webSource;
  late _FakeSource otherWebSource;
  late _FakeSource nativeSource;
  late OAuthController controller;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
    platform = _TrackingPlatform();
    WebViewPlatform.instance = platform;
    webview = WebViewController.fromPlatformCreationParams(
      const PlatformWebViewControllerCreationParams(),
    );
    oauth = _MockOAuthService();
    when(() => oauth.webViewController).thenReturn(webview);
    when(() => oauth.signedInAccount).thenReturn('a');
    when(() => oauth.signedInSession).thenReturn(1);
    webSource = _FakeSource(id: 'web-a', usesWebView: true);
    otherWebSource = _FakeSource(id: 'web-b', usesWebView: true);
    nativeSource = _FakeSource(id: 'native', usesWebView: false);
    controller = OAuthController(
      oauth,
      logger,
      sources: SourceAdapterRegistry([webSource, otherWebSource, nativeSource]),
    );
  });

  Future<void> pumpSubject(
    WidgetTester tester, {
    required String sourceId,
    GoRouter? router,
  }) async {
    await tester.pumpWidget(
      EasyLocalization(
        supportedLocales: const [Locale('en')],
        path: 'assets/translations',
        assetLoader: TestTranslationLoader(),
        fallbackLocale: const Locale('en'),
        child: Builder(
          builder: (context) => router == null
              ? MaterialApp(
                  localizationsDelegates: context.localizationDelegates,
                  supportedLocales: context.supportedLocales,
                  locale: context.locale,
                  home: WebView(sourceId: sourceId, controller: controller),
                )
              : MaterialApp.router(
                  routerConfig: router,
                  localizationsDelegates: context.localizationDelegates,
                  supportedLocales: context.supportedLocales,
                  locale: context.locale,
                ),
        ),
      ),
    );
  }

  testWidgets(
    'clears the shared WebView session before connect and before rendering it',
    (tester) async {
      platform.cacheGate = Completer();
      platform.storageGate = Completer();
      webSource.connectGate = Completer();

      await pumpSubject(tester, sourceId: webSource.id);
      await tester.pump();

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.byType(WebViewWidget), findsNothing);
      expect(platform.events, ['clearCache']);
      expect(webSource.connects, 0);

      platform.cacheGate!.complete();
      await tester.pump();

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.byType(WebViewWidget), findsNothing);
      expect(platform.events, ['clearCache', 'clearLocalStorage']);
      expect(webSource.connects, 0);

      platform.storageGate!.complete();
      await tester.pump();

      expect(platform.events, ['clearCache', 'clearLocalStorage']);
      expect(webSource.connects, 1);
      expect(find.byType(WebViewWidget), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
    },
  );

  testWidgets('a non-WebView source connects without clearing the WebView', (
    tester,
  ) async {
    nativeSource.connectGate = Completer();

    await pumpSubject(tester, sourceId: nativeSource.id);
    await tester.pump();

    expect(nativeSource.connects, 1);
    expect(platform.events, isEmpty);
    verifyNever(() => oauth.webViewController);
    expect(find.byType(WebViewWidget), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  });

  testWidgets(
    'changing sourceId re-initializes and ignores the previous completion',
    (tester) async {
      webSource.connectGate = Completer();
      otherWebSource.connectGate = Completer();
      final sourceId = ValueNotifier(webSource.id);
      addTearDown(sourceId.dispose);
      final router = GoRouter(
        initialLocation: '/settings/web-view',
        routes: [
          GoRoute(
            path: '/settings',
            builder: (_, _) => const Scaffold(body: Text('list')),
            routes: [
              GoRoute(
                path: 'web-view',
                builder: (_, _) => AnimatedBuilder(
                  animation: sourceId,
                  builder: (context, _) =>
                      WebView(sourceId: sourceId.value, controller: controller),
                ),
              ),
            ],
          ),
        ],
      );
      addTearDown(router.dispose);

      await pumpSubject(tester, sourceId: webSource.id, router: router);
      await tester.pump();
      await tester.pump();

      expect(webSource.connects, 1);
      expect(find.byType(WebViewWidget), findsOneWidget);

      platform.cacheGate = Completer();
      sourceId.value = otherWebSource.id;
      await tester.pump();

      expect(webSource.cancels, 1);
      expect(find.byType(WebView), findsOneWidget);
      expect(find.text('list'), findsNothing);
      expect(find.byType(SnackBar), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.byType(WebViewWidget), findsNothing);
      expect(otherWebSource.connects, 0);
      expect(platform.events, [
        'clearCache',
        'clearLocalStorage',
        'clearCache',
      ]);

      platform.cacheGate!.complete();
      await tester.pump();

      expect(otherWebSource.connects, 1);
      expect(webSource.connects, 1);
      expect(platform.events, [
        'clearCache',
        'clearLocalStorage',
        'clearCache',
        'clearLocalStorage',
      ]);
      expect(find.byType(WebViewWidget), findsOneWidget);
      expect(find.text('list'), findsNothing);
      expect(find.byType(SnackBar), findsNothing);
    },
  );

  testWidgets('a platform that cannot clear still connects', (tester) async {
    platform.throwOnClear = true;
    webSource.connectGate = Completer();

    await pumpSubject(tester, sourceId: webSource.id);
    await tester.pump();
    await tester.pump();

    expect(webSource.connects, 1);
    expect(find.byType(WebViewWidget), findsOneWidget);
  });

  testWidgets('refuses to run native WebView on Web/PWA (#249)', (
    tester,
  ) async {
    await tester.pumpWidget(
      EasyLocalization(
        supportedLocales: const [Locale('en')],
        path: 'assets/translations',
        assetLoader: TestTranslationLoader(),
        fallbackLocale: const Locale('en'),
        child: Builder(
          builder: (context) => MaterialApp(
            localizationsDelegates: context.localizationDelegates,
            supportedLocales: context.supportedLocales,
            locale: context.locale,
            home: WebView(
              sourceId: webSource.id,
              controller: controller,
              isWebOverride: true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(WebViewWidget), findsNothing);
    expect(webSource.connects, 0);
    expect(platform.events, isEmpty);
    verifyNever(() => oauth.webViewController);
    expect(find.textContaining('FoodSavr mobile app'), findsOneWidget);
  });
}

class _FakeSource implements SourceAdapter {
  _FakeSource({required this.id, required this.usesWebView});

  @override
  final String id;

  @override
  final bool usesWebView;

  Completer<void>? connectGate;
  var connects = 0;
  var cancels = 0;

  @override
  String get displayName => id;

  @override
  String get logoPath => 'assets/logos/fake.svg';

  @override
  Set<SourceCapability> get capabilities => const {};

  @override
  Future<Connection?> connection() async =>
      Connection(sourceId: id, connected: connects > 0);

  @override
  Future<void> connect() async {
    connects++;
    final gate = connectGate;
    if (gate != null) await gate.future;
  }

  @override
  void cancelConnect() {
    cancels++;
    final gate = connectGate;
    if (gate != null && !gate.isCompleted) {
      gate.completeError(const OAuthAuthorizationCancelled());
    }
  }

  @override
  Future<void> disconnect({String? account}) async {}

  @override
  Future<TransactionPage> listTransactions({String? since}) async =>
      const TransactionPage([]);
}

class _TrackingPlatform extends WebViewPlatform {
  Completer<void>? cacheGate;
  Completer<void>? storageGate;
  var throwOnClear = false;
  final events = <String>[];

  @override
  PlatformWebViewController createPlatformWebViewController(
    PlatformWebViewControllerCreationParams params,
  ) => _TrackingController(this, params);

  @override
  PlatformWebViewWidget createPlatformWebViewWidget(
    PlatformWebViewWidgetCreationParams params,
  ) => _FakeWebViewWidget(params);
}

class _TrackingController extends PlatformWebViewController {
  _TrackingController(this._platform, super.params) : super.implementation();

  final _TrackingPlatform _platform;

  @override
  Future<void> clearCache() async {
    _platform.events.add('clearCache');
    if (_platform.throwOnClear) {
      throw UnimplementedError('clearCache');
    }
    await _platform.cacheGate?.future;
  }

  @override
  Future<void> clearLocalStorage() async {
    _platform.events.add('clearLocalStorage');
    if (_platform.throwOnClear) {
      throw UnimplementedError('clearLocalStorage');
    }
    await _platform.storageGate?.future;
  }

  @override
  Future<void> setJavaScriptMode(JavaScriptMode mode) async {}

  @override
  Future<void> setPlatformNavigationDelegate(
    PlatformNavigationDelegate handler,
  ) async {}

  @override
  Future<void> loadRequest(LoadRequestParams params) async {}
}

class _FakeWebViewWidget extends PlatformWebViewWidget {
  _FakeWebViewWidget(super.params) : super.implementation();

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}
