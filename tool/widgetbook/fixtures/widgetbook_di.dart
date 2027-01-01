import 'package:clock/clock.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:foodsavr/app/route_intents.dart';
import 'package:foodsavr/contracts/contracts.dart';
import 'package:foodsavr/controllers/collection_preferences_controller.dart';
import 'package:foodsavr/controllers/dashboard_controller.dart';
import 'package:foodsavr/controllers/preferences_controller.dart';
import 'package:foodsavr/controllers/user_controller.dart';
import 'package:foodsavr/domains/catalog/api.dart';
import 'package:foodsavr/domains/catalog/testing.dart';
import 'package:foodsavr/domains/intake/api.dart';
import 'package:foodsavr/domains/intake/src/session_receipt_line_tracker.dart';
import 'package:foodsavr/domains/inventory/api.dart';
import 'package:foodsavr/domains/inventory/testing.dart';
import 'package:foodsavr/domains/suggestions/api.dart';
import 'package:foodsavr/domains/suggestions/testing.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/i_oauth_service.dart';
import 'package:foodsavr/features/third_party_integration/models/connection_model.dart';
import 'package:foodsavr/features/third_party_integration/models/provider_model.dart';
import 'package:foodsavr/features/third_party_integration/oauth_controller.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/interfaces/i_collection_repository.dart';
import 'package:foodsavr/interfaces/i_error_reporter.dart';
import 'package:foodsavr/interfaces/i_preferences_repository.dart';
import 'package:foodsavr/interfaces/i_product_repository.dart';
import 'package:foodsavr/interfaces/i_receipt_repository.dart';
import 'package:foodsavr/interfaces/i_validator.dart';
import 'package:foodsavr/models/collection_model.dart';
import 'package:foodsavr/models/inventory_command.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/models/receipt_record.dart';
import 'package:foodsavr/models/shopping_text_item.dart';
import 'package:foodsavr/models/user_preferences_model.dart';
import 'package:foodsavr/models/waste_insight.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/barcode_lookup_queue.dart';
import 'package:foodsavr/services/camera_capability.dart';
import 'package:foodsavr/services/camera_permission_service.dart';
import 'package:foodsavr/services/camera_preference_service.dart';
import 'package:foodsavr/services/collection_service.dart';
import 'package:foodsavr/services/data_export_service.dart';
import 'package:foodsavr/services/feature_module_remote_config.dart';
import 'package:foodsavr/services/feature_module_resolver.dart';
import 'package:foodsavr/services/mode_switcher_preferences.dart';
import 'package:foodsavr/services/insights/insight_generator.dart';
import 'package:foodsavr/services/owned_stock.dart';
import 'package:foodsavr/services/product_service.dart';
import 'package:foodsavr/services/scan_stock_service.dart';
import 'package:foodsavr/utils/collection_create_flow.dart';
import 'package:foodsavr/utils/dashboard_actions.dart';
import 'package:foodsavr/utils/expiry_capture.dart';
import 'package:foodsavr/utils/product_add_helper.dart';
import 'package:foodsavr/utils/sign_out_flow.dart';
import 'package:foodsavr/utils/theme_notifier.dart';
import 'package:foodsavr/utils/user_error.dart';
import 'package:foodsavr/validation/validation_result.dart';
import 'package:foodsavr/widgets/collection/quick_import_shopping_dialog.dart';
import 'package:logger/logger.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../addons/feature_module_knob.dart';
import 'kitchen_fixtures.dart';

bool _initialized = false;
late _WidgetbookStore _store;

