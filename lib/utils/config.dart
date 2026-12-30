import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class Config {
  /// Web builds cannot pass `--flavor`; use `--dart-define=FLAVOR=production`.
  static const String environment =
      appFlavor ??
      String.fromEnvironment('FLAVOR', defaultValue: 'development');

  static const webAccessCode = String.fromEnvironment('WEB_ACCESS_CODE');
  static const legalEnvironment = String.fromEnvironment('LEGAL_ENVIRONMENT');

  static bool get isDevelopment => environment == 'development';
  static bool get isProduction => environment == 'production';
  static bool get useEmulators => isDevelopment;

  /// The IP address for local development emulators.
  ///
  /// 💡 For Android emulators, this MUST be '10.0.2.2'.
  /// 💡 For physical Android devices, use your host's local IP (e.g., '192.168.x.x').
  /// 💡 For Web, 'localhost' or '127.0.0.1' is generally used.
  /// ⚠️ IMPORTANT: If you change this, you MUST also update the domain in:
  /// `android/app/src/main/res/xml/network_security_config.xml`
  static const String emulatorHost = String.fromEnvironment(
    'EMULATOR_HOST',
    defaultValue: kIsWeb ? 'localhost' : '192.168.0.253',
  );

  /// Local emulator ports. Deliberately off the Firebase defaults (Auth
  /// 9099, Firestore 8080, UI 4000) and off common dev ports, so a stray
  /// server on 8080 no longer blocks the emulators or the dev flow.
  ///
  /// `./foodsavr run emulators start` writes these into `firebase.json` and
  /// `test/constants/emulator_ports_test.dart` fails when the app, the CLI
  /// helper, and the CI action disagree.
  static const int emulatorAuthPort = int.fromEnvironment(
    'EMULATOR_AUTH_PORT',
    defaultValue: 4337,
  );
  static const int emulatorFirestorePort = int.fromEnvironment(
    'EMULATOR_FIRESTORE_PORT',
    defaultValue: 8737,
  );
  static const int emulatorUiPort = int.fromEnvironment(
    'EMULATOR_UI_PORT',
    defaultValue: 4077,
  );

  static const String testUserEmail = 'bob@example.com';
  static const String testUserPassword = 'password123';

  /// Pluggable error reporting adapter (`none`, `spark-firestore`,
  /// `crashlytics-web`, or `external`). Always disabled when [useEmulators].
  static const String errorReporter = String.fromEnvironment(
    'ERROR_REPORTER',
    defaultValue: 'none',
  );

  /// Optional HTTP endpoint for `ERROR_REPORTER=external` collectors.
  static const String errorCollectorEndpoint = String.fromEnvironment(
    'ERROR_COLLECTOR_ENDPOINT',
    defaultValue: '',
  );

  /// Optional HTTPS base URL for the chain-agnostic store-integration BFF.
  static const String integrationBffUrl = String.fromEnvironment(
    'INTEGRATION_BFF_URL',
    defaultValue: '',
  );
}
