import 'package:flutter/foundation.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';

import 'feature_module_registry.dart';

/// Whether Facebook sign-in and linking should be offered.
///
/// [moduleEnabled] is the ADR 0008 resolution of `facebookAuth` (production
/// defaults off; Remote Config can turn it on without a client release).
/// [credentialsConfigured] overrides the Android build check; null reads the
/// bundled environment.
bool facebookAuthOffered({
  required bool moduleEnabled,
  bool? credentialsConfigured,
}) =>
    moduleEnabled && (credentialsConfigured ?? facebookCredentialsConfigured());

/// The Android half of `facebookConfigured` in `android/app/build.gradle.kts`:
/// a numeric `FACEBOOK_APP_ID` and a non-empty `FACEBOOK_CLIENT_TOKEN`.
bool facebookAppCredentialsConfigured({String? appId, String? clientToken}) {
  final id = (appId ?? '').trim();
  final token = (clientToken ?? '').trim();
  return RegExp(r'^[0-9]+$').hasMatch(id) && token.isNotEmpty;
}

/// Web and non-Android builds are configured for this check. Production hides
/// them with the `facebookAuth` Remote Config default. An Android build whose
/// bundled env lacks the Meta credentials is unconfigured. Tests that never
/// load the env stay configured so existing Facebook flows still run.
bool facebookCredentialsConfigured() {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return true;
  if (!dotenv.isInitialized) return true;
  return facebookAppCredentialsConfigured(
    appId: dotenv.maybeGet('FACEBOOK_APP_ID'),
    clientToken: dotenv.maybeGet('FACEBOOK_CLIENT_TOKEN'),
  );
}

/// A registry that does not list [FeatureModuleIds.facebookAuth] leaves the
/// entry points available. The bundled catalog lists it and defaults it off
/// in production.
bool facebookModuleEnabled(FeatureModuleRegistry? modules) {
  if (modules == null) return true;
  final known = modules.modules.any(
    (module) => module.id == FeatureModuleIds.facebookAuth,
  );
  if (!known) return true;
  return modules.isEnabled(FeatureModuleIds.facebookAuth);
}