/// Registers pure in-memory FoodSavr services and controllers into [getIt]
/// with zero Firebase, Firestore, SharedPreferences, or camera hardware calls.
void ensureWidgetbookDependencies() {
  if (_initialized) return;
  _initialized = true;
  getIt.allowReassignment = true;
  _store = _WidgetbookStore();
  _seedPopulated(_store);

  final logger = Logger(level: Level.off);
  final auth = _WidgetbookAuthService();
  final errorReporter = _NoOpErrorReporter();
  final userErrors = UserErrors(logger, errorReporter);
  final routes = _WidgetbookIntentRoutes();
  final themeNotifier = _WidgetbookThemeNotifier();
  final prefsRepo = _InMemoryPreferencesRepository();
  final prefsController = PreferencesController(auth, prefsRepo, logger);
  final modeSwitcher = ModeSwitcherService(prefsController);

  final collectionRepo = _InMemoryCollectionRepository(_store);
  final productRepo = _InMemoryProductRepository(_store);
  final inventoryApi = _store.inventoryApi;
  final ownedStock = OwnedStock(inventoryApi);
  final collectionService = CollectionService(
    collectionRepo,
    _PassThroughValidator<Collection>(),
    logger,
  );
  final collectionPrefs = CollectionPreferencesController(
    prefsController,
    collectionService,
    logger,
  );

  final remoteConfig = FeatureModuleRemoteConfig(null, const {}, logger);
  final moduleResolver = FeatureModuleResolver(
    buildWidgetbookFeatureModules(),
    remoteConfig,
    prefsController,
  );

  final receiptLines = SessionReceiptLineTracker();
  final productService = ProductService(
    productRepo,
    _PassThroughValidator<Product>(),
    logger,
    clock: const Clock(),
    receiptLines: receiptLines,
    inventory: inventoryApi,
    entries: inventoryApi,
    stock: ownedStock,
    modules: moduleResolver,
  );

  final catalogApi = _store.catalogApi;
  final suggestionsApi = _store.suggestionsApi;
  final receiptRepo = _InMemoryReceiptRepository(_store);
  final wasteGenerator = _InMemoryWasteGenerator(_store);

  final dashboardController = DashboardController(
    auth,
    collectionService,
    collectionPrefs,
    receiptRepo,
    wasteGenerator,
    logger,
    ownedStock,
  );

  final scanStock = ScanStockService(
    catalogApi,
    inventoryApi,
    inventoryApi,
    BarcodeLookupQueue.memory(),
    logger: logger,
    modules: moduleResolver,
  );

  final cameraPref = _InMemoryCameraPreferenceService();
  final cameraPerm = _InMemoryCameraPermissionService(cameraPref);
  final cameraCapability = _InMemoryCameraCapability(cameraPref, cameraPerm);

  final expiryCapture = ExpiryCapture(cameraCapability, collectionPrefs);
  final quickImport = QuickImportShopping(auth, collectionService, userErrors);
  final createFlow = CollectionCreateFlow(
    auth,
    collectionService,
    userErrors,
    routes,
  );
  final productAdd = ProductAddHelper(
    collectionPrefs,
    auth,
    scanStock,
    cameraCapability,
    userErrors,
    routes,
  );
  final dashboardActions = DashboardActions(productAdd, createFlow);
  final exportService = DataExportService(
    collectionService,
    productService,
    sink: (_) async => false,
    stock: ownedStock,
  );
  final domainLifecycle = _InMemoryDomainLifecycle();
  final oauthController = OAuthController(_InMemoryOAuthService(), logger);
  final userController = UserController(auth, logger);
  final signOutFlow = SignOutFlow(auth, logger);

  getIt
    ..registerSingleton<Logger>(logger)
    ..registerSingleton<IAuthService>(auth)
    ..registerSingleton<IErrorReporter>(errorReporter)
    ..registerSingleton<UserErrors>(userErrors)
    ..registerSingleton<IntentRoutes>(routes)
    ..registerSingleton<ThemeNotifier>(themeNotifier)
    ..registerSingleton<IPreferencesRepository>(prefsRepo)
    ..registerSingleton<PreferencesController>(prefsController)
    ..registerSingleton<ModeSwitcherService>(modeSwitcher)
    ..registerSingleton<ICollectionRepository>(collectionRepo)
    ..registerSingleton<IProductRepository>(productRepo)
    ..registerSingleton<InventoryApi>(inventoryApi)
    ..registerSingleton<InventoryEntryApi>(inventoryApi)
    ..registerSingleton<OwnedStock>(ownedStock)
    ..registerSingleton<CollectionService>(collectionService)
    ..registerSingleton<CollectionPreferencesController>(collectionPrefs)
    ..registerSingleton<FeatureModuleRemoteConfig>(remoteConfig)
    ..registerSingleton<FeatureModuleResolver>(moduleResolver)
    ..registerSingleton<ProductService>(productService)
    ..registerSingleton<CatalogApi>(catalogApi)
    ..registerSingleton<SuggestionsApi>(suggestionsApi)
    ..registerSingleton<IntakeReceiptLineTracker>(receiptLines)
    ..registerSingleton<IReceiptRepository>(receiptRepo)
    ..registerSingleton<InsightGenerator<WasteInsight>>(wasteGenerator)
    ..registerSingleton<DashboardController>(dashboardController)
    ..registerSingleton<ScanStockService>(scanStock)
    ..registerSingleton<CameraPreferenceService>(cameraPref)
    ..registerSingleton<CameraPermissionService>(cameraPerm)
    ..registerSingleton<CameraCapability>(cameraCapability)
    ..registerSingleton<ExpiryCapture>(expiryCapture)
    ..registerSingleton<QuickImportShopping>(quickImport)
    ..registerSingleton<CollectionCreateFlow>(createFlow)
    ..registerSingleton<ProductAddHelper>(productAdd)
    ..registerSingleton<DashboardActions>(dashboardActions)
    ..registerSingleton<DataExportService>(exportService)
    ..registerSingleton<DomainLifecycle>(domainLifecycle)
    ..registerSingleton<OAuthController>(oauthController)
    ..registerSingleton<UserController>(userController)
    ..registerSingleton<SignOutFlow>(signOutFlow);
}

