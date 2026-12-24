import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/features/third_party_integration/adapters/coop_adapter.dart';
import 'package:foodsavr/features/third_party_integration/adapters/rema_adapter.dart';
import 'package:foodsavr/features/third_party_integration/adapters/trumf_adapter.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/i_integration_bff_client.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/i_oauth_service.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/source_adapter.dart';
import 'package:foodsavr/features/third_party_integration/models/provider_model.dart';
import 'package:foodsavr/features/third_party_integration/services/import_service.dart';
import 'package:foodsavr/features/third_party_integration/services/source_adapter_registry.dart';
import 'package:foodsavr/features/third_party_integration/services/store_credentials.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/services/secure_storage_service.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';

import 'support/fake_accounts.dart';
import 'support/rema_env.dart';

class _MockOAuthService extends Mock implements IOAuthService {}

class _MockAuthService extends Mock implements IAuthService {}

class _MockBffClient extends Mock implements IIntegrationBffClient {}

/// Triggers [onAfterSend] strictly after a [StoreCredentials.send] call has
/// succeeded, so tests can switch accounts between two successful requests.
class _SwitchingCredentials extends StoreCredentials {
  _SwitchingCredentials(
    super.storage,
    super.client,
    super.logger, {
    required this.onAfterSend,
  });

  final Future<void> Function(int completedSends) onAfterSend;
  int _completedSends = 0;

