export 'app_release_stub.dart'
    if (dart.library.js_interop) 'app_release_web.dart';

/// Revision compiled into hosted web builds; empty outside hosted builds.
const appReleaseRevision = String.fromEnvironment('APP_RELEASE');