final Set<State<WidgetbookScenarioHost>> _activeEmptyHosts =
    <State<WidgetbookScenarioHost>>{};
bool _reconcileScheduled = false;
bool _dashboardReloadScheduled = false;

bool _syncStoreData({required bool emptyAccount}) {
  ensureWidgetbookDependencies();
  if (_store.emptyAccount == emptyAccount) return false;
  _store.emptyAccount = emptyAccount;
  if (emptyAccount) {
    _seedEmpty(_store);
  } else {
    _seedPopulated(_store);
  }
  getIt<ProductService>().invalidateCache();
  getIt<OwnedStock>().invalidateCache();
  return true;
}

void _scheduleDashboardReload() {
  if (_dashboardReloadScheduled) return;
  _dashboardReloadScheduled = true;
  Future.microtask(() async {
    _dashboardReloadScheduled = false;
    if (!_initialized) return;
    await getIt<DashboardController>().load(forceRefresh: true);
  });
}

void _scheduleReconcileScenario() {
  if (_reconcileScheduled) return;
  _reconcileScheduled = true;
  Future.microtask(() {
    _reconcileScheduled = false;
    if (!_initialized) return;
    final desiredEmpty = _activeEmptyHosts.isNotEmpty;
    if (_syncStoreData(emptyAccount: desiredEmpty)) {
      _scheduleDashboardReload();
    }
  });
}

/// Switches the in-memory fixture store between populated kitchen data and an
/// empty account for ADR 0008 zero-data Dashboard states, then reloads
/// [DashboardController].
Future<void> applyWidgetbookScenario({bool emptyAccount = false}) async {
  final changed = _syncStoreData(emptyAccount: emptyAccount);
  if (!changed) return;
  await getIt<DashboardController>().load(forceRefresh: true);
}

void _seedPopulated(_WidgetbookStore store) {
  store.collections
    ..clear()
    ..addAll(KitchenFixtures.collections);
  store.products
    ..clear()
    ..addAll(KitchenFixtures.allProducts());
  store.receipts
    ..clear()
    ..addAll(KitchenFixtures.receipts());
  store.waste = KitchenFixtures.wasteInsight();

  store.inventoryApi.clearEntriesForOwner(KitchenFixtures.userOwner);
  for (final entry in KitchenFixtures.inventoryEntries()) {
    store.inventoryApi.restoreEntry(entry);
  }

  store.suggestionsApi.suggestionsByOwner[KitchenFixtures.userId] =
      KitchenFixtures.shoppingSuggestions();

  store.catalogApi
    ..canReview = true
    ..personal[KitchenFixtures.userId] = {
      for (final entry in KitchenFixtures.personalCatalogEntries())
        entry.id: entry,
    }
    ..globalEntries.clear()
    ..globalEntries.addAll(KitchenFixtures.globalCatalogEntries())
    ..reviewQueue.clear()
    ..reviewQueue.addAll(KitchenFixtures.catalogReviewCandidates());
}

