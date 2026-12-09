import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../scripts/ci/select_tests.dart';

void main() {
  List<String> tests() => [
    for (final root in ['test', 'packages/core/test'])
      if (Directory(root).existsSync())
        for (final file in Directory(root).listSync(recursive: true))
          if (file is File && file.path.endsWith('_test.dart')) file.path,
  ];

  group('package resolution', () {
    test('maps the app package to lib and workspace packages to packages/', () {
      expect(resolveSpec('package:foodsavr/main.dart', 'test'), [
        'lib/main.dart',
      ]);
      expect(resolveSpec('package:core/core.dart', 'test'), [
        'packages/core/lib/core.dart',
      ]);
      expect(resolveSpec('package:foodsavr_deploy/src/x.dart', 'test'), [
        'packages/foodsavr_deploy/lib/src/x.dart',
      ]);
    });

    test('an external package maps to nothing, never to lib', () {
      expect(resolveSpec('package:http/http.dart', 'test'), isEmpty);
      expect(resolveSpec('package:flutter/material.dart', 'test'), isEmpty);
    });

    test('a relative import resolves against its directory', () {
      expect(resolveSpec('../contracts/ids.dart', 'test/contracts'), [
        'test/contracts/ids.dart',
      ]);
    });
  });

  group('fixture selection', () {
    final testFiles = tests();

    test('contract goldens select their contract suite', () {
      expect(
        fixtureTests({'test/contracts/goldens/stock_added.json'}, testFiles),
        containsAll(['test/contracts/stock_command_test.dart']),
      );
    });

    test('the domain registry selects its validating test', () {
      expect(
        fixtureTests({'specs/registries/domains.yaml'}, testFiles),
        containsAll([
          'test/scripts/domains_registry_test.dart',
          'test/constants/legal_docs_test.dart',
        ]),
      );
    });

    test('a schema selects the tests that validate schemas', () {
      expect(
        fixtureTests({'specs/schemas/domains-registry.schema.json'}, testFiles),
        containsAll(['test/scripts/domains_registry_test.dart']),
      );
    });

    test('a fixture selects the tests that mention it', () {
      expect(
        fixtureTests({'test/fixtures/receipt_ocr_page.json'}, testFiles),
        containsAll(['test/services/receipt_ocr_layout_test.dart']),
      );
    });

    test('an unrelated Dart file selects no fixture test', () {
      expect(fixtureTests({'lib/main.dart'}, testFiles), isEmpty);
    });
  });
}
