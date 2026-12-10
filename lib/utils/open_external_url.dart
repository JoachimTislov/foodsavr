import 'open_external_url_stub.dart'
    if (dart.library.js_interop) 'open_external_url_web.dart'
    as impl;

/// Opens [uri] in a new browsing context when the platform can; otherwise
/// copies it to the clipboard. Returns true when a browsing context opened.
Future<bool> openExternalUrl(Uri uri) => impl.openExternalUrl(uri);
