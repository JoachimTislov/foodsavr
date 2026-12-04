import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/routes/routes.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/feature_module_registry.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';

import '../../scripts/ci/check_shape_sync.dart';

class _Context extends Mock implements BuildContext {}

class _State extends Mock implements GoRouterState {}

/// A catalog of kill-switchable built modules, one per `id: dependencies`.
String _catalog(Map<String, List<String>> modules) => [
  'modules:',
  for (final MapEntry(key: id, value: dependencies) in modules.entries) ...[
    '  - id: $id',
    '    dependencies: [${dependencies.join(', ')}]',
    '    costClass: onDevice',
    '    entitlement: standard',
    '    userHideable: true',
    '    trialable: false',
    '    remoteConfigKey: module_$id',
    '    status: built',
  ],
].join('\n');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final catalog = File(featureModuleCatalogAsset).readAsStringSync();
  final schema = File(featureRegistrySchema).readAsStringSync();

  test('the bundled catalog is the spec registry', () async {
    expect(await rootBundle.loadString(featureModuleCatalogAsset), catalog);
  });

  test('the bundled catalog validates against its schema', () {
    expect(featureCatalogErrors(catalog, schema), isEmpty);
  });

  test('a catalog that breaks the schema is reported', () {
    final broken = catalog.replaceFirst('costClass: onDevice', 'costClass: x');

    expect(featureCatalogErrors(broken, schema), isNotEmpty);
  });

  test('a built module needs an existing code anchor', () {
    final unanchored = catalog.replaceFirst(
      RegExp(r'anchor: \S+'),
      'anchor: lib/missing.dart',
    );

    expect(
      featureCatalogErrors(unanchored, schema),
      contains(contains('lib/missing.dart')),
    );
  });

  test('the wired modules are built and enabled', () {
    final registry = FeatureModuleRegistry.parse(catalog);

    for (final id in FeatureModuleIds.wired) {
      expect(registry.module(id).isBuilt, isTrue, reason: id);
      expect(registry.isEnabled(id), isTrue, reason: id);
    }
  });

  for (final (name, modules) in [
    (
      'an unknown dependency',
      {
        'a': ['missing'],
      },
    ),
    (
      'a dependency cycle',
      {
        'a': ['b'],
        'b': ['c'],
        'c': ['a'],
      },
    ),
  ]) {
    test('$name is rejected', () {
      expect(
        () => FeatureModuleRegistry.parse(_catalog(modules)),
        throwsFormatException,
      );
    });
  }

  test('duplicate module ids and Remote Config keys are rejected', () {
    final one = _catalog({'a': []});
    final sameId = '$one\n${one.substring(one.indexOf('\n') + 1)}';
    final sameKey = _catalog({
      'a': [],
      'b': [],
    }).replaceFirst('module_b', 'module_a');

    for (final yaml in [sameId, sameKey]) {
      expect(() => FeatureModuleRegistry.parse(yaml), throwsFormatException);
    }
  });

  test('disabling a module disables only it and its dependents', () {
    final registry = FeatureModuleRegistry.parse(
      _catalog({
        'a': [],
        'b': ['a'],
        'c': ['b'],
        'd': ['a'],
      }),
      remoteEnabled: (key) => key != 'module_b',
    );

    expect(
      {for (final id in 'abcd'.split('')) id: registry.isEnabled(id)},
      {'a': true, 'b': false, 'c': false, 'd': true},
    );
  });

  test('the remote step never disables export, delete or inventory', () {
    final asked = <String>[];
    final registry = FeatureModuleRegistry.parse(
      catalog,
      remoteEnabled: (key) {
        asked.add(key);
        return false;
      },
    );

    for (final id in ['dataPortability', 'inventory']) {
      expect(registry.module(id).remoteConfigKey, isNull, reason: id);
    }
    // spec-ahead: the build does not support it, so the skipped remote step
    // does not leave it enabled.
    expect(registry.isEnabled('dataPortability'), isFalse);
    expect(registry.isEnabled('inventory'), isTrue);
    expect(asked, isEmpty);
  });

  test('the barcode scan route redirects while the module is off', () async {
    addTearDown(getIt.reset);
    String? redirect() =>
        const BarcodeScanRoute().redirect(_Context(), _State());

    expect(redirect(), isNull);

    getIt.registerSingleton(FeatureModuleRegistry.parse(catalog));
    expect(redirect(), isNull);

    await getIt.reset();
    getIt.registerSingleton(
      FeatureModuleRegistry.parse(
        catalog,
        remoteEnabled: (key) => key != 'module_barcode_scan',
      ),
    );
    expect(redirect(), '/dashboard');
  });

  test('an unknown module id is an error', () {
    expect(
      () => FeatureModuleRegistry.parse(catalog).isEnabled('missing'),
      throwsArgumentError,
    );
  });
}