  @override
  Future<http.Response?> send(
    Provider provider,
    Future<http.Response> Function(String accessToken) request,
  ) async {
    final response = await super.send(provider, request);
    _completedSends++;
    await onAfterSend(_completedSends);
    return response;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final logger = Logger(level: Level.off);
  late FakeAccounts accounts;
  late SecureStorage storage;
  late StoreCredentials credentials;
  late _MockAuthService auth;

  final api = MockClient((request) async {
    final path = request.url.path;
    if (path.endsWith('/heads')) {
      return http.Response(
        jsonEncode([
          {
            'transactions': [
              {'id': 7},
              {'storeName': 'no id'},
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
            {
              'productCode': 'p1',
              'prodtxt1': 'Lettmelk',
              'prodtxt3': '7038010000737',
              'pieces': 2,
            },
            {'productCode': 'pant', 'pieces': 1},
            {'productCode': 'p2', 'prodtxt2': 'Returned', 'pieces': 0},
            {'prodtxt1': 'No code'},
          ],
        }),
        200,
      );
    }
    return http.Response('', 404);
  });

  setUp(() async {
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
    auth = _MockAuthService();
    when(() => auth.getUserId()).thenReturn('user');
  });

  Future<void> connect({
    StoreCredentials? target,
    String accessToken = 'access',
  }) => (target ?? credentials).save(
    Provider.rema,
    accessToken: accessToken,
    refreshToken: 'refresh',
    accessTokenExpiration: DateTime.now().toUtc().add(const Duration(hours: 1)),
  );

  RemaAdapter adapter({StoreCredentials? creds, http.Client? client}) =>
      RemaAdapter(
        _MockOAuthService(),
        logger,
        creds ?? credentials,
        client ?? api,
      );

  test('lists receipts with their purchased rows', () async {
    await connect();

    final page = await adapter().listTransactions();

    final transaction = page.transactions.single;
    expect(transaction.externalId, '7');
    expect(transaction.chain, 'Rema 1000');
    expect(
      [for (final line in transaction.lines) line.externalId],
      ['p1', 'p2'],
    );
    expect(page.cursor, isNull);
  });

  test('imports Rema purchases as before', () async {
    await connect();
    final service = ImportService(
      auth,
      logger,
      storage,
      api,
      sources: SourceAdapterRegistry([adapter()]),
    );

    final product = (await service.getProducts()).single;

    expect(product.id, 'p1');
    expect(product.name, 'Lettmelk');
    expect(product.description, '');
    expect(product.barcode, '7038010000737');
    expect(product.userId, 'user');
    expect(product.toJson().containsKey('expiries'), isFalse);
  });

  test('an unconnected Rema imports nothing instead of failing', () async {
    final service = ImportService(
      auth,
      logger,
      storage,
      api,
      sources: SourceAdapterRegistry([adapter()]),
    );

    expect(await service.getProducts(), isEmpty);
  });

  test('discards the import when the account switches between two successful '
      'receipt requests', () async {
    final requestedPaths = <String>[];
    final twoReceiptApi = MockClient((request) async {
      final path = request.url.path;
      requestedPaths.add(path);
      if (path.endsWith('/heads')) {
        return http.Response(
          jsonEncode([
            {
              'transactions': [
                {'id': 7},
                {'id': 8},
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
      if (path.endsWith('/rows/8')) {
        return http.Response(
          jsonEncode({
            'rows': [
              {'productCode': 'p2', 'prodtxt1': 'OtherAccount', 'pieces': 1},
            ],
          }),
          200,
        );
      }
      return http.Response('', 404);
    });

    final switching = _SwitchingCredentials(
      storage,
      MockClient((_) async => fail('no token request')),
      logger,
      onAfterSend: (completedSends) async {
        // 1: /heads, 2: /rows/7 -> switch to account b before /rows/8.
        if (completedSends == 2) {
          await accounts.use(FakeAccounts.user('b'));
        }
      },
    );
    await connect(target: switching, accessToken: 'access-a');
    await accounts.use(FakeAccounts.user('b'));
    await connect(target: switching, accessToken: 'access-b');
    await accounts.use(FakeAccounts.user('a'));
    when(
      () => auth.getUserId(),
    ).thenAnswer((_) => accounts.auth.currentUser?.uid);

    final service = ImportService(
      auth,
      logger,
      storage,
      twoReceiptApi,
      credentials: switching,
      sources: SourceAdapterRegistry([
        adapter(creds: switching, client: twoReceiptApi),
      ]),
    );

    expect(await service.getProducts(), isEmpty);
    expect(requestedPaths, isNot(contains(endsWith('/rows/8'))));
  });

  test('discards the import when the same account re-signs in between receipt '
      'requests', () async {
    final requestedPaths = <String>[];
    final twoReceiptApi = MockClient((request) async {
      final path = request.url.path;
      requestedPaths.add(path);
      if (path.endsWith('/heads')) {
        return http.Response(
          jsonEncode([
            {
              'transactions': [
                {'id': 7},
                {'id': 8},
              ],
            },
          ]),
          200,
        );
      }
      if (path.endsWith('/rows/7') || path.endsWith('/rows/8')) {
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

    final switching = _SwitchingCredentials(
      storage,
      MockClient((_) async => fail('no token request')),
      logger,
      onAfterSend: (completedSends) async {
        if (completedSends == 2) {
          await accounts.use(null);
          await accounts.use(FakeAccounts.user('a'));
        }
      },
    );
    await connect(target: switching, accessToken: 'access-a');
    when(
      () => auth.getUserId(),
    ).thenAnswer((_) => accounts.auth.currentUser?.uid);

    final service = ImportService(
      auth,
      logger,
      storage,
      twoReceiptApi,
      credentials: switching,
      sources: SourceAdapterRegistry([
        adapter(creds: switching, client: twoReceiptApi),
      ]),
    );

    expect(await service.getProducts(), isEmpty);
    expect(requestedPaths, isNot(contains(endsWith('/rows/8'))));
  });

  test('the shipped registry lists Coop, Rema and Trumf', () {
    final oauth = _MockOAuthService();
    final bffClient = _MockBffClient();
    when(() => bffClient.isConfigured).thenReturn(false);
    final registry = SourceAdapterRegistry.alphabetical([
      TrumfAdapter(oauth, bffClient),
      adapter(),
      CoopAdapter(oauth, bffClient),
    ]);

    expect(
      [for (final a in registry.adapters) a.id],
      ['coop', 'rema', 'trumf'],
    );
    expect(
      [
        for (final a in registry.withCapability(
          SourceCapability.purchaseHistory,
        ))
          a.id,
      ],
      ['coop', 'rema', 'trumf'],
    );
  });
}
