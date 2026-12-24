import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/controllers/pending_items_controller.dart';
import 'package:foodsavr/controllers/store_purchase_sync_controller.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/i_oauth_service.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/source_adapter.dart';
import 'package:foodsavr/features/third_party_integration/models/connection_model.dart';
import 'package:foodsavr/features/third_party_integration/oauth_controller.dart';
import 'package:foodsavr/features/third_party_integration/services/import_service.dart';
import 'package:foodsavr/features/third_party_integration/services/source_adapter_registry.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/interfaces/i_receipt_repository.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/platform/storage/local_key_value_store.dart';
import 'package:foodsavr/services/product_service.dart';
import 'package:foodsavr/services/receipt_ingestion_service.dart';
import 'package:foodsavr/services/secure_storage_service.dart';
import 'package:http/http.dart' as http;
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';

class _MockAuthService extends Mock implements IAuthService {}

class _MockOAuthService extends Mock implements IOAuthService {}

class _MockProducts extends Mock implements ProductService {}

class _MockIngestion extends Mock implements ReceiptIngestionService {}

class _MockReceipts extends Mock implements IReceiptRepository {}

class _FakePurchaseSource implements SourceAdapter {
  _FakePurchaseSource({required this.connected, required this.page});

  bool connected;
  final TransactionPage page;

  @override
  String get id => 'rema';

  @override
  String get displayName => 'Rema';

  @override
  String get logoPath => 'assets/logos/rema.svg';

  @override
  Set<SourceCapability> get capabilities => const {
    SourceCapability.purchaseHistory,
  };

  @override
  Future<Connection?> connection() async =>
      Connection(sourceId: id, connected: connected);

  @override
  bool get usesWebView => false;

  @override
  Future<void> connect() async {}

  @override
  void cancelConnect() {}

  @override
  Future<void> disconnect({String? account}) async {}

  @override
  Future<TransactionPage> listTransactions({String? since}) async {
    if (since != null) return const TransactionPage([]);
    return page;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _MockAuthService auth;
  late _MockOAuthService oauthService;
  late _MockProducts products;
  late PendingItemsController pending;
  late InMemoryLocalKeyValueStore store;
  late Logger logger;
  late _FakePurchaseSource source;
  late ImportService importService;
  late OAuthController oauth;
  late StorePurchaseSyncController controller;
  final written = <Product>[];

  const catalogProduct = Product(
    id: 'cat-milk',
    name: 'Tine Helmelk',
    description: '',
    userId: 'user-1',
    barcode: '7038010000737',
  );

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    written.clear();
    auth = _MockAuthService();
    when(() => auth.getUserId()).thenReturn('user-1');
    oauthService = _MockOAuthService();
    when(() => oauthService.signedInAccount).thenReturn('user-1');
    when(() => oauthService.signedInSession).thenReturn(('user-1', 1));
    products = _MockProducts();
    when(
      () => products.getProducts(any()),
    ).thenAnswer((_) async => [catalogProduct]);
    when(() => products.addProduct(any())).thenAnswer((invocation) async {
      final product = invocation.positionalArguments.single as Product;
      written.add(product);
      return product.copyWith(id: 'saved-${written.length}');
    });
    logger = Logger(level: Level.off);
    pending = PendingItemsController(
      _MockIngestion(),
      products,
      _MockReceipts(),
      logger,
    );
    store = InMemoryLocalKeyValueStore();
    source = _FakePurchaseSource(
      connected: true,
      page: const TransactionPage([
        RawTransaction(
          externalId: 'tx-100',
          chain: 'Rema 1000',
          lines: [
            RawTransactionLine(
              externalId: 'p-barcode',
              name: 'Rema Melk',
              quantity: 2,
              barcode: '7038010000737',
            ),
            RawTransactionLine(
              externalId: 'p-pending',
              name: 'Helmelk',
              quantity: 1,
            ),
          ],
        ),
      ]),
    );
    importService = ImportService(
      auth,
      logger,
      SecureStorage(const FlutterSecureStorage()),
      http.Client(),
      sources: SourceAdapterRegistry([source]),
    );
    oauth = OAuthController(
      oauthService,
      logger,
      sources: SourceAdapterRegistry([source]),
      isWebOverride: false,
    );
    controller = StorePurchaseSyncController(
      auth,
      importService,
      products,
      pending,
      oauth,
      store,
      logger,
    );
  });

  tearDown(() {
    controller.dispose();
    pending.dispose();
    oauth.dispose();
  });

  setUpAll(() {
    registerFallbackValue(
      const Product(
        id: 'fallback',
        name: 'fallback',
        description: '',
        userId: 'user-1',
      ),
    );
  });

  test(
    'hides Sync purchases until a connected store can deliver history',
    () async {
      source.connected = false;
      await controller.refreshAvailability();
      expect(controller.canSync, isFalse);

      source.connected = true;
      await controller.refreshAvailability();
      expect(controller.canSync, isTrue);
    },
  );

  test(
    'writes accepted lines, queues withheld lines, and skips duplicates on a second sync',
    () async {
      await controller.syncPurchases();

      expect(controller.error, isNull);
      expect(written, hasLength(1));
      expect(written.single.name, 'Tine Helmelk');
      expect(controller.lastSavedCount, 1);
      expect(controller.lastReviewCount, greaterThan(0));
      expect(pending.countFor('user-1'), controller.lastReviewCount);

      await controller.syncPurchases();
      expect(written, hasLength(1));
      expect(controller.lastSavedCount, 0);
    },
  );
}
