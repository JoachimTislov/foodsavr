import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/features/third_party_integration/models/connection_model.dart';
import 'package:foodsavr/features/third_party_integration/models/provider_model.dart';
import 'package:foodsavr/features/third_party_integration/oauth_controller.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/i_oauth_service.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';
import 'package:webview_flutter/webview_flutter.dart';

class _MockGroceryStoreAuthService extends Mock implements IOAuthService {}

class _MockLogger extends Mock implements Logger {}

class _MockWebViewController extends Mock implements WebViewController {}

void main() {
  late _MockGroceryStoreAuthService authService;
  late OAuthController controller;
  late _MockWebViewController webViewController;

  setUpAll(() => registerFallbackValue(Provider.coop));

  setUp(() {
    authService = _MockGroceryStoreAuthService();
    webViewController = _MockWebViewController();
    controller = OAuthController(authService, _MockLogger());
    when(() => authService.webViewController).thenReturn(webViewController);
  });

  test('connect sets a localized error on failure', () async {
    final exception = Exception('Provider configuration is missing.');
    when(() => authService.authorize(Provider.coop)).thenThrow(exception);

    await controller.connect('coop');

    expect(controller.activeSource, isNull);
    expect(controller.connectionFailed, isTrue);
    verify(() => authService.authorize(Provider.coop)).called(1);
    verifyNever(() => authService.getConnection(any()));
  });

  test('connect success flow updates connections', () async {
    const provider = Provider.coop;
    final connections = [
      Connection(
        sourceId: provider.name,
        accessToken: 'token',
        refreshToken: 'refresh',
        idToken: 'id',
        accessTokenExpiration: DateTime.now().add(const Duration(hours: 1)),
      ),
    ];

    when(() => authService.authorize(provider)).thenAnswer((_) async => {});
    when(
      () => authService.fetchUserProfile(provider),
    ).thenAnswer((_) async => {});
    when(() => authService.getConnection(any())).thenAnswer((_) async => null);
    when(
      () => authService.getConnection(provider),
    ).thenAnswer((_) async => connections.single);

    await controller.connect(provider.name);

    expect(controller.connections, connections);
    expect(controller.connectionFailed, isFalse);
    expect(controller.activeSource, isNull);
    verify(() => authService.authorize(provider)).called(1);
    verify(() => authService.fetchUserProfile(provider)).called(1);
    verify(() => authService.getConnection(provider)).called(1);
  });

  test('loadConnections updates connections list', () async {
    final connections = [
      const Connection(
        sourceId: 'coop',
        accessToken: 'token',
        refreshToken: 'refresh',
        idToken: 'id',
        accessTokenExpiration: null,
      ),
    ];
    when(() => authService.getConnection(any())).thenAnswer((_) async => null);
    when(
      () => authService.getConnection(Provider.coop),
    ).thenAnswer((_) async => connections.single);

    await controller.loadConnections();

    expect(controller.connections, connections);
    verify(() => authService.getConnection(Provider.coop)).called(1);
  });
}
