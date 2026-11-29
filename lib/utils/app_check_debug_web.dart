import 'dart:js_interop';

@JS('FIREBASE_APPCHECK_DEBUG_TOKEN')
external set _firebaseAppCheckDebugToken(JSAny? value);

/// Sets the Firebase JS SDK's `FIREBASE_APPCHECK_DEBUG_TOKEN` global so App
/// Check uses [token] instead of a reCAPTCHA verdict. Must run before
/// `FirebaseAppCheck.instance.activate`.
void enableAppCheckDebugToken(String token) {
  _firebaseAppCheckDebugToken = token.toJS;
}
