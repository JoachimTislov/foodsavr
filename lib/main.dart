import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_web_plugins/url_strategy.dart';
import 'package:foodsavr/controllers/preferences_controller.dart';
import 'package:foodsavr/controllers/user_controller.dart';
import 'package:http/http.dart' as http;
import 'package:logger/logger.dart';
import 'package:openfoodfacts/openfoodfacts.dart';

import 'firebase_options.dart';
import 'firebase_options_prod.dart';
import 'interfaces/i_auth_service.dart';
import 'interfaces/i_error_reporter.dart';
import 'platform/lifecycle/app_tasks.dart';
import 'register_module.dart';
import 'app/router.dart';
import 'service_locator.dart';
import 'services/app_update_monitor.dart';
import 'services/feature_module_remote_config.dart';
import 'services/feature_module_resolver.dart';
import 'services/offline_sync.dart';
import 'services/web_access.dart';

import 'package:shared_preferences/shared_preferences.dart';

import 'utils/theme_notifier.dart';
import 'utils/app_scroll_behavior.dart';
import 'utils/app_theme.dart';
import 'utils/config.dart';
import 'utils/env_loader.dart';
import 'utils/app_check_settings.dart';
import 'utils/app_check_storage.dart';
import 'utils/app_locales.dart';
import 'utils/app_release.dart';
import 'utils/startup_loader.dart';
import 'widgets/common/app_update_banner.dart';
import 'widgets/common/app_zoom_wrapper.dart';

export 'register_module.dart' show deployEnvironment;

const dummyOptions = FirebaseOptions(
  apiKey: 'AIzaSyDummyKeyForDemoOnly',
  appId: '1:1234567890:web:dummyid123456',
  messagingSenderId: '',
  projectId: 'demo-project',
);

var initializedAppCheck = false;

/// Fixed App Check debug token for internal Android test APKs on the test
/// backend. It is only passed to debug builds outside production and never to
/// web or release builds.
const androidAppCheckDebugToken = String.fromEnvironment(
  'ANDROID_APP_CHECK_DEBUG_TOKEN',
);

/// Whether Firebase App Check should be activated for this startup.
///
/// On web, passing an empty site key to `ReCaptchaEnterpriseProvider` breaks
/// requests when App Check is unconfigured, so web activation is skipped
/// whenever `RECAPTCHA_ENTERPRISE_SITE_KEY` is blank.
@visibleForTesting
bool shouldActivateAppCheck({
  required bool useEmulators,
  required bool alreadyInitialized,
  required bool isWeb,
  required String recaptchaKey,
}) {
  if (useEmulators || alreadyInitialized) return false;
  if (isWeb && recaptchaKey.trim().isEmpty) return false;
  return true;
}

bool isProductionDeployment(String environment) => environment == 'production';

/// The Android App Check provider for this build.
///
/// Release builds always use Play Integrity. Debug builds in production keep
/// the SDK-generated debug token path without accepting a compiled-in token;
/// other debug builds can use a fixed token registered for the test project's
/// Android app so the test APK does not depend on per-install registration.
AndroidAppCheckProvider androidAppCheckProvider({
  required bool debugMode,
  required String deployEnvironment,
  required String debugToken,
}) {
  if (!debugMode) return const AndroidPlayIntegrityProvider();
  final token = isProductionDeployment(deployEnvironment)
      ? ''
      : debugToken.trim();
  return token.isEmpty
      ? const AndroidDebugProvider()
      : AndroidDebugProvider(debugToken: token);
}

typedef AppCheckActivator =
    Future<void> Function(WebProvider? web, AndroidAppCheckProvider android);

/// Activates App Check when the startup platform and configuration need it.
///
/// Returns whether activation was attempted; callers use that to set the
/// one-time startup guard and to log the missing web site key warning.
Future<bool> activateAppCheck({
  required bool useEmulators,
  required bool alreadyInitialized,
  required bool isWeb,
  required String recaptchaKey,
  required bool debugMode,
  required String deployEnvironment,
  required String debugToken,
  AppCheckActivator? activate,
}) async {
  if (!shouldActivateAppCheck(
    useEmulators: useEmulators,
    alreadyInitialized: alreadyInitialized,
    isWeb: isWeb,
    recaptchaKey: recaptchaKey,
  )) {
    return false;
  }
  final key = recaptchaKey.trim();
  final web = key.isEmpty ? null : ReCaptchaEnterpriseProvider(key);
  final android = androidAppCheckProvider(
    debugMode: debugMode,
    deployEnvironment: deployEnvironment,
    debugToken: debugToken,
  );
  if (activate != null) {
    await activate(web, android);
  } else {
    await FirebaseAppCheck.instance.activate(
      providerWeb: web,
      providerAndroid: android,
    );
  }
  return true;
}

