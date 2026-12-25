import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the obsolete direct-client Rema files are gone', () {
    expect(
      File(
        'lib/features/third_party_integration/clients/rema_client.dart',
      ).existsSync(),
      isFalse,
    );
    expect(
      File(
        'lib/features/third_party_integration/clients/base_client.dart',
      ).existsSync(),
      isFalse,
    );
    expect(
      Directory(
        'lib/features/third_party_integration/models/rema',
      ).existsSync(),
      isFalse,
    );
  });

  test('no repository files reference REMA_API_SUB_KEY or RemaClient', () {
    const roots = [
      'lib',
      'test',
      'integration_test',
      'assets',
      'scripts',
      'specs',
    ];
    const selfPath =
        'test/features/third_party_integration/rema_client_removed_test.dart';
    final subKeyNeedle = ['REMA_API', 'SUB_KEY'].join('_');
    final clientNeedle = ['Rema', 'Client'].join();
    final baseClientNeedle = ['Base', 'Client'].join();
    final offending = <String>[];

    for (final root in roots) {
      final dir = Directory(root);
      if (!dir.existsSync()) continue;
      for (final entity in dir.listSync(recursive: true)) {
        if (entity is! File) continue;
        final normalized = entity.path.replaceAll('\\', '/');
        if (normalized == selfPath || normalized == 'assets/.env') continue;
        if (normalized.endsWith('.png') ||
            normalized.endsWith('.svg') ||
            normalized.endsWith('.jpg') ||
            normalized.endsWith('.webp')) {
          continue;
        }
        final content = entity.readAsStringSync();
        if (content.contains(subKeyNeedle) ||
            content.contains(clientNeedle) ||
            content.contains(baseClientNeedle)) {
          offending.add(normalized);
        }
      }
    }

    expect(offending, isEmpty);
  });
}