void _seedEmpty(_WidgetbookStore store) {
  store.collections.clear();
  store.products.clear();
  store.receipts.clear();
  store.waste = null;
  store.inventoryApi.clearEntriesForOwner(KitchenFixtures.userOwner);
  store.suggestionsApi.suggestionsByOwner[KitchenFixtures.userId] = const [];
  store.catalogApi.personal.clear();
  store.catalogApi.reviewQueue.clear();
}

/// Wraps a story that relies on [DashboardController] or shared DI fixtures so
/// switching ADR 0008 presets or navigating away from zero-data stories keeps
/// the in-memory fixture store in sync without mutating state during build.
class WidgetbookScenarioHost extends StatefulWidget {
  const WidgetbookScenarioHost({
    super.key,
    required this.emptyAccount,
    required this.child,
  });

  final bool emptyAccount;
  final Widget child;

  @override
  State<WidgetbookScenarioHost> createState() => _WidgetbookScenarioHostState();
}

class _WidgetbookScenarioHostState extends State<WidgetbookScenarioHost> {
  void _syncHostRegistration() {
    if (widget.emptyAccount) {
      _activeEmptyHosts.add(this);
    } else {
      _activeEmptyHosts.remove(this);
    }
    final desiredEmpty = _activeEmptyHosts.isNotEmpty;
    if (_syncStoreData(emptyAccount: desiredEmpty)) {
      _scheduleDashboardReload();
    }
  }

  @override
  void initState() {
    super.initState();
    _syncHostRegistration();
  }

  @override
  void activate() {
    super.activate();
    _syncHostRegistration();
  }

