import 'package:clock/clock.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_remote_config/firebase_remote_config.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_facebook_auth/flutter_facebook_auth.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:foodsavr/constants/preferences_config.dart';
import 'package:foodsavr/controllers/pwa_install_controller.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/source_adapter.dart';
import 'package:foodsavr/features/third_party_integration/services/source_adapter_registry.dart';
import 'package:foodsavr/injection.dart';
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

  /// The Remote Config kill switches of the catalog's modules; emulator runs
  /// have no Remote Config and keep the bundled defaults.
  @lazySingleton
  FeatureModuleRemoteConfig get featureModuleRemoteConfig =>
      FeatureModuleRemoteConfig(
        Config.useEmulators ? null : FirebaseRemoteConfig.instance,
        getIt<FeatureModuleRegistry>().remoteConfigDefaults(
          production: deployEnvironment == 'production',
        ),
        getIt<Logger>(),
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
}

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
