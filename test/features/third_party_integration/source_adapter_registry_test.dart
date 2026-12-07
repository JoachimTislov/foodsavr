import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/features/third_party_integration/adapters/oauth_source_adapter.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/i_oauth_service.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/source_adapter.dart';
import 'package:foodsavr/features/third_party_integration/models/connection_model.dart';
import 'package:foodsavr/features/third_party_integration/models/provider_model.dart';
import 'package:foodsavr/features/third_party_integration/oauth_controller.dart';
import 'package:foodsavr/features/third_party_integration/services/import_service.dart';
import 'package:foodsavr/features/third_party_integration/services/source_adapter_registry.dart';
import 'package:foodsavr/features/third_party_integration/widgets/connections_list.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/services/secure_storage_service.dart';
import 'package:http/http.dart' as http;
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/test_translation_loader.dart';
import 'support/fake_accounts.dart';

class _MockOAuthService extends Mock implements IOAuthService {}

class _MockAuthService extends Mock implements IAuthService {}

/// A source no production file knows about.
class _FakeMarket implements SourceAdapter {
  _FakeMarket({
    this.listing,
    this.provider = Provider.trumf,
    this.id = 'fake-market',
  });

  final Future<TransactionPage> Function()? listing;
  var connects = 0;
  final disconnects = <String?>[];

  @override
  final Provider provider;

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
  Future<void> connect() async => connects++;

  @override
  Future<void> disconnect({String? account}) async => disconnects.add(account);

  @override
  Future<TransactionPage> listTransactions({String? since}) =>
      listing?.call() ??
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

Connection _connection(Provider provider) => Connection(
  provider: provider,
  accessToken: null,
  refreshToken: null,
  idToken: null,
  accessTokenExpiration: null,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  EasyLocalization.logger.enableBuildModes = [];
  EasyLocalization.logger.enableLevels = [];
  final logger = Logger(level: Level.off);
  late _MockOAuthService oauth;

  setUpAll(() => registerFallbackValue(Provider.coop));

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
    oauth = _MockOAuthService();
    when(() => oauth.getConnections()).thenAnswer(
      (_) async => [
        for (final provider in Provider.values) _connection(provider),
      ],
    );
  });

  ImportService importService(SourceAdapterRegistry sources) {
    final auth = _MockAuthService();
    when(() => auth.getUserId()).thenReturn('user');
    return ImportService(
      auth,
      logger,
      SecureStorage(const FlutterSecureStorage()),
      http.Client(),
      sources: sources,
    );
  }

  group('a registered fake adapter', () {
    testWidgets('appears in the connection list, alone', (tester) async {
      final fake = _FakeMarket();
      final controller = OAuthController(
        oauth,
        logger,
        sources: SourceAdapterRegistry([fake]),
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

      expect(find.text('Fake Market'), findsOneWidget);
      expect(find.text('Rema'), findsNothing);
      expect(find.text('Coop Medlem'), findsNothing);
      expect(controller.connections.map((c) => c.provider), [Provider.trumf]);
    });

    test('connects and disconnects through the controller', () async {
      final fake = _FakeMarket();
      final controller = OAuthController(
        oauth,
        logger,
        sources: SourceAdapterRegistry([fake]),
      );

      await controller.connect(Provider.trumf);
      await controller.disconnect(Provider.trumf, account: 'a');

      expect(fake.connects, 1);
      expect(fake.disconnects, ['a']);
      expect(controller.connectionFailed, isFalse);
      verifyNever(() => oauth.authorize(any()));
    });

    test('is imported', () async {
      final products = await importService(
        SourceAdapterRegistry([_FakeMarket()]),
      ).getProducts();

      final product = products.single;
      expect(product.id, 'apple');
      expect(product.name, 'Apple');
      expect(product.receiptChain, 'Fake Market');
      expect(product.receiptLineName, 'Apple');
      expect(product.barcode, '123');
      expect(product.userId, 'user');
      expect(product.expiries.single.quantity, 3);
      expect(product.expiries.single.estimated, isTrue);
    });
  });

  group('the import', () {
    test('skips a source the user has not connected', () async {
      final notConnected = _FakeMarket(
        provider: Provider.coop,
        id: 'offline',
        listing: () async =>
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
        listing: () async => const TransactionPage([receipt, receipt]),
      );

      final products = await importService(
        SourceAdapterRegistry([twice]),
      ).getProducts();

      expect(products, hasLength(1));
    });

    test('reports any other source error', () async {
      final rejected = _FakeMarket(
        listing: () async =>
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
          provider: Provider.coop,
          id: 'first',
          listing: () async {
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
          provider: Provider.trumf,
          id: 'second',
          listing: () async {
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
        provider: Provider.coop,
        id: 'first',
        listing: () async {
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
        provider: Provider.trumf,
        id: 'second',
        listing: () async {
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
    test('rejects two adapters for one provider', () {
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
        () => SourceAdapterRegistry([
          _FakeMarket(provider: Provider.coop),
          _FakeMarket(provider: Provider.rema),
        ]),
        throwsArgumentError,
      );
    });

    test('orders the connection list', () async {
      when(() => oauth.getConnections()).thenAnswer(
        (_) async => [
          _connection(Provider.trumf),
          _connection(Provider.rema),
          _connection(Provider.coop),
        ],
      );
      final controller = OAuthController(
        oauth,
        logger,
        sources: SourceAdapterRegistry([
          OAuthSourceAdapter(Provider.coop, oauth),
          OAuthSourceAdapter(Provider.rema, oauth),
          OAuthSourceAdapter(Provider.trumf, oauth),
        ]),
      );

      await controller.loadConnections();

      expect(controller.connections.map((c) => c.provider), [
        Provider.coop,
        Provider.rema,
        Provider.trumf,
      ]);
    });

    test('without one, the controller lists every connectable store', () async {
      final controller = OAuthController(oauth, logger);

      await controller.loadConnections();

      expect(controller.connections.map((c) => c.provider), [
        Provider.coop,
        Provider.rema,
        Provider.trumf,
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
