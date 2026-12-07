import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/features/third_party_integration/adapters/coop_adapter.dart';
import 'package:foodsavr/features/third_party_integration/adapters/rema_adapter.dart';
import 'package:foodsavr/features/third_party_integration/adapters/trumf_adapter.dart';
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final logger = Logger(level: Level.off);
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
    final accounts = FakeAccounts();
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

  Future<void> connect() => credentials.save(
    Provider.rema,
    accessToken: 'access',
    refreshToken: 'refresh',
    accessTokenExpiration: DateTime.now().toUtc().add(const Duration(hours: 1)),
  );

  RemaAdapter adapter() =>
      RemaAdapter(_MockOAuthService(), logger, credentials, api);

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
    expect(product.receiptChain, 'Rema 1000');
    expect(product.receiptLineName, 'Lettmelk');
    expect(product.barcode, '7038010000737');
    expect(product.userId, 'user');
    expect(product.expiries.single.quantity, 2);
    expect(product.expiries.single.estimated, isTrue);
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

  test('the shipped registry lists Coop, Rema and Trumf', () {
    final oauth = _MockOAuthService();
    final registry = SourceAdapterRegistry.registered(
      CoopAdapter(oauth),
      adapter(),
      TrumfAdapter(oauth),
    );

    expect(
      [for (final a in registry.adapters) a.provider],
      [Provider.coop, Provider.rema, Provider.trumf],
    );
    expect(
      [
        for (final a in registry.withCapability(
          SourceCapability.purchaseHistory,
        ))
          a.id,
      ],
      ['rema'],
    );
  });
}
