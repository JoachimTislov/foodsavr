import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/features/third_party_integration/adapters/coop_adapter.dart';
import 'package:foodsavr/features/third_party_integration/clients/integration_bff_client.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/i_oauth_service.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/source_adapter.dart';
import 'package:foodsavr/features/third_party_integration/services/import_service.dart';
import 'package:foodsavr/features/third_party_integration/services/source_adapter_registry.dart';
import 'package:foodsavr/features/third_party_integration/services/store_credentials.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/services/secure_storage_service.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';

import 'support/fake_accounts.dart';

class _MockOAuthService extends Mock implements IOAuthService {}

class _MockAuthService extends Mock implements IAuthService {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final logger = Logger(level: Level.off);
  late _MockAuthService auth;
  late _MockOAuthService oauth;
  late FakeAccounts accounts;
  late SecureStorage storage;
  late StoreCredentials credentials;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    auth = _MockAuthService();
    when(() => auth.getUserId()).thenReturn('user-1');
    oauth = _MockOAuthService();
    when(() => oauth.signedInAccount).thenReturn('user-1');
    when(() => oauth.signedInSession).thenReturn(('user-1', 1));
    accounts = FakeAccounts();
    storage = SecureStorage(const FlutterSecureStorage(), auth: accounts.auth);
    await accounts.use(FakeAccounts.user('user-1'));
    credentials = StoreCredentials(
      storage,
      MockClient((_) async => fail('unexpected store token call')),
      logger,
    );
  });

  IntegrationBffClient createBffClient(
    Future<http.Response> Function(http.Request request) handler, {
    String? baseUrl = 'https://bff.example.com',
    String? idToken = 'firebase-token',
  }) => IntegrationBffClient(
    auth,
    MockClient(handler),
    logger,
    resolveBaseUrl: () => baseUrl,
    getIdToken: () async => idToken,
  );

  CoopAdapter createAdapter(IntegrationBffClient bffClient) =>
      CoopAdapter(oauth, bffClient, credentials: credentials);

  Matcher throwsSourceError(SourceErrorKind kind) => throwsA(
    isA<SourceException>().having((error) => error.kind, 'kind', kind),
  );

  test(
    'advertises purchaseHistory and loyaltyCode and lists through the BFF',
    () async {
      final requested = <Uri>[];
      final adapter = createAdapter(
        createBffClient((request) async {
          requested.add(request.url);
          expect(request.url.path, '/v1/integrations/coop/transactions');
          return http.Response(
            jsonEncode({
              'transactions': [
                {
                  'externalId': 'coop-rcpt-1',
                  'chain': 'Coop Extra',
                  'lines': [
                    {'externalId': 'line-1', 'name': 'Melk', 'quantity': 1},
                  ],
                },
              ],
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }),
      );
      final registry = SourceAdapterRegistry.alphabetical([adapter]);

      expect(adapter.id, 'coop');
      expect(adapter.capabilities, {
        SourceCapability.purchaseHistory,
        SourceCapability.loyaltyCode,
      });
      expect(
        registry
            .withCapability(SourceCapability.purchaseHistory)
            .map((a) => a.id),
        ['coop'],
      );

      final page = await adapter.listTransactions();
      expect(page.transactions, hasLength(1));
      expect(page.transactions.single.externalId, 'coop-rcpt-1');
      expect(page.transactions.single.chain, 'Coop Extra');
      expect(requested, isNotEmpty);
    },
  );

  test(
    'unconfigured BFF throws notConnected and ImportService skips cleanly',
    () async {
      final adapter = createAdapter(
        createBffClient(
          (_) async => fail('must not make network calls'),
          baseUrl: null,
        ),
      );

      await expectLater(
        adapter.listTransactions(),
        throwsSourceError(SourceErrorKind.notConnected),
      );

      final result = await ImportService(
        auth,
        logger,
        storage,
        MockClient((_) async => fail('unexpected direct HTTP call')),
        credentials: credentials,
        sources: SourceAdapterRegistry([adapter]),
      ).importTransactions();
      expect(result.products, isEmpty);
    },
  );

  test('maps HTTP 401, 404, 429, 503, and malformed JSON cleanly', () async {
    Future<void> expectStatus(
      int status,
      SourceErrorKind expected, {
      String body = '{}',
    }) async {
      final adapter = createAdapter(
        createBffClient((_) async => http.Response(body, status)),
      );
      await expectLater(
        adapter.listTransactions(),
        throwsSourceError(expected),
      );
    }

    await expectStatus(401, SourceErrorKind.unauthorized);
    await expectStatus(404, SourceErrorKind.notConnected);
    await expectStatus(429, SourceErrorKind.rateLimited);
    await expectStatus(503, SourceErrorKind.unavailable);
    await expectStatus(
      200,
      SourceErrorKind.schemaChanged,
      body: 'not-valid-json',
    );
  });

  test(
    'throws StoreAccountChanged if OAuth session changes mid-fetch',
    () async {
      var currentAccount = 'user-1';
      var currentSession = ('user-1', 1);
      when(() => oauth.signedInAccount).thenAnswer((_) => currentAccount);
      when(() => oauth.signedInSession).thenAnswer((_) => currentSession);

      final adapter = createAdapter(
        createBffClient((_) async {
          currentAccount = 'user-2';
          currentSession = ('user-2', 2);
          return http.Response(
            jsonEncode({
              'transactions': [
                {
                  'externalId': 'coop-rcpt-1',
                  'chain': 'Coop',
                  'lines': [
                    {'externalId': 'p1', 'name': 'Brød', 'quantity': 1},
                  ],
                },
              ],
            }),
            200,
          );
        }),
      );

      await expectLater(
        adapter.listTransactions(),
        throwsA(isA<StoreAccountChanged>()),
      );
    },
  );
}
