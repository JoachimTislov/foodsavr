import 'dart:async';
import 'dart:convert';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/features/third_party_integration/adapters/coop_adapter.dart';
import 'package:foodsavr/features/third_party_integration/adapters/oauth_source_adapter.dart';
import 'package:foodsavr/features/third_party_integration/adapters/rema_adapter.dart';
import 'package:foodsavr/features/third_party_integration/adapters/trumf_adapter.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/i_integration_bff_client.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/i_oauth_service.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/source_adapter.dart';
import 'package:foodsavr/features/third_party_integration/models/connection_model.dart';
import 'package:foodsavr/features/third_party_integration/models/provider_model.dart';
import 'package:foodsavr/features/third_party_integration/oauth_controller.dart';
import 'package:foodsavr/features/third_party_integration/services/import_service.dart';
import 'package:foodsavr/features/third_party_integration/services/oauth_service.dart';
import 'package:foodsavr/features/third_party_integration/services/source_adapter_registry.dart';
import 'package:foodsavr/features/third_party_integration/services/store_credentials.dart';
import 'package:foodsavr/features/third_party_integration/widgets/connection_tile.dart';
import 'package:foodsavr/features/third_party_integration/widgets/connections_list.dart';
import 'package:foodsavr/features/third_party_integration/widgets/web_view.dart';
import 'package:go_router/go_router.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/services/secure_storage_service.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/test_translation_loader.dart';
import 'support/fake_accounts.dart';
import 'support/rema_env.dart';

class _MockOAuthService extends Mock implements IOAuthService {}

class _MockAuthService extends Mock implements IAuthService {}

class _MockBffClient extends Mock implements IIntegrationBffClient {}

/// A source no production file knows about, and no `Provider` value.
class _FakeMarket implements SourceAdapter {
  _FakeMarket({this.listing, this.reading, this.id = 'fake-market'});

  /// Answers each listing; receives its `since`.
  final Future<TransactionPage> Function(String? since)? listing;

  /// Answers [connection] instead of the connect count.
  final Future<Connection?> Function()? reading;
  final sinces = <String?>[];
  var connects = 0;
  var cancels = 0;
  final disconnects = <String?>[];

  @override
  final String id;

  @override
  String get displayName => 'Fake Market';

  @override
  String get logoPath => 'assets/logos/fake-market.svg';

  @override
  Set<SourceCapability> get capabilities => const {
    SourceCapability.purchaseHistory,
  };

  @override
  Future<Connection?> connection() async =>
      await reading?.call() ??
      Connection(sourceId: id, connected: connects > disconnects.length);

  @override
  bool get usesWebView => false;

  @override
  Future<void> connect() async => connects++;

  @override
  void cancelConnect() => cancels++;

  @override
  Future<void> disconnect({String? account}) async => disconnects.add(account);

  @override
  Future<TransactionPage> listTransactions({String? since}) {
    sinces.add(since);
    return listing?.call(since) ??
        Future.value(
          const TransactionPage([
            RawTransaction(
              externalId: 'receipt-1',
              chain: 'Fake Market',
              lines: [
                RawTransactionLine(
                  externalId: 'apple',
                  name: 'Apple',
                  quantity: 3,
                  barcode: '123',
                ),
              ],
            ),
          ]),
        );
  }
}

