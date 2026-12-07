import 'dart:async';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/features/third_party_integration/clients/rema_client.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/source_adapter.dart';
import 'package:foodsavr/features/third_party_integration/models/provider_model.dart';
import 'package:foodsavr/features/third_party_integration/services/store_credentials.dart';
import 'package:foodsavr/services/secure_storage_service.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:logger/logger.dart';

import 'support/fake_accounts.dart';
import 'support/rema_env.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final logger = Logger(level: Level.off);
  late SecureStorage storage;
  late FakeAccounts accounts;
  late StoreCredentials credentials;

  setUp(() async {
    loadRemaEnv();
    FlutterSecureStorage.setMockInitialValues({});
    accounts = FakeAccounts();
    storage = SecureStorage(const FlutterSecureStorage(), auth: accounts.auth);
    await accounts.use(FakeAccounts.user('a'));
    credentials = StoreCredentials(
      storage,
      MockClient(
        (_) async => http.Response(
          '{"access_token":"new-access","refresh_token":"new-refresh",'
          '"expires_in":3600}',
          200,
        ),
      ),
      logger,
    );
  });

  Future<void> connect() => credentials.save(
    Provider.rema,
    accessToken: 'access',
    refreshToken: 'refresh',
    accessTokenExpiration: DateTime.now().toUtc().add(const Duration(hours: 1)),
  );

  RemaClient client(http.Response Function(http.Request) handler) => RemaClient(
    logger,
    credentials,
    MockClient((request) async => handler(request)),
  );

  Matcher throwsKind(SourceErrorKind kind) => throwsA(
    isA<SourceException>().having((error) => error.kind, 'kind', kind),
  );

  test('a missing grant is notConnected', () async {
    final subject = client((_) => fail('no request without a grant'));

    await expectLater(
      subject.getTransactions(),
      throwsKind(SourceErrorKind.notConnected),
    );
  });

  test('a 401 after the token refresh is unauthorized', () async {
    await connect();
    var requests = 0;
    final subject = client((_) {
      requests++;
      return http.Response('', 401);
    });

    await expectLater(
      subject.getTransactions(),
      throwsKind(SourceErrorKind.unauthorized),
    );
    expect(requests, 2);
    expect(await credentials.reconnectRequired(Provider.rema), isTrue);
  });

  test('a 401 the refreshed token passes returns the data', () async {
    await connect();
    final subject = client(
      (request) => request.headers['Authorization'] == 'new-access'
          ? http.Response('[]', 200)
          : http.Response('', 401),
    );

    expect(await subject.getTransactions(), isEmpty);
  });

  test('a grant rejected earlier stays unauthorized', () async {
    await connect();
    final subject = client((_) => http.Response('', 401));
    await expectLater(
      subject.getTransactions(),
      throwsKind(SourceErrorKind.unauthorized),
    );

    await expectLater(
      subject.getTransactions(),
      throwsKind(SourceErrorKind.unauthorized),
    );
  });

  test('403 is unavailable, not a reconnect', () async {
    await connect();
    final subject = client((_) => http.Response('', 403));

    await expectLater(
      subject.getTransactions(),
      throwsKind(SourceErrorKind.unavailable),
    );
    expect(await credentials.reconnectRequired(Provider.rema), isFalse);
  });

  test('a failed token refresh is unavailable', () async {
    await credentials.save(
      Provider.rema,
      accessToken: 'access',
      refreshToken: 'refresh',
      accessTokenExpiration: DateTime.now().toUtc().subtract(
        const Duration(hours: 1),
      ),
    );
    credentials = StoreCredentials(
      storage,
      MockClient((_) async => http.Response('', 500)),
      logger,
    );
    final subject = client((_) => fail('no request without a token'));

    await expectLater(
      subject.getTransactions(),
      throwsKind(SourceErrorKind.unavailable),
    );
  });

  test('an account switch during the request discards it', () async {
    await connect();
    final subject = client((_) {
      accounts.use(FakeAccounts.user('b'));
      return http.Response('[]', 200);
    });

    await expectLater(
      subject.getTransactions(),
      throwsA(isA<StoreAccountChanged>()),
    );
  });

  test('429 is rateLimited', () async {
    await connect();
    final subject = client((_) => http.Response('', 429));

    await expectLater(
      subject.getTransactions(),
      throwsKind(SourceErrorKind.rateLimited),
    );
  });

  for (final status in [500, 502]) {
    test('$status is unavailable', () async {
      await connect();
      final subject = client((_) => http.Response('', status));

      await expectLater(
        subject.getTransactions(),
        throwsKind(SourceErrorKind.unavailable),
      );
    });
  }

  test('a timeout is unavailable', () async {
    await connect();
    final subject = client((_) => throw TimeoutException('slow'));

    await expectLater(
      subject.getTransactions(),
      throwsKind(SourceErrorKind.unavailable),
    );
  });

  test('a network failure is unavailable', () async {
    await connect();
    final subject = client((_) => throw http.ClientException('offline'));

    await expectLater(
      subject.getTransactions(),
      throwsKind(SourceErrorKind.unavailable),
    );
  });

  test('a body that is not JSON is schemaChanged', () async {
    await connect();
    final subject = client((_) => http.Response('<html>', 200));

    await expectLater(
      subject.getTransactions(),
      throwsKind(SourceErrorKind.schemaChanged),
    );
  });

  test('JSON of the wrong shape is schemaChanged', () async {
    await connect();
    final subject = client((_) => http.Response('{"heads":[]}', 200));

    await expectLater(
      subject.getTransactions(),
      throwsKind(SourceErrorKind.schemaChanged),
    );
  });

  test('requests carry the subscription key and the token', () async {
    await connect();
    late http.Request sent;
    final subject = client((request) {
      sent = request;
      return http.Response('[]', 200);
    });

    await subject.getTransactions();

    expect(sent.url.toString(), '$remaApiUrl/transactions/heads');
    expect(sent.headers['Ocp-Apim-Subscription-Key'], 'sub-key');
    expect(sent.headers['Authorization'], 'access');
  });
}
