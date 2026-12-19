import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:web/web.dart' as web;

/// Returns the currently deployed web release revision, bypassing caches.
Future<String?> fetchServedReleaseRevision() async {
  // The document base honors <base href>, so a build served from a sub-path
  // (BASE_HREF=/app/) finds its own release.json. Uri.base is location.href,
  // which a path-strategy deep link would resolve against the wrong directory.
  final base = Uri.parse(web.document.baseURI);
  final uri = base.resolve(
    'release.json?check=${DateTime.now().millisecondsSinceEpoch}',
  );
  final response = await http
      .get(uri, headers: const {'Cache-Control': 'no-cache'})
      .timeout(const Duration(seconds: 5));
  if (response.statusCode != 200) return null;
  try {
    final data = jsonDecode(response.body);
    if (data is! Map<String, dynamic>) return null;
    final revision = data['revision'];
    return revision is String && revision.isNotEmpty ? revision : null;
  } on FormatException {
    // Hosting rewrites a missing release.json to index.html with HTTP 200, so
    // the status guard never fires; a non-JSON body means no release metadata.
    return null;
  }
}

/// Reloads the current web page to pick up a newly deployed build.
///
/// A Flutter release bundle is one compiled module and cannot be swapped in
/// place, so new code only runs after a full page load. The page decides how:
/// it asks the waiting service worker to take over and reloads once it does,
/// which keeps the running bundle and the cached assets on the same version.
/// Without a waiting worker it reloads immediately.
void reloadPage() {
  try {
    web.window.dispatchEvent(web.Event('foodsavr-apply-update'));
  } catch (_) {
    try {
      web.window.location.reload();
    } catch (_) {}
  }
}
