import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/controllers/dashboard_controller.dart';
import 'package:foodsavr/controllers/preferences_controller.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/i_oauth_service.dart';
import 'package:foodsavr/features/third_party_integration/models/connection_model.dart';
import 'package:foodsavr/features/third_party_integration/models/provider_model.dart';
import 'package:foodsavr/features/third_party_integration/oauth_controller.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/interfaces/i_receipt_repository.dart';
import 'package:foodsavr/models/collection_model.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/models/receipt_record.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/barcode_scanner_service.dart';
import 'package:foodsavr/services/collection_service.dart';
import 'package:foodsavr/services/product_service.dart';
import 'package:foodsavr/views/dashboard_view.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';

import '../../helpers/in_memory_preferences_repository.dart';
import '../../support/app_flows.dart';
import '../../support/localized_app.dart';

class _Auth extends Mock implements IAuthService {}

class _Products extends Mock implements ProductService {}

class _Collections extends Mock implements CollectionService {}

class _OAuth extends Mock implements IOAuthService {}

class _Receipts extends Mock implements IReceiptRepository {}

void main() {
  setUpAll(() async {
    await setUpLocalizedApp();
  });

  late _Auth auth;
  late _Products products;
  late _Collections collections;
  late _OAuth oauth;
  late _Receipts receipts;
  late int oauthFactoryCalls;

  setUp(() async {
    await getIt.reset();
    oauthFactoryCalls = 0;

    auth = _Auth();
    when(() => auth.authStateChanges).thenAnswer((_) => const Stream.empty());
    when(() => auth.getUserId()).thenReturn('user');

    products = _Products();
    when(
      () => products.getProducts('user'),
    ).thenAnswer((_) async => <Product>[]);
    when(
      () => products.getExpired('user'),
    ).thenAnswer((_) async => <Product>[]);
    when(
      () => products.getExpiringSoon(
        'user',
        expiringSoonDays: any(named: 'expiringSoonDays'),
      ),
    ).thenAnswer((_) async => <Product>[]);

    collections = _Collections();
    when(
      () => collections.getCollectionsForUser('user', type: any(named: 'type')),
    ).thenAnswer((_) async => <Collection>[]);

    receipts = _Receipts();
    when(
      () => receipts.list('user'),
    ).thenAnswer((_) async => <ReceiptRecord>[]);

    oauth = _OAuth();
    when(oauth.getConnections).thenAnswer(
      (_) async => [
        const Connection(
          provider: Provider.coop,
          accessToken: null,
          refreshToken: null,
          idToken: null,
          accessTokenExpiration: null,
        ),
      ],
    );

    final logger = Logger(level: Level.off);
    final prefs = PreferencesController(
      auth,
      InMemoryPreferencesRepository(),
      collections,
      logger,
    );
    final dashboard = DashboardController(
      auth,
      products,
      collections,
      prefs,
      receipts,
      logger,
    );

    getIt
      ..registerSingleton<Logger>(logger)
      ..registerSingleton<IAuthService>(auth)
      ..registerSingleton<ProductService>(products)
      ..registerSingleton<CollectionService>(collections)
      ..registerSingleton<IReceiptRepository>(receipts)
      ..registerSingleton<PreferencesController>(prefs)
      ..registerSingleton<DashboardController>(dashboard)
      ..registerFactory<OAuthController>(() {
        oauthFactoryCalls++;
        return OAuthController(oauth, logger);
      });
    registerAppFlows();
  });

  tearDown(() => getIt.reset());

  testWidgets(
    'DashboardView creates OAuthController once across parent rebuilds and keeps Integrations visible',
    (tester) async {
      const channel = MethodChannel('plugins.flutter.io/camera');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        (_) async => <Object>[],
      );
      BarcodeScannerService.refreshCameraDetection();
      addTearDown(() {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        );
        BarcodeScannerService.refreshCameraDetection();
      });

      tester.view.physicalSize = const Size(1280, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final tick = ValueNotifier<int>(0);
      addTearDown(tick.dispose);

      await pumpLocalized(
        tester,
        ValueListenableBuilder<int>(
          valueListenable: tick,
          builder: (_, v, _) => Scaffold(
            key: const ValueKey('shell'),
            body: Column(
              children: [
                Text('tick:$v'),
                const Expanded(child: DashboardView()),
              ],
            ),
          ),
        ),
      );

      // Force 3 rebuilds of DashboardView
      for (var i = 1; i <= 3; i++) {
        tick.value = i;
        await tester.pumpAndSettle();
      }

      expect(
        oauthFactoryCalls,
        1,
        reason:
            'OAuthController factory must be called once per DashboardEntryPoints state, not on every DashboardView rebuild',
      );
      expect(find.text('Integrations'), findsOneWidget);
    },
  );
}
