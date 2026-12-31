import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../scripts/ci/run_tests.dart' as run_tests;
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

  group('generated files', () {
    test('are recognized by path', () {
      expect(isGenerated('lib/injection.config.dart'), true);
      expect(isGenerated('lib/models/product_model.g.dart'), true);
      expect(isGenerated('lib/models/product_model.freezed.dart'), true);
      expect(isGenerated('lib/models/product_model.dart'), false);
    });

    test('close a closure but never extend it by default', () {
      // The generated DI config imports every registered class; following
      // it would couple each of them to every DI-booting test.
      final closure = transitiveDeps('lib/injection.dart');
      expect(closure, contains('lib/injection.config.dart'));
      expect(closure, isNot(contains('lib/services/product_service.dart')));
    });

    test(
      'real-DI composition tests opt in to following injection.config.dart',
      () {
        const compositionTest =
            'test/features/third_party_integration/source_adapter_di_test.dart';
        expect(diCompositionTests, contains(compositionTest));
        if (File('lib/injection.config.dart').existsSync()) {
          final closure = transitiveDeps(compositionTest, followDiConfig: true);
          expect(
            closure,
            contains(
              'lib/features/third_party_integration/adapters/coop_adapter.dart',
            ),
          );
        }
      },
    );
  });

  group('integration_test selection', () {
    // #123/#124: the emulator suites must be selectable. Both scripts enumerate
    // integration_test/ as a test root, and any change under it selects the
    // whole directory (the consolidated all_tests.dart entrypoint is not a
    // _test.dart file, so the import closure alone would miss edits to it).
    test('both selection scripts enumerate integration_test as a root', () {
      expect(testRoots, contains('integration_test'));
      expect(run_tests.testRoots, contains('integration_test'));
    });

    test('the integration root yields its suites and entrypoint', () {
      final files = Directory(
        'integration_test',
      ).listSync(recursive: true).whereType<File>().map((f) => f.path).toList();
      expect(
        files.where((p) => p.endsWith('_test.dart')),
        containsAll([
          'integration_test/firestore_crud_test.dart',
          'integration_test/auth_test.dart',
          'integration_test/inventory_api_test.dart',
        ]),
      );
      expect(files, contains('integration_test/all_tests.dart'));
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

    test('translation JSON selects the Widgetbook suite', () {
      expect(
        fixtureTests({'assets/translations/nb.json'}, testFiles),
        containsAll([
          'test/widgetbook/widgetbook_smoke_test.dart',
          'test/widgetbook/catalog_coverage_test.dart',
        ]),
      );
    });

    test('WIDGETS.md selects the catalog inventory test', () {
      expect(
        fixtureTests({'design/WIDGETS.md'}, testFiles),
        contains('test/widgetbook/catalog_coverage_test.dart'),
      );
    });
  });

  group('version-only pubspec hunks (#1167)', () {
    test('a diff that only rewrites the version line is version-only', () {
      const diff = '''
--- a/pubspec.yaml
+++ b/pubspec.yaml
@@ -8 +8 @@
-version: 1.4.7+12
+version: 1.4.8+13
''';
      expect(isVersionOnlyPubspecDiff(diff), isTrue);
    });

    test('a dependency change is not version-only', () {
      const diff = '''
--- a/pubspec.yaml
+++ b/pubspec.yaml
@@ -8 +8 @@
-version: 1.4.7+12
+version: 1.4.8+13
@@ -20 +20 @@
-  http: ^1.1.0
+  http: ^1.2.0
''';
      expect(isVersionOnlyPubspecDiff(diff), isFalse);
    });

    test('an empty diff or a rename header only is not version-only', () {
      expect(isVersionOnlyPubspecDiff(''), isFalse);
      expect(
        isVersionOnlyPubspecDiff('--- a/pubspec.yaml\n+++ b/pubspec.yaml\n'),
        isFalse,
      );
    });
  });
}
