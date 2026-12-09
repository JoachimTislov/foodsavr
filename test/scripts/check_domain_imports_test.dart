import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../scripts/ci/check_domain_imports.dart';

void main() {
  final config = parseDomains(
    File('specs/registries/domains.yaml').readAsStringSync(),
  );

  List<ImportViolation> violations(String file, List<String> imports) =>
      importViolations(file: file, imports: imports, config: config);

  List<String> reasons(String file, List<String> imports) => [
    for (final violation in violations(file, imports)) violation.reason,
  ];

  group('contracts are pure Dart', () {
    const file = 'lib/contracts/route_intent.dart';

    test('allows the Dart SDK, package:core and sibling contracts', () {
      expect(
        violations(file, ['dart:async', 'package:core/core.dart', 'ids.dart']),
        isEmpty,
      );
    });

    test('rejects Flutter, Firebase and every other lib folder', () {
      expect(
        reasons(file, [
          'package:flutter/material.dart',
          'package:cloud_firestore/cloud_firestore.dart',
          'package:firebase_auth/firebase_auth.dart',
          'package:foodsavr/models/product_model.dart',
          '../../lib/services/thing.dart',
        ]),
        hasLength(5),
      );
    });
  });

  group('layer rules', () {
    test('ui rejects domains, platform and app but allows contracts', () {
      expect(
        violations('lib/ui/theme.dart', ['../contracts/ids.dart']),
        isEmpty,
      );
      expect(
        reasons('lib/ui/theme.dart', [
          '../domains/inventory/api.dart',
          '../platform/bus.dart',
          '../app/router.dart',
        ]),
        hasLength(3),
      );
    });

    test('platform allows contracts, Flutter and Firebase but not domains, '
        'ui or app', () {
      expect(
        violations('lib/platform/bus.dart', [
          '../contracts/domain_event.dart',
          'package:flutter/foundation.dart',
          'package:cloud_firestore/cloud_firestore.dart',
        ]),
        isEmpty,
      );
      expect(
        reasons('lib/platform/bus.dart', [
          '../domains/history/api.dart',
          '../ui/theme.dart',
          '../app/router.dart',
        ]),
        hasLength(3),
      );
    });
  });

  group('domain rules', () {
    const shopping = 'lib/domains/shopping_lists/api.dart';

    test('allows the shared layers, its own files and a declared api', () {
      expect(
        violations(shopping, [
          '../../contracts/stock_command.dart',
          '../../ui/theme.dart',
          '../../platform/bus.dart',
          'src/impl.dart',
          '../inventory/api.dart',
          '../catalogue/api.dart',
        ]),
        isEmpty,
      );
    });

    test('rejects an undeclared domain and another domain src', () {
      expect(
        reasons(shopping, ['../history/api.dart']),
        contains(contains('does not declare a dependency')),
      );
      expect(
        reasons(shopping, ['../inventory/src/ledger.dart']),
        contains(contains('api.dart')),
      );
    });

    test('rejects the app shell, testing.dart and legacy lib code', () {
      expect(
        reasons(shopping, [
          '../../app/router.dart',
          '../inventory/testing.dart',
          '../../services/collection_service.dart',
        ]),
        hasLength(4),
      );
    });

    test('only intake may import package:core', () {
      expect(
        violations('lib/domains/intake/api.dart', ['package:core/core.dart']),
        isEmpty,
      );
      expect(
        reasons('lib/domains/inventory/api.dart', ['package:core/core.dart']),
        contains(contains('only intake')),
      );
    });
  });

  group('app composition shell', () {
    test('allows a domain api and routes, platform, ui and contracts', () {
      expect(
        violations('lib/app/router.dart', [
          '../domains/inventory/api.dart',
          '../domains/shopping_lists/routes.dart',
          '../platform/bus.dart',
          '../ui/theme.dart',
          '../contracts/route_intent.dart',
        ]),
        isEmpty,
      );
    });

    test('rejects any domain src or testing file', () {
      expect(
        reasons('lib/app/router.dart', [
          '../domains/inventory/src/ledger.dart',
          '../domains/inventory/testing.dart',
        ]),
        hasLength(2),
      );
    });
  });

  group('cycle gate', () {
    test('reports a cycle outside the conditional-import stubs', () {
      final graph = importGraph(
        ['lib/a.dart', 'lib/b.dart', 'lib/c.dart'],
        sources: {
          'lib/a.dart': "import 'b.dart';",
          'lib/b.dart': "import 'c.dart';",
          'lib/c.dart': "import 'a.dart';",
        },
      );

      expect(unexpectedCycles(graph), hasLength(1));
    });

    test('ignores the known conditional-import stub trios', () {
      const stub = 'lib/services/camera_permission_service';
      final graph = importGraph(
        ['$stub.dart', '${stub}_stub.dart', '${stub}_web.dart'],
        sources: {
          '$stub.dart':
              "import '${stub}_stub.dart' "
              "if (dart.library.io) '${stub}_web.dart';",
          '${stub}_stub.dart': "import '$stub.dart';",
          '${stub}_web.dart': "import '$stub.dart';",
        },
      );

      expect(unexpectedCycles(graph), isEmpty);
    });

    test('a clean graph has no cycles', () {
      final graph = importGraph(
        ['lib/a.dart', 'lib/b.dart'],
        sources: {'lib/a.dart': "import 'b.dart';", 'lib/b.dart': ''},
      );

      expect(unexpectedCycles(graph), isEmpty);
    });
  });

  group('import parsing and resolution', () {
    test('reads both branches of a conditional import', () {
      expect(
        importUris(
          "import 'a.dart' if (dart.library.io) 'b.dart';\n"
          "export 'c.dart';\n"
          "part 'd.g.dart';",
        ),
        ['a.dart', 'b.dart', 'c.dart', 'd.g.dart'],
      );
    });

    test('resolves package imports to their package and to lib', () {
      expect(
        resolveImport('lib/a.dart', 'package:core/core.dart'),
        'packages/core/lib/core.dart',
      );
      expect(
        resolveImport('lib/a.dart', 'package:foodsavr/x/y.dart'),
        'lib/x/y.dart',
      );
      expect(resolveImport('lib/a.dart', 'package:http/http.dart'), isNull);
      expect(resolveImport('lib/app/router.dart', '../x.dart'), 'lib/x.dart');
    });
  });
}
