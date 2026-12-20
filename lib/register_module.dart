import 'package:clock/clock.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_remote_config/firebase_remote_config.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_facebook_auth/flutter_facebook_auth.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:foodsavr/constants/preferences_config.dart';
import 'package:foodsavr/contracts/portability.dart';
import 'package:foodsavr/controllers/pwa_install_controller.dart';
import 'package:foodsavr/domains/intake/api.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/source_adapter.dart';
import 'package:foodsavr/features/third_party_integration/services/intake_source_bridge.dart';
import 'package:foodsavr/features/third_party_integration/services/source_adapter_registry.dart';
import 'package:foodsavr/injection.dart';
import 'package:foodsavr/platform/events/domain_event_bus.dart';
import 'package:foodsavr/platform/lifecycle/app_tasks.dart';
import 'package:foodsavr/platform/portability/account_erasure_runner.dart';
import 'package:foodsavr/platform/portability/data_export_runner.dart';
import 'package:foodsavr/platform/storage/local_key_value_store.dart';
import 'package:foodsavr/services/app_mode_catalog.dart';
import 'package:foodsavr/services/barcode_lookup_queue.dart';
import 'package:foodsavr/services/feature_module_registry.dart';
import 'package:foodsavr/services/feature_module_remote_config.dart';
import 'package:foodsavr/services/web_access.dart';
import 'package:foodsavr/utils/config.dart';
import 'package:foodsavr/utils/theme_notifier.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:http/http.dart' as http;
import 'package:injectable/injectable.dart';
import 'package:logger/logger.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Deployment environment (deploy/instance.yaml) whose Firebase project the
/// build talks to; set by scripts/web/deploy_web.py. Local runs default to
/// the test project.
const deployEnvironment = String.fromEnvironment(
  'DEPLOY_ENVIRONMENT',
  defaultValue: 'test',
);

@module
abstract class RegisterModule {
  /// The time source for services, so tests can pin "now".
  @lazySingleton
  Clock get clock => const Clock();

  @lazySingleton
  FacebookAuth get facebookAuth => FacebookAuth.instance;

  @lazySingleton
  FirebaseAuth get firebaseAuth => FirebaseAuth.instance;

  /// Firestore with its local cache on every platform, so reads work and
  /// writes queue while offline. Android and iOS enable persistence by
  /// default; web needs it set, with multi-tab sync so several open tabs
  /// share one cache.
  @lazySingleton
  FirebaseFirestore get firebaseFirestore =>
      withOfflinePersistence(FirebaseFirestore.instance, isWeb: kIsWeb);

  @lazySingleton
  GoogleSignIn get googleSignIn => GoogleSignIn.instance;

  @lazySingleton
  FlutterSecureStorage get flutterSecureStorage => const FlutterSecureStorage();

  @lazySingleton
  http.Client get httpClient => http.Client();

  @singleton
  Logger get logger => Logger(level: kReleaseMode ? Level.warning : Level.all);

  @preResolve
  @singleton
  Future<SharedPreferencesWithCache> get prefs =>
      SharedPreferencesWithCache.create(
        cacheOptions: SharedPreferencesWithCacheOptions(
          allowList: {
            ThemeNotifier.kThemeModeKey,
            PwaInstallController.kDismissedKey,
            PreferencesConfig.cacheKey,
            WebAccess.preferenceKey,
            BarcodeLookupQueue.preferenceKey,
          },
        ),
      );

  /// The feature-module catalog bundled with the app (ADR 0008), before the
  /// remote and user steps; entry points ask `FeatureModuleResolver`.
  @preResolve
  @singleton
  Future<FeatureModuleRegistry> get featureModules async =>
      FeatureModuleRegistry.parse(
        await rootBundle.loadString(featureModuleCatalogAsset),
      );

  /// The app-mode catalog bundled with the app (#952): presentation modes for
  /// the Settings > Functionality picker. Modes select UI visibility only and
  /// never gate module APIs (ADR 0008).
  @preResolve
  @singleton
  Future<AppModeCatalog> get appModes async => AppModeCatalog.parse(
    await rootBundle.loadString(appModeCatalogAsset),
  );

  /// The Remote Config kill switches of the catalog's modules; emulator runs
  /// have no Remote Config and keep the bundled defaults. Bundled defaults
  /// follow the channel: a local dev run (emulators) treats every module as
  /// non-production (so `productionDefault: false` modules like
  /// `sharedCatalog` stay on for developers), while any deployed channel —
  /// test or production — applies the production defaults (#863 follow-up).
  @lazySingleton
  FeatureModuleRemoteConfig get featureModuleRemoteConfig =>
      FeatureModuleRemoteConfig(
        Config.useEmulators ? null : FirebaseRemoteConfig.instance,
        getIt<FeatureModuleRegistry>().remoteConfigDefaults(
          production: !Config.useEmulators,
        ),
        getIt<Logger>(),
        production: deployEnvironment == 'production',
      );

