import 'package:web/web.dart' as web;

/// Opens [uri] in a new browsing context so the user can submit there
/// themselves.
Future<bool> openExternalUrl(Uri uri) async {
  web.window.open(uri.toString(), '_blank');
  return true;
}
