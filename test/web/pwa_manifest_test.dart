import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('web/manifest.json defines a valid PWA shortcut to ./cards', () {
    final manifestJson =
        jsonDecode(File('web/manifest.json').readAsStringSync())
            as Map<String, dynamic>;
    final shortcuts = manifestJson['shortcuts'] as List<dynamic>?;
    expect(shortcuts, isNotNull);
    expect(shortcuts, isNotEmpty);

    final cardsShortcut = shortcuts!.cast<Map<String, dynamic>>().firstWhere(
      (entry) => entry['url'] == './cards',
    );
    expect(
      cardsShortcut['name'],
      isA<String>().having((s) => s.isNotEmpty, 'non-empty', isTrue),
    );
    expect(
      cardsShortcut['short_name'],
      isA<String>().having((s) => s.isNotEmpty, 'non-empty', isTrue),
    );
    expect(
      cardsShortcut['icons'],
      isA<List<dynamic>>().having((l) => l.isNotEmpty, 'icons', isTrue),
    );
  });
}
