export 'app_check_debug_stub.dart'
    if (dart.library.js_interop) 'app_check_debug_web.dart';

/// App Check debug token for automated runs (Playwright/CI) against the test
/// project. Empty unless the build passes `--dart-define=APP_CHECK_DEBUG_TOKEN`.
const appCheckDebugToken = String.fromEnvironment('APP_CHECK_DEBUG_TOKEN');

/// Deploy environments allowed to use a debug token. Production never is.
const _debugTokenEnvironments = {'test', 'development'};

/// The debug token to register with App Check, or null when debug mode must
/// stay off (no token, or a deploy environment outside [_debugTokenEnvironments]).
String? appCheckDebugTokenFor({
  required String deployEnvironment,
  required String token,
}) {
  if (token.isEmpty || !_debugTokenEnvironments.contains(deployEnvironment)) {
    return null;
  }
  return token;
}