/// Read/remove accessors of one browser storage area. Either may throw when
/// the browser blocks storage (reading `window.localStorage` itself raises a
/// SecurityError).
typedef AppCheckStorageAccess = ({
  String? Function(String key) read,
  void Function(String key) remove,
});

/// Migrates the persisted App Check settings in every [storages] area,
/// skipping an area whose accessors throw.
///
/// The seam lives here in main.dart, not in the `*_web.dart` implementation,
/// so the VM test runner can drive it: a browser that blocks storage degrades
/// to the same user-reachable state the mobile no-op stub allows instead of
/// aborting web startup.
void prepareAppCheckStorages(
  List<AppCheckStorageAccess> storages, {
  required String? enterpriseSiteKey,
}) {
  for (final storage in storages) {
    try {
      migrateAppCheckSettings(
        storage.read,
        storage.remove,
        enterpriseSiteKey: enterpriseSiteKey,
      );
    } catch (_) {
      // Blocked storage: skip this area and keep starting up.
    }
  }
}

/// Firebase options of [environment]: the production project's for
/// `production`, the tracked test project's otherwise. Production without
/// configured options throws rather than falling back to test.
FirebaseOptions firebaseOptionsFor(String environment) =>
    isProductionDeployment(environment)
    ? ProdFirebaseOptions.currentPlatform
    : DefaultFirebaseOptions.currentPlatform;

/// Waits until the Auth emulator at [uri] answers, retrying each failed or
/// timed-out request until [window] has elapsed (#515). Any HTTP response
/// counts as reachable. Throws with the last caught error when the window
/// runs out, so a slow emulator start is told apart from an offline one.
Future<void> ensureEmulatorReachable(
  Uri uri, {
  Future<http.Response> Function(Uri uri)? get,
  Duration attemptTimeout = const Duration(seconds: 2),
  Duration retryDelay = const Duration(milliseconds: 500),
  Duration window = const Duration(seconds: 20),
}) async {
  final request = get ?? http.get;
  final elapsed = Stopwatch()..start();
  var attempts = 0;
  Object? lastError;
  while (true) {
    attempts++;
    final remaining = window - elapsed.elapsed;
    try {
      await request(uri).timeout(
        remaining < attemptTimeout && remaining > Duration.zero
            ? remaining
            : attemptTimeout,
      );
      return;
    } catch (error) {
      lastError = error;
    }
    if (elapsed.elapsed + retryDelay >= window) break;
    await Future<void>.delayed(retryDelay);
  }
  throw Exception(
    'Firebase Emulators are not running! No response from $uri after '
    '$attempts attempt(s) in ${elapsed.elapsed.inMilliseconds} ms; last error: '
    '$lastError. Please run "make start-firebase-emulators" (see '
    'kill-firebase-emulators in Makefile for port details).',
  );
}

/// List of supported flavor names.
/// - `development`: default; typically uses local emulators and verbose logging.
/// - `production`: connects to the production backend.
const List<String> supportedFlavors = <String>['development', 'production'];

void main() async {
  try {
    await _startApp();
  } catch (_) {
    // A failed startup must not stay hidden behind the HTML loader (#659).
    dismissStartupLoader();
    rethrow;
  }
}