  @override
  void didUpdateWidget(covariant WidgetbookScenarioHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.emptyAccount != widget.emptyAccount) {
      _syncHostRegistration();
    }
  }

  @override
  void deactivate() {
    _activeEmptyHosts.remove(this);
    _scheduleReconcileScenario();
    super.deactivate();
  }

  @override
  void dispose() {
    _activeEmptyHosts.remove(this);
    _scheduleReconcileScenario();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _WidgetbookStore {
  bool emptyAccount = false;
  final List<Collection> collections = [];
  final List<Product> products = [];
  final List<ReceiptRecord> receipts = [];
  WasteInsight? waste;
  final FakeInventoryApi inventoryApi = FakeInventoryApi();
  final FakeCatalogApi catalogApi = FakeCatalogApi();
  final FakeSuggestionsApi suggestionsApi = FakeSuggestionsApi();
}

extension on FakeInventoryApi {
  void clearEntriesForOwner(OwnerId ownerId) {
    // FakeInventoryApi stores entries in-memory keyed by ownerId; delete each
    // existing entry if present from an earlier scenario.
    for (final existing in KitchenFixtures.inventoryEntries()) {
      deleteEntry(ownerId, existing.id);
    }
  }
}

class _WidgetbookUserInfo implements UserInfo {
  _WidgetbookUserInfo(this._providerId);

  final String _providerId;

  @override
  String get providerId => _providerId;

  @override
  String? get displayName => 'Kari Nordmann';

  @override
  String? get email => 'kari@foodsavr.app';

  @override
  String? get phoneNumber => null;

  @override
  String? get photoURL => null;

  @override
  String? get uid => KitchenFixtures.userId;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _WidgetbookUser implements User {
  @override
  String get uid => KitchenFixtures.userId;

  @override
  String? get email => 'kari@foodsavr.app';

  @override
  String? get displayName => 'Kari Nordmann';

  @override
  String? get photoURL => null;

  @override
  bool get isAnonymous => false;

  @override
  bool get emailVerified => true;

  @override
  List<UserInfo> get providerData => [_WidgetbookUserInfo('password')];

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _WidgetbookAuthService implements IAuthService {
  final User _user = _WidgetbookUser();

  @override
  User? get currentUser => _user;

  @override
  Stream<User?> get authStateChanges => const Stream.empty();

  @override
  String? getUserId() => KitchenFixtures.userId;

  @override
  Future<void> changeEmail({
    required String currentPassword,
    required String newEmail,
  }) async {}

  @override
  Future<void> deleteAccount({
    bool reauthenticate = false,
    String? password,
  }) async {}

  @override
  Future<void> linkFacebookProvider() async {}

  @override
  Future<void> linkGoogleProvider() async {}

  @override
  Future<void> linkPasswordCredential({
    required String email,
    required String password,
  }) async {}

  @override
  Future<void> sendPasswordResetEmail(String email) async {}

  @override
  Future<UserCredential> signIn({
    required String email,
    required String password,
    bool rememberMe = false,
  }) => throw UnimplementedError();

  @override
  Future<UserCredential> signInAsGuest() => throw UnimplementedError();

  @override
  Future<UserCredential> signInWithFacebook() => throw UnimplementedError();

  @override
  Future<UserCredential> signInWithGoogle() => throw UnimplementedError();

  @override
  Future<void> signOut() async {}

  @override
  Future<UserCredential> signUp({
    required String email,
    required String password,
  }) => throw UnimplementedError();
}

class _NoOpErrorReporter implements IErrorReporter {
  @override
  bool get isEnabled => false;

  @override
  String get name => 'widgetbook-noop';

  @override
  Future<void> recordError(
    Object error,
    StackTrace? stack, {
    String? reason,
    bool fatal = false,
    Map<String, Object?> context = const {},
  }) async {}

  @override
  Future<void> recordFlutterError(
    FlutterErrorDetails details, {
    bool fatal = false,
  }) async {}
}

class _WidgetbookIntentRoutes implements IntentRoutes {
  @override
  Future<T?> open<T>(
    BuildContext context,
    RouteIntent intent, {
    VoidCallback? onChanged,
  }) async {
    return null;
  }
}

class _WidgetbookThemeNotifier extends ChangeNotifier implements ThemeNotifier {
  ThemeMode _mode = ThemeMode.system;

  @override
  ThemeMode get themeMode => _mode;

  @override
  Future<void> setTheme(ThemeMode mode) async {
    if (_mode == mode) return;
    _mode = mode;
    notifyListeners();
  }
}

class _InMemoryPreferencesRepository implements IPreferencesRepository {
  final Map<String, UserPreferences> _cache = {};

  @override
  Future<void> deleteForUser(
    String userId,
    Future<void> Function() deleteRemoteData,
  ) async {
    _cache.remove(userId);
  }

  @override
  UserPreferences? getCached(String userId) => _cache[userId];

  @override
  Future<UserPreferences> load(String userId) async =>
      _cache[userId] ?? const UserPreferences();

  @override
  Future<void> save(String userId, UserPreferences preferences) async {
    _cache[userId] = preferences;
  }
}

class _PassThroughValidator<T> implements IValidator<T> {
  @override
  ValidationResult validate(T instance) => const ValidationResult([]);
}

class _InMemoryCollectionRepository implements ICollectionRepository {
  _InMemoryCollectionRepository(this._store);

  final _WidgetbookStore _store;

  @override
  Future<Collection> add(Collection entity) async {
    final created = entity.id.isEmpty
        ? entity.copyWith(id: 'col-${_store.collections.length + 1}')
        : entity;
    _store.collections.add(created);
    return created;
  }

  @override
  Future<void> addCollectionsInBatch(List<Collection> collections) async {
    _store.collections.addAll(collections);
  }

  @override
  Future<void> addProduct(String collectionId, String productId) async {
    await addProducts(collectionId, [productId]);
  }

  @override
  Future<void> addProducts(String collectionId, List<String> productIds) async {
    final idx = _store.collections.indexWhere((c) => c.id == collectionId);
    if (idx < 0) return;
    final current = _store.collections[idx];
    _store.collections[idx] = current.copyWith(
      productIds: {...current.productIds, ...productIds}.toList(),
    );
  }

  @override
  Future<void> delete(String id) async {
    _store.collections.removeWhere((c) => c.id == id);
  }

  @override
  Future<Collection?> get(String id) async {
    for (final c in _store.collections) {
      if (c.id == id) return c;
    }
    return null;
  }

  @override
  Future<List<Collection>> getCollections(
    String userId, {
    bool serverOnly = false,
  }) async {
    return _store.collections.where((c) => c.userId == userId).toList();
  }

  @override
  Future<({List<Product> products, bool authoritative})> getMemberProducts(
    String userId,
  ) async {
    final products = _store.products.where((p) => p.userId == userId).toList();
    return (products: products, authoritative: true);
  }

  @override
  Future<({Collection? collection, bool settled})> getSettled(String id) async {
    return (collection: await get(id), settled: true);
  }

  @override
  Future<bool> isProductMissingOrUnreadable(
    String id, {
    String? ownerId,
  }) async => !_store.products.any((p) => p.id == id);

  @override
  Future<void> moveProduct(
    String fromId,
    String toId,
    String productId, {
    void Function()? onRejected,
  }) async {
    await removeProduct(fromId, productId);
    await addProduct(toId, productId);
  }

  @override
  Future<void> pruneMissingProducts(
    String collectionId,
    Iterable<String> productIds,
  ) async {}

  @override
  Future<void> removeProduct(
    String collectionId,
    String productId, {
    void Function()? onRejected,
  }) async {
    await removeProducts(collectionId, [productId]);
  }

  @override
  Future<void> removeProducts(
    String collectionId,
    Iterable<String> productIds, {
    void Function()? onRejected,
  }) async {
    final idx = _store.collections.indexWhere((c) => c.id == collectionId);
    if (idx < 0) return;
    final removeSet = productIds.toSet();
    final current = _store.collections[idx];
    _store.collections[idx] = current.copyWith(
      productIds: current.productIds
          .where((id) => !removeSet.contains(id))
          .toList(),
    );
  }

  @override
  Future<void> removeTextItem(
    String collectionId,
    String itemId, {
    void Function()? onRejected,
  }) async {
    final idx = _store.collections.indexWhere((c) => c.id == collectionId);
    if (idx < 0) return;
    final current = _store.collections[idx];
    final next = Map<String, ShoppingTextItem>.of(current.textItems)
      ..remove(itemId);
    _store.collections[idx] = current.copyWith(textItems: next);
  }

  @override
  Future<void> setTextItems(
    String collectionId,
    Map<String, ShoppingTextItem> items, {
    void Function()? onRejected,
  }) async {
    final idx = _store.collections.indexWhere((c) => c.id == collectionId);
    if (idx < 0) return;
    final current = _store.collections[idx];
    _store.collections[idx] = current.copyWith(
      textItems: {...current.textItems, ...items},
    );
  }

  @override
  Future<void> stockTextItem(
    String listId,
    String itemId,
    String inventoryId,
    String productId, {
    void Function()? onRejected,
  }) async {
    await removeTextItem(listId, itemId);
    await addProduct(inventoryId, productId);
  }

  @override
  Future<void> update(Collection entity, {bool metadataOnly = false}) async {
    final idx = _store.collections.indexWhere((c) => c.id == entity.id);
    if (idx >= 0) {
      _store.collections[idx] = entity;
    }
  }
}

class _InMemoryProductRepository implements IProductRepository {
  _InMemoryProductRepository(this._store);

  final _WidgetbookStore _store;

  @override
  Future<Product> add(Product entity) async {
    final saved = entity.id.isEmpty
        ? entity.copyWith(id: 'prod-${_store.products.length + 1}')
        : entity;
    _store.products.add(saved);
    return saved;
  }

  @override
  Future<void> delete(String id) async {
    _store.products.removeWhere((p) => p.id == id);
  }

  @override
  Future<void> deleteCollection(
    Collection source, {
    String? destinationId,
  }) async {
    _store.collections.removeWhere((c) => c.id == source.id);
  }

  @override
  Future<Product?> get(String id) async {
    for (final p in _store.products) {
      if (p.id == id) return p;
    }
    return null;
  }

  @override
  Future<List<Product>> getGlobalProducts() async =>
      _store.products.where((p) => p.isGlobal).toList();

  @override
  Future<List<Product>> getPersonalProducts(String userId) async =>
      _store.products.where((p) => p.userId == userId && !p.isGlobal).toList();

  @override
  Future<List<Product>> getProducts(String userId) async =>
      _store.products.where((p) => p.userId == userId).toList();

  @override
  Future<void> revertImport(
    String userId,
    String importEventId,
    List<String> productIds, {
    void Function()? onRejected,
  }) async {
    _store.products.removeWhere((p) => productIds.contains(p.id));
  }

  @override
  Future<void> update(Product entity) async {
    final idx = _store.products.indexWhere((p) => p.id == entity.id);
    if (idx >= 0) {
      _store.products[idx] = entity;
    }
  }

  @override
  Future<void> updateStock(
    String userId,
    Product product,
    List<InventoryCommand> commands, {
    void Function()? onRejected,
  }) async {
    await update(product);
  }
}

class _InMemoryReceiptRepository implements IReceiptRepository {
  _InMemoryReceiptRepository(this._store);

  final _WidgetbookStore _store;

  @override
  Future<bool> create(String userId, ReceiptRecord record) async {
    if (await exists(userId, record.id)) return false;
    _store.receipts.add(record);
    return true;
  }

  @override
  Future<bool> exists(String userId, String receiptId) async =>
      _store.receipts.any((r) => r.id == receiptId);

  @override
  Future<List<ReceiptRecord>> list(String userId) async =>
      List.of(_store.receipts);

  @override
  Future<List<ReceiptRecord>> partsOf(String userId, String receiptId) async =>
      const [];
}

class _InMemoryWasteGenerator implements InsightGenerator<WasteInsight> {
  _InMemoryWasteGenerator(this._store);

  final _WidgetbookStore _store;

  @override
  Future<WasteInsight> generate(String userId) async =>
      _store.waste ?? const WasteInsight();
}

class _InMemoryCameraPreferenceService implements CameraPreferenceService {
  bool _enabled = true;

  @override
  Future<bool> isEnabled() async => _enabled;

  @override
  Future<void> setEnabled(bool enabled) async {
    _enabled = enabled;
  }
}

class _InMemoryCameraPermissionService implements CameraPermissionService {
  _InMemoryCameraPermissionService(this._preference);

  final CameraPreferenceService _preference;
  CameraAccessStatus _status = CameraAccessStatus.granted;

  @override
  Future<CameraAccessStatus> check() async =>
      await isEnabled() ? _status : CameraAccessStatus.disabledInSettings;

  @override
  Future<void> enable() => _preference.setEnabled(true);

  @override
  Future<bool> isEnabled() => _preference.isEnabled();

  @override
  Future<CameraAccessStatus?> persistedStatus() async => _status;

  @override
  Future<void> record(CameraAccessStatus status) async {
    _status = status;
  }

  @override
  Future<CameraAccessStatus> request() => check();

  @override
  Future<CameraAccessStatus> scanBlocker({bool ask = false}) async =>
      CameraAccessStatus.unsupported;
}

class _InMemoryCameraCapability extends CameraCapability {
  _InMemoryCameraCapability(super.preference, super.permission);

  @override
  Future<bool> hasCamera() async => false;

  @override
  Future<bool> canScanReceipts() async => true;

  @override
  Future<bool> hasTextScanner() async => false;
}

class _InMemoryDomainLifecycle implements DomainLifecycle {
  final Map<String, DomainMode> _modes = {};

  @override
  bool isActive(String domainId) => modeOf(domainId) == DomainMode.active;

  @override
  bool isDisabled(String domainId) => modeOf(domainId) == DomainMode.disabled;

  @override
  bool isPaused(String domainId) => modeOf(domainId) == DomainMode.paused;

  @override
  Future<void> load() async {}

  @override
  DomainMode modeOf(String domainId) => _modes[domainId] ?? DomainMode.active;

  @override
  void requireActive(String domainId) {
    final mode = modeOf(domainId);
    if (mode != DomainMode.active) {
      throw DomainPausedException(domainId: domainId, mode: mode);
    }
  }

  @override
  Future<void> setMode(String domainId, DomainMode mode) async {
    _modes[domainId] = mode;
  }
}

class _InMemoryOAuthService implements IOAuthService {
  @override
  Future<void> authorize(Provider provider) async {}

  @override
  void cancelAuthorization(Provider provider) {}

  @override
  Future<void> disconnect(Provider provider, {String? account}) async {}

  @override
  Future<void> clearLocalGrant(Provider provider, {String? account}) async {}

  @override
  Future<Map<String, dynamic>?> fetchUserProfile(Provider provider) async =>
      null;

  @override
  Future<Connection?> getConnection(Provider provider) async => null;

  @override
  String? get signedInAccount => KitchenFixtures.userId;

  @override
  Object? get signedInSession => 1;

  @override
  WebViewController get webViewController => throw UnimplementedError();
}
