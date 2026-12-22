import 'dart:async';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/features/third_party_integration/clients/base_client.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/source_adapter.dart';
import 'package:foodsavr/features/third_party_integration/models/provider_model.dart';
import 'package:foodsavr/features/third_party_integration/services/store_credentials.dart';
import 'package:foodsavr/services/secure_storage_service.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:logger/logger.dart';

import 'support/fake_accounts.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const provider = Provider.rema;
  const tokenUrl = 'https://store.example/token';
  late FakeAccounts accounts;
  late _HookedStorage storage;
  final requests = <http.Request>[];

  StoreCredentials credentials(
    FutureOr<http.Response> Function(http.Request) handler,
  ) => StoreCredentials(
    storage,
    MockClient((request) async {
      requests.add(request);
      return handler(request);
    }),
    Logger(level: Level.off),
  );

  Future<void> connect({required Duration expiresIn}) =>
      StoreCredentials(
        storage,
        MockClient((_) async => fail('unexpected request')),
        Logger(level: Level.off),
      ).save(
        provider,
        accessToken: 'old-access',
        refreshToken: 'refresh',
        accessTokenExpiration: DateTime.now().toUtc().add(expiresIn),
      );

  setUp(() async {
    dotenv.loadFromString(
      envString:
          '''
REMA_CLIENT_ID=test
REMA_REDIRECT_URL=https://app.example/callback
REMA_TOKEN_URL=$tokenUrl
REMA_REVOCATION_URL=https://store.example/revoke
REMA_API_URL=https://api.example
REMA_RECEIPTS=/receipts
''',
    );
    FlutterSecureStorage.setMockInitialValues({});
    requests.clear();
    accounts = FakeAccounts();
    storage = _HookedStorage(accounts);
    await accounts.use(FakeAccounts.user('a'));
  });

  test('concurrent requests with an expired token refresh once', () async {
    await connect(expiresIn: -const Duration(minutes: 5));
    final refreshed = Completer<http.Response>();
    final subject = credentials((_) => refreshed.future);

    final tokens = Future.wait([
      for (var i = 0; i < 3; i++) subject.accessToken(provider),
    ]);
    await pumpEventQueue();
    refreshed.complete(
      http.Response(
        '{"access_token":"new-access","refresh_token":"new-refresh","expires_in":3600}',
        200,
      ),
    );

    expect(await tokens, ['new-access', 'new-access', 'new-access']);
    expect(requests, hasLength(1));
    expect(requests.single.url.toString(), tokenUrl);
    expect(requests.single.bodyFields['refresh_token'], 'refresh');
    expect(await storage.read(provider, Key.refresh_token), 'new-refresh');
  });

  test('a token that expires within the margin is refreshed first', () async {
    await connect(expiresIn: const Duration(seconds: 30));
    final subject = credentials(
      (_) => http.Response('{"access_token":"new-access"}', 200),
    );

    expect(await subject.accessToken(provider), 'new-access');
    expect(await storage.read(provider, Key.refresh_token), 'refresh');
  });

  test('a valid token is used without refreshing', () async {
    await connect(expiresIn: const Duration(hours: 1));
    final subject = credentials((_) => fail('unexpected refresh'));

    expect(await subject.accessToken(provider), 'old-access');
  });

  test(
    'a rejected refresh marks the connection as needing reconnect',
    () async {
      await connect(expiresIn: -const Duration(minutes: 5));
      final subject = credentials(
        (_) => http.Response('{"error":"invalid_grant"}', 400),
      );

      await expectLater(
        Future.wait([
          subject.accessToken(provider),
          subject.accessToken(provider),
        ]),
        throwsA(isA<StoreReconnectRequired>()),
      );
      expect(requests, hasLength(1));
      expect(await subject.reconnectRequired(provider), isTrue);
      expect(await storage.read(provider, Key.access_token), isNull);
      expect(await storage.read(provider, Key.refresh_token), isNull);
    },
  );

  test('an outage keeps the connection for a later retry', () async {
    await connect(expiresIn: -const Duration(minutes: 5));
    final outage = credentials((_) => http.Response('unavailable', 502));
    await expectLater(
      outage.accessToken(provider),
      throwsA(isA<StoreTemporarilyUnavailable>()),
    );

    final offline = credentials((_) => throw http.ClientException('offline'));
    await expectLater(
      offline.accessToken(provider),
      throwsA(isA<StoreTemporarilyUnavailable>()),
    );

    expect(await outage.reconnectRequired(provider), isFalse);
    expect(await storage.read(provider, Key.refresh_token), 'refresh');
  });

  test(
    'a refresh that finishes after an account switch is discarded',
    () async {
      await connect(expiresIn: -const Duration(minutes: 5));
      final refreshed = Completer<http.Response>();
      final subject = credentials((_) => refreshed.future);

      final token = subject.accessToken(provider);
      await pumpEventQueue();
      await accounts.use(FakeAccounts.user('b'));
      refreshed.complete(http.Response('{"access_token":"new-access"}', 200));

      await expectLater(token, throwsA(isA<StoreAccountChanged>()));
      expect(await storage.read(provider, Key.access_token), isNull);
    },
  );

  test(
    'a save does not store the previous account under the next one',
    () async {
      final subject = credentials((_) => fail('unexpected request'));
      storage.beforeResolve = () async {
        storage.beforeResolve = null;
        await accounts.use(FakeAccounts.user('b'));
      };

      await expectLater(
        subject.save(
          provider,
          accessToken: 'a-access',
          refreshToken: 'a-refresh',
        ),
        throwsA(isA<StoreAccountChanged>()),
      );

      final stored = await const FlutterSecureStorage().readAll();
      expect(stored.keys.where((key) => key.startsWith('store.b.')), isEmpty);
    },
  );

  test('a save stops when the account switches between writes', () async {
    final subject = credentials((_) => fail('unexpected request'));
    storage.afterWrite = (_) async {
      storage.afterWrite = null;
      await accounts.use(FakeAccounts.user('b'));
    };

    await expectLater(
      subject.save(
        provider,
        accessToken: 'a-access',
        refreshToken: 'a-refresh',
      ),
      throwsA(isA<StoreAccountChanged>()),
    );

    for (final key in Key.values) {
      expect(await storage.read(provider, key), isNull, reason: key.name);
    }
  });

  test('a save stops when the same account signs out and back in', () async {
    final subject = credentials((_) => fail('unexpected request'));
    storage.beforeResolve = () async {
      storage.beforeResolve = null;
      await accounts.use(null);
      await accounts.use(FakeAccounts.user('a'));
    };

    await expectLater(
      subject.save(
        provider,
        accessToken: 'a-access',
        refreshToken: 'a-refresh',
      ),
      throwsA(isA<StoreAccountChanged>()),
    );

    final stored = await const FlutterSecureStorage().readAll();
    expect(stored.keys.where((key) => key.startsWith('store.')), isEmpty);
  });

  test('a save writes the access token before its expiry', () async {
    final order = <Key>[];
    storage.afterWrite = (key) async {
      order.add(key);
    };
    final subject = credentials((_) => fail('unexpected request'));

    await subject.save(
      provider,
      accessToken: 'a-access',
      refreshToken: 'a-refresh',
      accessTokenExpiration: DateTime.utc(2030),
    );

    expect(order.first, Key.refresh_token);
    expect(order, containsAll([Key.access_token, Key.expires_at]));
    expect(
      order.indexOf(Key.access_token),
      lessThan(order.indexOf(Key.expires_at)),
    );
  });

  test('a read uses the account that started it', () async {
    await accounts.use(FakeAccounts.user('b'));
    await storage.idle;
    const box = FlutterSecureStorage();
    await box.write(key: 'store.a.rema.access_token', value: 'a-access');
    await box.write(key: 'store.b.rema.access_token', value: 'b-access');

    expect(
      await storage.read(provider, Key.access_token, account: 'a'),
      'a-access',
    );
    expect(await storage.read(provider, Key.access_token), 'b-access');
  });

  test('a 401 after disconnect does not mark reconnect', () async {
    await connect(expiresIn: const Duration(hours: 1));
    final pending = Completer<http.Response>();
    final subject = credentials((request) {
      if (request.url.toString() == 'https://store.example/revoke') {
        return http.Response('', 200);
      }
      return http.Response('{"access_token":"new-access"}', 200);
    });

    final sent = subject.send(provider, (_) => pending.future);
    await pumpEventQueue();
    await subject.revoke(provider);
    pending.complete(http.Response('', 401));

    await expectLater(sent, throwsA(isA<StoreTemporarilyUnavailable>()));
    expect(await subject.reconnectRequired(provider), isFalse);
  });

  test(
    'an expired token observed before disconnect does not mark reconnect',
    () async {
      await connect(expiresIn: -const Duration(minutes: 5));
      final reading = Completer<void>();
      final release = Completer<void>();
      storage.afterRead = (key, value) async {
        if (key != Key.expires_at) return value;
        storage.afterRead = null;
        reading.complete();
        await release.future;
        return value;
      };
      final subject = credentials((_) => http.Response('', 401));

      final sent = subject.send(provider, (_) async => http.Response('', 401));
      await reading.future;
      await subject.revoke(provider);
      release.complete();

      await expectLater(sent, throwsA(isA<StoreTemporarilyUnavailable>()));
      expect(await subject.reconnectRequired(provider), isFalse);
    },
  );

  test('a disconnect during the expiry read does not mark reconnect', () async {
    await connect(expiresIn: const Duration(hours: 1));
    final reading = Completer<void>();
    final release = Completer<void>();
    storage.beforeRead = (key) async {
      if (key != Key.expires_at) return;
      storage.beforeRead = null;
      reading.complete();
      await release.future;
    };
    final subject = credentials((_) => http.Response('', 401));

    final sent = subject.send(provider, (_) async => http.Response('', 401));
    await reading.future;
    await subject.revoke(provider);
    release.complete();

    await expectLater(sent, throwsA(isA<StoreTemporarilyUnavailable>()));
    expect(await subject.reconnectRequired(provider), isFalse);
  });

  test('a new grant does not join the previous refresh', () async {
    await connect(expiresIn: -const Duration(minutes: 5));
    final gate = Completer<http.Response>();
    var calls = 0;
    final subject = credentials((_) async {
      calls++;
      if (calls == 1) return gate.future;
      return http.Response(
        '{"access_token":"second","refresh_token":"second-refresh","expires_in":3600}',
        200,
      );
    });

    final old = subject.accessToken(provider);
    await pumpEventQueue();
    await subject.save(
      provider,
      accessToken: 'fresh',
      refreshToken: 'fresh-refresh',
      accessTokenExpiration: DateTime.now().toUtc().subtract(
        const Duration(minutes: 5),
      ),
    );
    final next = subject.accessToken(provider);
    await pumpEventQueue();
    gate.complete(http.Response('{"error":"invalid_grant"}', 400));

    await expectLater(old, throwsA(isA<StoreReconnectRequired>()));
    expect(await next, 'second');
  });

  test('a save for an account that signed out stores nothing', () async {
    final subject = credentials((_) => fail('unexpected request'));
    await accounts.use(FakeAccounts.user('b'));

    await expectLater(
      subject.save(
        provider,
        account: 'a',
        accessToken: 'a-access',
        refreshToken: 'a-refresh',
      ),
      throwsA(isA<StoreAccountChanged>()),
    );

    expect(await storage.read(provider, Key.access_token), isNull);
    expect(await storage.read(provider, Key.refresh_token), isNull);
  });

  for (final (status, error) in [
    (400, 'invalid_request'),
    (401, 'invalid_client'),
    (400, 'unauthorized_client'),
  ]) {
    test('a $status $error refresh keeps the connection', () async {
      await connect(expiresIn: -const Duration(minutes: 5));
      final subject = credentials(
        (_) => http.Response('{"error":"$error"}', status),
      );

      await expectLater(
        subject.accessToken(provider),
        throwsA(isA<StoreTemporarilyUnavailable>()),
      );
      expect(await subject.reconnectRequired(provider), isFalse);
      expect(await storage.read(provider, Key.refresh_token), 'refresh');
      expect(await storage.read(provider, Key.access_token), 'old-access');
    });
  }

  test('a disconnect during a refresh commit is not undone', () async {
    await connect(expiresIn: -const Duration(minutes: 5));
    final subject = credentials(
      (request) => request.url.toString() == tokenUrl
          ? http.Response(
              '{"access_token":"new-access","refresh_token":"new-refresh"}',
              200,
            )
          : http.Response('', 200),
    );
    Future<void>? disconnect;
    storage.afterWrite = (key) async {
      if (key != Key.refresh_token || disconnect != null) return;
      disconnect = subject.revoke(provider);
    };

    await expectLater(
      subject.accessToken(provider),
      throwsA(isA<StoreReconnectRequired>()),
    );
    await disconnect;

    for (final key in Key.values) {
      expect(await storage.read(provider, key), isNull, reason: key.name);
    }
    expect(requests.last.url.toString(), 'https://store.example/revoke');
  });

  test('a refresh answered after a disconnect is discarded', () async {
    await connect(expiresIn: -const Duration(minutes: 5));
    final refreshed = Completer<http.Response>();
    final subject = credentials(
      (request) => request.url.toString() == tokenUrl
          ? refreshed.future
          : http.Response('', 200),
    );

    final token = subject.accessToken(provider);
    await pumpEventQueue();
    final disconnect = subject.revoke(provider);
    refreshed.complete(
      http.Response(
        '{"access_token":"new-access","refresh_token":"new-refresh"}',
        200,
      ),
    );

    await expectLater(token, throwsA(isA<StoreReconnectRequired>()));
    await disconnect;
    expect(await storage.read(provider, Key.access_token), isNull);
    expect(await storage.read(provider, Key.refresh_token), isNull);
  });

  test('a disconnect keeps the account that signed in meanwhile', () async {
    await connect(expiresIn: const Duration(hours: 1));
    final revoked = Completer<http.Response>();
    final subject = credentials((_) => revoked.future);

    final disconnect = subject.revoke(provider);
    await pumpEventQueue();
    await accounts.use(FakeAccounts.user('b'));
    await subject.save(
      provider,
      accessToken: 'b-access',
      refreshToken: 'b-refresh',
    );
    revoked.complete(http.Response('', 200));
    await disconnect;

    expect(requests.single.bodyFields['token'], 'refresh');
    expect(await storage.read(provider, Key.access_token), 'b-access');
    expect(await storage.read(provider, Key.refresh_token), 'b-refresh');
  });

  test('a second HTTP 401 after a refresh asks to reconnect', () async {
    await connect(expiresIn: const Duration(hours: 1));
    final subject = credentials(
      (_) => http.Response('{"access_token":"new-access"}', 200),
    );
    final sent = <String>[];

    await expectLater(
      subject.send(provider, (token) async {
        sent.add(token);
        return http.Response('', 401);
      }),
      throwsA(isA<StoreReconnectRequired>()),
    );

    expect(sent, ['old-access', 'new-access']);
    expect(await subject.reconnectRequired(provider), isTrue);
    expect(await storage.read(provider, Key.access_token), isNull);
    expect(await storage.read(provider, Key.refresh_token), isNull);
  });

  test(
    'a retry 401 does not clear a replacement that reused the token',
    () async {
      await connect(expiresIn: const Duration(hours: 1));
      final retrying = Completer<void>();
      final release = Completer<http.Response>();
      var calls = 0;
      final subject = credentials(
        (_) => http.Response('{"access_token":"new-access"}', 200),
      );

      final sent = subject.send(provider, (token) {
        calls++;
        if (calls == 1) return Future.value(http.Response('', 401));
        retrying.complete();
        return release.future;
      });
      await retrying.future;
      await subject.save(
        provider,
        accessToken: 'new-access',
        refreshToken: 'replacement-refresh',
      );
      release.complete(http.Response('', 401));

      await expectLater(sent, throwsA(isA<StoreTemporarilyUnavailable>()));
      expect(await subject.reconnectRequired(provider), isFalse);
      expect(await storage.read(provider, Key.access_token), 'new-access');
      expect(
        await storage.read(provider, Key.refresh_token),
        'replacement-refresh',
      );
    },
  );

  test('a request accepted after a refresh keeps the connection', () async {
    await connect(expiresIn: const Duration(hours: 1));
    final subject = credentials(
      (_) => http.Response('{"access_token":"new-access"}', 200),
    );

    final response = await subject.send(
      provider,
      (token) async => http.Response('', token == 'new-access' ? 200 : 401),
    );

    expect(response?.statusCode, 200);
    expect(await subject.reconnectRequired(provider), isFalse);
    expect(await storage.read(provider, Key.access_token), 'new-access');
  });

  test('HTTP 401 from the store API refreshes once and retries', () async {
    await connect(expiresIn: const Duration(hours: 1));
    final authorizations = <String?>[];
    final api = MockClient((request) async {
      if (request.url.toString() == tokenUrl) {
        return http.Response('{"access_token":"new-access"}', 200);
      }
      authorizations.add(request.headers['Authorization']);
      return request.headers['Authorization'] == 'new-access'
          ? http.Response('{"ok":true}', 200)
          : http.Response('', 401);
    });
    final client = _StoreClient(
      StoreCredentials(storage, api, Logger(level: Level.off)),
      api,
    );

    expect(await client.fetch('REMA_RECEIPTS'), {'ok': true});
    expect(authorizations, ['old-access', 'new-access']);
  });

  test('a second HTTP 401 from the store API records reconnect', () async {
    await connect(expiresIn: const Duration(hours: 1));
    final api = MockClient((request) async {
      if (request.url.toString() == tokenUrl) {
        return http.Response('{"access_token":"new-access"}', 200);
      }
      return http.Response('', 401);
    });
    final stored = StoreCredentials(storage, api, Logger(level: Level.off));
    final client = _StoreClient(stored, api);

    await expectLater(
      client.fetch('REMA_RECEIPTS'),
      throwsA(
        isA<SourceException>().having(
          (error) => error.kind,
          'kind',
          SourceErrorKind.unauthorized,
        ),
      ),
    );
    expect(await stored.reconnectRequired(provider), isTrue);
    expect(await storage.read(provider, Key.access_token), isNull);
  });

  test('account generation changes when the same account returns', () async {
    final start = storage.accountGeneration;
    await accounts.use(FakeAccounts.user('b'));
    final mid = storage.accountGeneration;
    await accounts.use(FakeAccounts.user('a'));

    expect(mid, greaterThan(start));
    expect(storage.accountGeneration, greaterThan(mid));
    expect(storage.accountId, 'a');
  });

  test('revoke for another account leaves the signed-in tokens', () async {
    await connect(expiresIn: const Duration(hours: 1));
    final subject = credentials((_) => http.Response('', 200));

    await subject.revoke(provider, account: 'someone-else');

    expect(requests, isEmpty);
    expect(await storage.read(provider, Key.access_token), 'old-access');
    expect(await storage.read(provider, Key.refresh_token), 'refresh');
  });

  test('revoke calls the revocation endpoint and clears tokens', () async {
    await connect(expiresIn: const Duration(hours: 1));
    final subject = credentials((_) => http.Response('', 200));

    await subject.revoke(provider);

    expect(requests.single.url.toString(), 'https://store.example/revoke');
    expect(requests.single.bodyFields, {
      'client_id': 'test',
      'token': 'refresh',
      'token_type_hint': 'refresh_token',
    });
    expect(await storage.read(provider, Key.access_token), isNull);
    expect(await storage.read(provider, Key.refresh_token), isNull);
  });

  test('revoke clears tokens when the store is unreachable', () async {
    await connect(expiresIn: const Duration(hours: 1));
    final subject = credentials((_) => throw http.ClientException('offline'));

    await subject.revoke(provider);

    expect(await storage.read(provider, Key.access_token), isNull);
  });

  test(
    'clearLocalGrant clears local tokens without revoking at store',
    () async {
      await connect(expiresIn: const Duration(hours: 1));
      final subject = credentials((_) => fail('unexpected HTTP call'));

      await subject.clearLocalGrant(provider);

      expect(requests, isEmpty);
      for (final key in Key.values) {
        expect(await storage.read(provider, key), isNull, reason: key.name);
      }
    },
  );

  test(
    'clearLocalGrant for another account leaves signed-in tokens intact',
    () async {
      await connect(expiresIn: const Duration(hours: 1));
      final subject = credentials((_) => fail('unexpected HTTP call'));

      await subject.clearLocalGrant(provider, account: 'someone-else');

      expect(requests, isEmpty);
      expect(await storage.read(provider, Key.access_token), 'old-access');
      expect(await storage.read(provider, Key.refresh_token), 'refresh');
    },
  );
}

/// Secure storage that lets a test act between individual writes.
class _HookedStorage extends SecureStorage {
  _HookedStorage(FakeAccounts accounts)
    : super(const FlutterSecureStorage(), auth: accounts.auth);

  Future<void> Function()? beforeResolve;
  Future<void> Function(Key key)? beforeRead;
  Future<String?> Function(Key key, String? value)? afterRead;
  Future<void> Function(Key key)? afterWrite;

  @override
  Future<String?> read(Provider provider, Key key, {String? account}) async {
    await beforeRead?.call(key);
    final value = await super.read(provider, key, account: account);
    final hook = afterRead;
    if (hook == null) return value;
    return hook(key, value);
  }

  @override
  Future<void> write(
    Provider provider,
    Key key,
    String? value, {
    String? account,
    int? generation,
  }) async {
    await beforeResolve?.call();
    await super.write(
      provider,
      key,
      value,
      account: account,
      generation: generation,
    );
    await afterWrite?.call(key);
  }
}

final class _StoreClient extends Client {
  _StoreClient(StoreCredentials credentials, http.Client client)
    : super(
        Logger(level: Level.off),
        credentials,
        client,
        provider: Provider.rema,
      );
}
