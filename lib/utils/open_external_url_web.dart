import 'package:foodsavr/contracts/loyalty_code.dart';
import 'package:web/web.dart' as web;

/// Opens [uri] in a new browsing context so the user can submit there
/// themselves. Refuses non-`https` URIs and returns false when the browser
/// opens no context, for example under a popup blocker, so the caller's
/// failure path runs.
Future<bool> openExternalUrl(Uri uri) async {
  if (!isSafeExternalHttpsUri(uri)) {
    return false;
  }
  return web.window.open(uri.toString(), '_blank') != null;
}
