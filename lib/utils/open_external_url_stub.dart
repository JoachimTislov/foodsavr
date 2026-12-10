import 'package:flutter/services.dart';

/// Copies [uri] to the clipboard when the platform cannot open a browser.
Future<bool> openExternalUrl(Uri uri) async {
  await Clipboard.setData(ClipboardData(text: uri.toString()));
  return false;
}