/// One Rema receipt with one purchased row.
final _remaApi = MockClient((request) async {
  final path = request.url.path;
  if (path.endsWith('/heads')) {
    return http.Response(
      jsonEncode([
        {
          'transactions': [
            {'id': 7},
          ],
        },
      ]),
      200,
    );
  }
  if (path.endsWith('/rows/7')) {
    return http.Response(
      jsonEncode({
        'rows': [
          {'productCode': 'p1', 'prodtxt1': 'Lettmelk', 'pieces': 1},
        ],
      }),
      200,
    );
  }
  return http.Response('', 404);
});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  EasyLocalization.logger.enableBuildModes = [];
  EasyLocalization.logger.enableLevels = [];
  final logger = Logger(level: Level.off);
  late _MockOAuthService oauth;

  setUpAll(() => registerFallbackValue(Provider.coop));

  late FakeAccounts accounts;
  late SecureStorage storage;
  late StoreCredentials credentials;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
    loadRemaEnv();
    FlutterSecureStorage.setMockInitialValues({});
    accounts = FakeAccounts();
    storage = SecureStorage(const FlutterSecureStorage(), auth: accounts.auth);
    await accounts.use(FakeAccounts.user('a'));
    credentials = StoreCredentials(
      storage,
      MockClient((_) async => fail('no token request')),
      logger,
    );
    oauth = _MockOAuthService();
    when(() => oauth.getConnection(any())).thenAnswer(
      (invocation) async => Connection(
        sourceId: (invocation.positionalArguments.single as Provider).name,
      ),
    );
  });

  ImportService importService(SourceAdapterRegistry sources) {
    final auth = _MockAuthService();
    when(() => auth.getUserId()).thenReturn('user');
    return ImportService(
      auth,
      logger,
      storage,
      http.Client(),
      credentials: credentials,
      sources: sources,
    );
  }

  /// The shipped adapters plus [fake], in registration order.
  SourceAdapterRegistry withShipped(SourceAdapter fake) {
    final bffClient = _MockBffClient();
    when(() => bffClient.isConfigured).thenReturn(false);
    return SourceAdapterRegistry.alphabetical([
      TrumfAdapter(oauth, bffClient),
      fake,
      RemaAdapter(oauth, logger, credentials, _remaApi),
      CoopAdapter(oauth, bffClient),
    ]);
  }

  group('a registered fake adapter', () {
    /// The list on `/settings`, with the real sign-in page on
    /// `/settings/web-view`.
    Future<GoRouter> pumpRouted(
      WidgetTester tester,
      OAuthController controller,
    ) async {
      final router = GoRouter(
        initialLocation: '/settings',
        routes: [
          GoRoute(
            path: '/settings',
            builder: (_, _) => Scaffold(
              body: SingleChildScrollView(
                child: OAuthConnectionsList(controller: controller),
              ),
            ),
            routes: [
              GoRoute(
                path: 'web-view',
                builder: (_, state) => WebView(
                  sourceId: state.uri.queryParameters['source'] ?? '',
                  controller: controller,
                ),
              ),
            ],
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        EasyLocalization(
          supportedLocales: const [Locale('en')],
          path: 'assets/translations',
          assetLoader: TestTranslationLoader(),
          fallbackLocale: const Locale('en'),
          child: Builder(
            builder: (context) => MaterialApp.router(
              routerConfig: router,
              localizationsDelegates: context.localizationDelegates,
              supportedLocales: context.supportedLocales,
              locale: context.locale,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return router;
    }

    testWidgets('connects from the list without the OAuth WebView', (
      tester,
    ) async {
      final fake = _FakeMarket();
      final controller = OAuthController(
        oauth,
        logger,
        sources: withShipped(fake),
      );
      final router = await pumpRouted(tester, controller);

      final tile = find.ancestor(
        of: find.text('Fake Market'),
        matching: find.byType(ConnectionTile),
      );
      await tester.tap(
        find.descendant(
          of: tile,
          matching: find.widgetWithText(FilledButton, 'Connect'),
        ),
      );
      await tester.pumpAndSettle();

      expect(fake.connects, 1);
      expect(router.state.uri.path, '/settings');
      expect(find.byType(WebView), findsNothing);
      expect(
        find.descendant(of: tile, matching: find.text('Connected')),
        findsOneWidget,
      );
      verifyNever(() => oauth.webViewController);
      verifyNever(() => oauth.authorize(any()));
    });

    testWidgets('opened on the sign-in page, connects without the OAuth '
        'WebView', (tester) async {
      final fake = _FakeMarket();
      final controller = OAuthController(
        oauth,
        logger,
        sources: withShipped(fake),
      );
      final router = await pumpRouted(tester, controller);

      unawaited(router.push<void>('/settings/web-view?source=fake-market'));
      await tester.pumpAndSettle();

      expect(fake.connects, 1);
      expect(find.byType(WebView), findsNothing);
      expect(router.state.uri.path, '/settings');
      verifyNever(() => oauth.webViewController);
    });

    testWidgets('appears in the connection list alongside the shipped stores', (
      tester,
    ) async {
      final controller = OAuthController(
        oauth,
        logger,
        sources: withShipped(_FakeMarket()),
      );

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
              home: Scaffold(
                body: SingleChildScrollView(
                  child: OAuthConnectionsList(controller: controller),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      for (final name in ['Coop Medlem', 'Fake Market', 'Rema', 'Trumf']) {
        expect(find.text(name), findsOneWidget);
      }
      expect(find.widgetWithText(FilledButton, 'Connect'), findsNWidgets(4));
      expect(controller.connections.map((c) => c.sourceId), [
        'coop',
        'fake-market',
        'rema',
        'trumf',
      ]);
    });

    test('connects and disconnects by its id', () async {
      final fake = _FakeMarket();
      final controller = OAuthController(
        oauth,
        logger,
        sources: withShipped(fake),
      );

      await controller.connect('fake-market');
      expect(
        controller.connections
            .singleWhere((c) => c.sourceId == 'fake-market')
            .isConnected,
        isTrue,
      );
      await controller.disconnect('fake-market', account: 'a');

      expect(fake.connects, 1);
      expect(fake.disconnects, ['a']);
      expect(controller.connectionFailed, isFalse);
      verifyNever(() => oauth.authorize(any()));
      verifyNever(
        () => oauth.disconnect(any(), account: any(named: 'account')),
      );
    });

    test('cancels its own sign-in only', () async {
      final fake = _FakeMarket();
      final controller = OAuthController(
        oauth,
        logger,
        sources: withShipped(fake),
      );

      controller.activeSource = 'fake-market';
      controller.cancelConnection();

      expect(fake.cancels, 1);
      verifyNever(() => oauth.cancelAuthorization(any()));
    });

    test('is imported alongside Rema', () async {
      await credentials.save(
        Provider.rema,
        accessToken: 'access',
        refreshToken: 'refresh',
        accessTokenExpiration: DateTime.now().toUtc().add(
          const Duration(hours: 1),
        ),
      );

      final products = await importService(
        withShipped(_FakeMarket()),
      ).getProducts();

      expect(
        {for (final p in products) p.id: p.name},
        {'apple': 'Apple', 'p1': 'Lettmelk'},
      );
      final apple = products.singleWhere((p) => p.id == 'apple');
      expect(apple.name, 'Apple');
      expect(apple.barcode, '123');
      expect(apple.userId, 'user');
      expect(apple.toJson().containsKey('expiries'), isFalse);
    });
  });

  group('the import', () {
    TransactionPage page(List<String> receipts, {String? cursor}) =>
        TransactionPage([
          for (final receipt in receipts)
            RawTransaction(
              externalId: receipt,
              chain: 'Fake Market',
              lines: [RawTransactionLine(externalId: receipt, name: receipt)],
            ),
        ], cursor: cursor);

    test('follows the cursors and imports each transaction once', () async {
      final paged = _FakeMarket(
        listing: (since) async => switch (since) {
          null => page(['r1', 'r2'], cursor: 'c1'),
          'c1' => page(['r2', 'r3'], cursor: 'c2'),
          _ => page([], cursor: 'c2'),
        },
      );

      final products = await importService(
        SourceAdapterRegistry([paged]),
      ).getProducts();

      expect([for (final p in products) p.id], ['r1', 'r2', 'r3']);
      expect(paged.sinces, [null, 'c1', 'c2']);
    });

    test('stops at a cursor it has followed already', () async {
      final repeating = _FakeMarket(
        listing: (_) async => page(['r1'], cursor: 'same'),
      );

      final products = await importService(
        SourceAdapterRegistry([repeating]),
      ).getProducts();

      expect([for (final p in products) p.id], ['r1']);
      expect(repeating.sinces, [null, 'same']);
    });

    test(
      'discards the import when the account switches between pages',
      () async {
        final paged = _FakeMarket(
          listing: (since) async {
            if (since == null) return page(['r1'], cursor: 'c1');
            await accounts.use(FakeAccounts.user('b'));
            return page(['r2'], cursor: 'c2');
          },
        );

        final products = await importService(
          SourceAdapterRegistry([paged]),
        ).getProducts();

        expect(products, isEmpty);
        expect(paged.sinces, [null, 'c1']);
      },
    );

    test('discards the import when the same account re-signs in between '
        'pages', () async {
      final paged = _FakeMarket(
        listing: (since) async {
          if (since == null) return page(['r1'], cursor: 'c1');
          await accounts.use(null);
          await accounts.use(FakeAccounts.user('a'));
          return page(['r2']);
        },
      );

      expect(
        await importService(SourceAdapterRegistry([paged])).getProducts(),
        isEmpty,
      );
    });

    test('skips a source the user has not connected', () async {
      final notConnected = _FakeMarket(
        id: 'offline',
        listing: (_) async =>
            throw const SourceException(SourceErrorKind.notConnected),
      );

      final products = await importService(
        SourceAdapterRegistry([notConnected, _FakeMarket()]),
      ).getProducts();

      expect([for (final p in products) p.id], ['apple']);
    });

    test('imports a transaction listed twice once', () async {
      const receipt = RawTransaction(
        externalId: 'receipt-1',
        chain: 'Fake Market',
        lines: [RawTransactionLine(externalId: 'apple', name: 'Apple')],
      );
      final twice = _FakeMarket(
        listing: (_) async => const TransactionPage([receipt, receipt]),
      );

      final products = await importService(
        SourceAdapterRegistry([twice]),
      ).getProducts();

      expect(products, hasLength(1));
    });

    test('reports any other source error', () async {
      final rejected = _FakeMarket(
        listing: (_) async =>
            throw const SourceException(SourceErrorKind.unauthorized),
      );

      await expectLater(
        importService(SourceAdapterRegistry([rejected])).getProducts(),
        throwsA(
          isA<SourceException>().having(
            (error) => error.kind,
            'kind',
            SourceErrorKind.unauthorized,
          ),
        ),
      );
    });

    test('ignores sources without purchase history', () async {
      final stub = OAuthSourceAdapter(Provider.coop, oauth);

      expect(
        await importService(SourceAdapterRegistry([stub])).getProducts(),
        isEmpty,
      );
    });

    test(
      'discards the import when the account switches between source requests',
      () async {
        FlutterSecureStorage.setMockInitialValues({});
        final accounts = FakeAccounts();
        final storage = SecureStorage(
          const FlutterSecureStorage(),
          auth: accounts.auth,
        );
        await accounts.use(FakeAccounts.user('a'));
        final auth = _MockAuthService();
        when(
          () => auth.getUserId(),
        ).thenAnswer((_) => accounts.auth.currentUser?.uid);

        var secondSourceCalled = false;
        final first = _FakeMarket(
          id: 'first',
          listing: (_) async {
            await accounts.use(FakeAccounts.user('b'));
            return const TransactionPage([
              RawTransaction(
                externalId: 'r1',
                chain: 'First',
                lines: [RawTransactionLine(externalId: 'a1', name: 'Apple')],
              ),
            ]);
          },
        );
        final second = _FakeMarket(
          id: 'second',
          listing: (_) async {
            secondSourceCalled = true;
            return const TransactionPage([
              RawTransaction(
                externalId: 'r2',
                chain: 'Second',
                lines: [RawTransactionLine(externalId: 'b1', name: 'Banana')],
              ),
            ]);
          },
        );

        final service = ImportService(
          auth,
          logger,
          storage,
          http.Client(),
          sources: SourceAdapterRegistry([first, second]),
        );

        expect(await service.getProducts(), isEmpty);
        expect(secondSourceCalled, isFalse);
      },
    );

    test('discards the import when the same account re-signs in between source '
        'requests', () async {
      FlutterSecureStorage.setMockInitialValues({});
      final accounts = FakeAccounts();
      final storage = SecureStorage(
        const FlutterSecureStorage(),
        auth: accounts.auth,
      );
      await accounts.use(FakeAccounts.user('a'));
      final auth = _MockAuthService();
      when(
        () => auth.getUserId(),
      ).thenAnswer((_) => accounts.auth.currentUser?.uid);

      var secondSourceCalled = false;
      final first = _FakeMarket(
        id: 'first',
        listing: (_) async {
          await accounts.use(null);
          await accounts.use(FakeAccounts.user('a'));
          return const TransactionPage([
            RawTransaction(
              externalId: 'r1',
              chain: 'First',
              lines: [RawTransactionLine(externalId: 'a1', name: 'Apple')],
            ),
          ]);
        },
      );
      final second = _FakeMarket(
        id: 'second',
        listing: (_) async {
          secondSourceCalled = true;
          return const TransactionPage([
            RawTransaction(
              externalId: 'r2',
              chain: 'Second',
              lines: [RawTransactionLine(externalId: 'b1', name: 'Banana')],
            ),
          ]);
        },
      );

      final service = ImportService(
        auth,
        logger,
        storage,
        http.Client(),
        sources: SourceAdapterRegistry([first, second]),
      );

      expect(await service.getProducts(), isEmpty);
      expect(secondSourceCalled, isFalse);
    });
  });

  group('the registry', () {
    test('reads the list again after a switch away and back', () async {
      String? uid() => accounts.auth.currentUser?.uid;
      var reads = 0;
      final controller = OAuthController(
        OAuthService(logger, storage, credentials: credentials),
        logger,
        sources: SourceAdapterRegistry([
          _FakeMarket(
            id: 'first',
            reading: () async => Connection(sourceId: 'first', idToken: uid()),
          ),
          _FakeMarket(
            id: 'second',
            reading: () async {
              if (reads++ == 0) {
                // A -> B -> A between the two adapter reads.
                await accounts.use(FakeAccounts.user('b'));
                final connection = Connection(
                  sourceId: 'second',
                  idToken: uid(),
                );
                await accounts.use(FakeAccounts.user('a'));
                return connection;
              }
              return Connection(sourceId: 'second', idToken: uid());
            },
          ),
        ]),
      );

      await controller.loadConnections();

      expect(reads, 2);
      expect(controller.connections.map((c) => (c.sourceId, c.idToken)), [
        ('first', 'a'),
        ('second', 'a'),
      ]);
    });

    test('rejects two OAuth adapters for one store', () {
      expect(
        () => SourceAdapterRegistry([
          OAuthSourceAdapter(Provider.rema, oauth),
          OAuthSourceAdapter(Provider.rema, oauth),
        ]),
        throwsArgumentError,
      );
    });

    test('rejects two adapters with one id', () {
      expect(
        () => SourceAdapterRegistry([_FakeMarket(), _FakeMarket()]),
        throwsArgumentError,
      );
    });

    test('orders the connection list', () async {
      final controller = OAuthController(
        oauth,
        logger,
        sources: SourceAdapterRegistry([
          OAuthSourceAdapter(Provider.trumf, oauth),
          _FakeMarket(),
          OAuthSourceAdapter(Provider.coop, oauth),
        ]),
      );

      await controller.loadConnections();

      expect(controller.connections.map((c) => c.sourceId), [
        'trumf',
        'fake-market',
        'coop',
      ]);
    });

    test('leaves out a source that is not offered', () async {
      when(
        () => oauth.getConnection(Provider.rema),
      ).thenAnswer((_) async => null);
      final controller = OAuthController(
        oauth,
        logger,
        sources: withShipped(_FakeMarket()),
      );

      await controller.loadConnections();

      expect(controller.connections.map((c) => c.sourceId), [
        'coop',
        'fake-market',
        'trumf',
      ]);
    });

    test('an unknown id fails the connection', () async {
      final controller = OAuthController(
        oauth,
        logger,
        sources: withShipped(_FakeMarket()),
      );

      await controller.connect('unknown');

      expect(controller.connectionFailed, isTrue);
      expect(controller.activeSource, isNull);
    });

    test('without one, the controller lists every connectable store', () async {
      final controller = OAuthController(oauth, logger);

      await controller.loadConnections();

      expect(controller.connections.map((c) => c.sourceId), [
        'coop',
        'rema',
        'trumf',
      ]);
    });
  });

  test('a stub adapter reports unavailable', () async {
    await expectLater(
      OAuthSourceAdapter(Provider.coop, oauth).listTransactions(),
      throwsA(
        isA<SourceException>().having(
          (error) => error.kind,
          'kind',
          SourceErrorKind.unavailable,
        ),
      ),
    );
  });
}
