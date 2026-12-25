import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/domains/intake/api.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/i_oauth_service.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/source_adapter.dart';
import 'package:foodsavr/features/third_party_integration/models/connection_model.dart';
import 'package:foodsavr/features/third_party_integration/models/provider_model.dart';
import 'package:foodsavr/features/third_party_integration/oauth_controller.dart';
import 'package:foodsavr/controllers/store_purchase_sync_controller.dart';
import 'package:foodsavr/features/third_party_integration/services/import_service.dart';
import 'package:foodsavr/features/third_party_integration/services/source_adapter_registry.dart';
import 'package:foodsavr/injection.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/services/feature_module_resolver.dart';
import 'package:foodsavr/services/product_service.dart';
import 'package:foodsavr/services/secure_storage_service.dart';
import 'package:http/http.dart' as http;
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../../helpers/feature_modules.dart';
import 'support/fake_accounts.dart';

class _MockOAuthService extends Mock implements IOAuthService {}

class _MockAuthService extends Mock implements IAuthService {}

class _Products extends Mock implements ProductService {}

/// A source registered only in this test, the way a new source registers
/// itself in production.
class _FakeMarket implements SourceAdapter {
  @override
  String get id => 'fake-market';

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
      Connection(sourceId: id, connected: true);

  @override
  bool get usesWebView => false;

  @override
  Future<void> connect() async {}

  @override
  void cancelConnect() {}

  @override
  Future<void> disconnect({String? account}) async {}

  @override
  Future<TransactionPage> listTransactions({String? since}) async =>
      const TransactionPage([
        RawTransaction(
          externalId: 'receipt-1',
          chain: 'Fake Market',
          lines: [RawTransactionLine(externalId: 'apple', name: 'Apple')],
        ),
      ]);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() => registerFallbackValue(Provider.coop));

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    await getIt.reset();
    await configureDependencies();
    // Import and the scanner receive ProductService. A stand-in keeps this
    // container off Firestore; these tests never write a batch.
    await getIt.unregister<ProductService>();
    getIt.registerSingleton<ProductService>(_Products());

    // Replace what reaches Firebase; the adapters keep their generated
    // registrations.
    final accounts = FakeAccounts();
    await accounts.use(FakeAccounts.user('a'));
    final auth = _MockAuthService();
    when(() => auth.getUserId()).thenReturn('a');
    final oauth = _MockOAuthService();
    when(() => oauth.getConnection(any())).thenAnswer(
      (invocation) async => Connection(
        sourceId: (invocation.positionalArguments.single as Provider).name,
      ),
    );
    getIt
      ..registerLazySingleton<SecureStorage>(
        () => SecureStorage(const FlutterSecureStorage(), auth: accounts.auth),
      )
      ..registerLazySingleton<IAuthService>(() => auth)
      ..registerLazySingleton<IOAuthService>(() => oauth)
      ..registerLazySingleton<FeatureModuleResolver>(liveResolver)
      // The new source's only change: its own registration.
      ..registerLazySingleton<SourceAdapter>(
        _FakeMarket.new,
        instanceName: '_FakeMarket',
      );
  });

  tearDown(() => getIt.reset());

  test('the registry lists a newly registered adapter with the shipped '
      'ones', () {
    final registry = getIt<SourceAdapterRegistry>();
    expect(
      [for (final adapter in registry.adapters) adapter.id],
      ['coop', 'fake-market', 'rema', 'trumf'],
    );
    for (final id in ['coop', 'rema', 'trumf']) {
      expect(registry.byId(id)?.capabilities, {
        SourceCapability.purchaseHistory,
        SourceCapability.loyaltyCode,
      });
    }
  });

  test('the intake registry bridges every registered adapter, without '
      'Firebase', () {
    // Every registered SourceAdapter (Rema, Coop, Trumf, and the one
    // registered only in this test) is exposed through the intake domain's
    // ExternalSourceRegistry, alphabetically, with no hardcoded provider
    // list anywhere.
    final sources = getIt<ExternalSourceRegistry>();

    expect(sources.sources.map((source) => source.id), [
      'coop',
      'fake-market',
      'rema',
      'trumf',
    ]);
    expect(sources.byId('rema')?.displayName, 'Rema');
    expect(sources.withPurchaseHistory.map((source) => source.id), [
      'coop',
      'fake-market',
      'rema',
      'trumf',
    ]);
    // No Firebase app was initialized anywhere: the registry and its
    // adapters resolve from the real container alone.
  });

  test('the connection list shows it', () async {
    final controller = getIt<OAuthController>();

    await controller.loadConnections();

    expect(controller.connections.map((c) => c.sourceId), [
      'coop',
      'fake-market',
      'rema',
      'trumf',
    ]);
  });

  test('the import reads it', () async {
    final import = ImportService(
      getIt<IAuthService>(),
      Logger(),
      getIt<SecureStorage>(),
      http.Client(),
      sources: getIt<SourceAdapterRegistry>(),
    );

    final products = await import.getProducts();

    // BFF is not configured, so Coop, Rema, and Trumf skip cleanly and only
    // the new source delivers.
    expect([for (final p in products) p.id], ['apple']);
  });

  test(
    'the production container registers ImportService and Sync purchases',
    () {
      expect(getIt.isRegistered<ImportService>(), isTrue);
      expect(getIt.isRegistered<StorePurchaseSyncController>(), isTrue);
    },
  );
}
