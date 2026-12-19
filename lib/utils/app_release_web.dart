import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:web/web.dart' as web;

/// Returns the currently deployed web release revision, bypassing caches.
Future<String?> fetchServedReleaseRevision() async {
  final uri = Uri.base.resolve(
    '/release.json?check=${DateTime.now().millisecondsSinceEpoch}',
  );
  final response = await http
      .get(uri, headers: const {'Cache-Control': 'no-cache'})
      .timeout(const Duration(seconds: 5));
  if (response.statusCode != 200) return null;
  final data = jsonDecode(response.body);
  if (data is! Map<String, dynamic>) return null;
  final revision = data['revision'];
  return revision is String && revision.isNotEmpty ? revision : null;
}

/// Reloads the current web page to pick up a newly deployed build.
void reloadPage() {
  try {
    web.window.location.reload();
  } catch (_) {}
}