Future<void> _startApp() async {
  if (appFlavor == null && !kIsWeb) {
    throw Exception(
      'No app flavor provided. Please run the app using `make run-dev` or specify a flavor using `--flavor development`. See doc/implementation/gradle-flavor-troubleshooting.md for more info.',
    );
  }
  if (!supportedFlavors.contains(Config.environment)) {
    throw Exception(
      'Invalid app flavor: ${Config.environment}. Supported flavors: ${supportedFlavors.join(', ')}',
    );
  }
  WidgetsFlutterBinding.ensureInitialized();
  usePathUrlStrategy();
  const recaptchaKey = String.fromEnvironment('RECAPTCHA_ENTERPRISE_SITE_KEY');
  prepareAppCheckStorage(
    enterpriseSiteKey: Config.useEmulators ? null : recaptchaKey,
  );
  await loadEnv();

  OpenFoodAPIConfiguration.userAgent = UserAgent(
    name: 'FoodSavr',
    system: 'Flutter',
  );

  final serviceLocator = ServiceLocator();
  await serviceLocator.registerDependencies();

  final logger = getIt<Logger>();
  logger.i(
    'Running in ${Config.environment} mode (Emulators: ${Config.useEmulators})',
  );

  if (Config.useEmulators) {
    await ensureEmulatorReachable(
      Uri.parse('http://${Config.emulatorHost}:${Config.emulatorAuthPort}/'),
    );
  }

  // init Firebase app if not already initialized
  try {
    await Firebase.initializeApp(
      options: Config.useEmulators
          ? dummyOptions
          : firebaseOptionsFor(deployEnvironment),
    );
  } on FirebaseException catch (e) {
    final normalizedMessage = e.message?.toLowerCase() ?? '';
    final isAlreadyInitialized =
        e.code == 'duplicate-app' ||
        e.code == 'already-initialized' ||
        normalizedMessage.contains('already initialized');

    if (!isAlreadyInitialized) rethrow;

    logger.i('Firebase App Check already initialized, skipping...');
  } catch (_) {
    rethrow;
  }

  final errorReporter = getIt<IErrorReporter>();
  FlutterError.onError = (details) {
    FlutterError.presentError(details);
    unawaited(errorReporter.recordFlutterError(details));
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    unawaited(errorReporter.recordError(error, stack, fatal: true));
    return false;
  };

  if (Config.useEmulators) {
    await serviceLocator.setupDevelopment();
  }

  if (!Config.useEmulators && !initializedAppCheck) {
    if (await activateAppCheck(
      useEmulators: Config.useEmulators,
      alreadyInitialized: initializedAppCheck,
      isWeb: kIsWeb,
      recaptchaKey: recaptchaKey,
      debugMode: kDebugMode,
      deployEnvironment: deployEnvironment,
      debugToken: androidAppCheckDebugToken,
    )) {
      initializedAppCheck = true;
    } else if (kIsWeb && recaptchaKey.trim().isEmpty) {
      logger.w(
        'RECAPTCHA_ENTERPRISE_SITE_KEY is not set; skipping Web App Check activation.',
      );
    }
  }

  await EasyLocalization.ensureInitialized();

  // Start syncing the signed-in user's preferences from app start.
  getIt<PreferencesController>();
  // Apply cached module kill switches before first render, then refresh live.
  final moduleRemoteConfig = getIt<FeatureModuleRemoteConfig>();
  await moduleRemoteConfig.loadCached();
  unawaited(moduleRemoteConfig.start());
  // Run the registered startup plugins before the app is usable.
  await getIt<StartupTaskRunner>().runAll();
  // Look up barcodes that were scanned while offline once a connection returns.
  getIt<OfflineSync>().start();

  final webAccess =
      kIsWeb && !Config.useEmulators && Config.webAccessCode.isNotEmpty
      ? WebAccess(Config.webAccessCode, getIt<SharedPreferencesWithCache>())
      : null;

  final updateMonitor = AppUpdateMonitor(
    loadedRevision: appReleaseRevision,
    fetchServedRevision: fetchServedReleaseRevision,
    reload: reloadPage,
    logger: logger,
  );

  runApp(
    EasyLocalization(
      supportedLocales: supportedAppLocales,
      path: 'assets/translations',
      fallbackLocale: enLocale,
      // Applies only until the user picks a language; easy_localization
      // saves that choice and restores it on later launches.
      startLocale: startLocaleFor(PlatformDispatcher.instance.locale),
      useFallbackTranslations: true,
      child: MyApp(
        router: createAppRouter(
          getIt<IAuthService>(),
          getIt<UserController>(),
          webAccess: webAccess,
          featureModules: getIt<FeatureModuleResolver>(),
          startupLoader: getIt<StartupLoaderGate>(),
        ),
        updateMonitor: updateMonitor,
      ),
    ),
  );
  updateMonitor.start();
}

class MyApp extends StatelessWidget {
  final RouterConfig<Object> router;
  final AppUpdateMonitor? updateMonitor;

  const MyApp({super.key, required this.router, this.updateMonitor});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: getIt<ThemeNotifier>(),
      builder: (context, _) => MaterialApp.router(
        localizationsDelegates: context.localizationDelegates,
        supportedLocales: context.supportedLocales,
        locale: context.locale,
        title: 'LettMat',
        theme: AppTheme.lightTheme,
        darkTheme: AppTheme.darkTheme,
        themeMode: getIt<ThemeNotifier>().themeMode,
        scrollBehavior: const AppScrollBehavior(),
        builder: (context, child) => AppUpdateBanner(
          monitor: updateMonitor,
          child: AppZoomWrapper(child: child ?? const SizedBox.shrink()),
        ),
        routerConfig: router,
      ),
    );
  }
}