  @Named('supportsPersistence')
  bool get supportsPersistence => kIsWeb;

  @Named('isWeb')
  bool get isWeb => kIsWeb;

  @singleton
  ThemeNotifier get themeNotifier =>
      ThemeNotifier(getIt<SharedPreferencesWithCache>());

  @singleton
  PwaInstallController get pwaInstallController =>
      PwaInstallController(prefs: getIt<SharedPreferencesWithCache>());

  /// Every adapter registered as a [SourceAdapter], each under its own name
  /// (`@named @LazySingleton(as: SourceAdapter)`), so a source plugs in by
  /// its registration alone.
  @lazySingleton
  SourceAdapterRegistry get sourceAdapters =>
      SourceAdapterRegistry.alphabetical(getIt.getAll<SourceAdapter>());

  /// Every registered [SourceAdapter], bridged into the intake domain's
  /// neutral [ExternalSourceRegistry] (ADR 0013, S5): a source plugs in by
  /// its adapter registration alone; no provider is hardcoded here.
  @lazySingleton
  ExternalSourceRegistry get externalSources => ExternalSourceRegistry([
    for (final adapter in getIt<SourceAdapterRegistry>().adapters)
      SourceAdapterBridge(adapter),
  ]);

  /// The awaitable, fail-soft bus domains publish events to (D11, ADR 0013).
  /// Every registered [DomainEventSubscriber] is notified, then any handler
  /// subscribed at runtime.
  @lazySingleton
  DomainEventBus get domainEventBus => InMemoryDomainEventBus(
    subscribers: _registeredPlugins<DomainEventSubscriber>(),
    logger: getIt<Logger>(),
  );

  /// One prefix-scoped local store (D10, ADR 0013), so domains and the
  /// erasure runner work with dynamic keys without a static allow-list.
  @lazySingleton
  LocalKeyValueStore get localKeyValueStore =>
      SharedPreferencesLocalKeyValueStore(SharedPreferencesAsync());

  /// Erases a personal account completely (D7 / B1, ADR 0013): every
  /// registered [ErasureHandler], the legacy raw events and account
  /// documents, and the owner-scoped local store. The handlers and the
  /// Firestore handle resolve lazily, so building the runner — and with it
  /// every Firebase-free test that resolves the graph — never opens
  /// Firestore or instantiates the domain plugins; that happens only once
  /// erasure actually runs.
  @lazySingleton
  AccountErasureRunner get accountErasureRunner => AccountErasureRunner(
    handlers: () => _registeredPlugins<ErasureHandler>(),
    firestore: () => getIt<FirebaseFirestore>(),
    localStore: getIt<LocalKeyValueStore>(),
    logger: getIt<Logger>(),
  );

  /// Builds an owner's export from every registered [ExportContributor]
  /// (D7 / B1, ADR 0013). The contributors resolve lazily, like the erasure
  /// runner's handlers.
  @lazySingleton
  DataExportRunner get dataExportRunner => DataExportRunner(
    contributors: () => _registeredPlugins<ExportContributor>(),
    clock: getIt<Clock>(),
  );

  /// Every registered [StartupTask], in deterministic (priority, id) order.
  @lazySingleton
  StartupTaskRunner get startupTaskRunner =>
      StartupTaskRunner(_registeredPlugins<StartupTask>(), getIt<Logger>());

  /// Every registered [OfflineSyncTask], replayed by `OfflineSync`.
  @lazySingleton
  OfflineSyncRunner get offlineSyncRunner =>
      OfflineSyncRunner(_registeredPlugins<OfflineSyncTask>(), getIt<Logger>());
}

/// Resolves every singleton or lazy singleton registered explicitly as [T],
/// returning an empty list when no plugin of that type is registered yet.
///
/// Unlike `getIt.getAll<T>()`, which throws a [StateError] when zero
/// registrations exist, `findAll` handles optional plugin registries cleanly.
List<T> _registeredPlugins<T extends Object>() => getIt.findAll<T>(
  includeSubtypes: false,
  includeMatchedByInstance: false,
  instantiateLazySingletons: true,
);

/// Firestore settings with offline persistence enabled.
Settings firestoreSettings({required bool isWeb}) => Settings(
  persistenceEnabled: true,
  webPersistentTabManager: isWeb
      ? const WebPersistentMultipleTabManager()
      : null,
);

/// Applies [firestoreSettings] to [firestore]. Settings can only be set before
/// first use; a web hot restart reuses the started instance, which keeps the
/// settings it was started with.
FirebaseFirestore withOfflinePersistence(
  FirebaseFirestore firestore, {
  required bool isWeb,
}) {
  try {
    firestore.settings = firestoreSettings(isWeb: isWeb);
  } catch (e) {
    getIt<Logger>().w('Firestore settings already applied: ${e.runtimeType}');
  }
  return firestore;
}
