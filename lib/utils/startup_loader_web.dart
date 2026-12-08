import 'dart:js_interop';

@JS('window.lettmatDismissStartupLoader')
external JSFunction? get _dismissStartupLoader;

/// Fades out and removes the pre-boot HTML startup loader; called by
/// `StartupLoaderGate` once the app has fully loaded.
void dismissStartupLoader() {
  try {
    _dismissStartupLoader?.callAsFunction();
  } catch (_) {}
}
