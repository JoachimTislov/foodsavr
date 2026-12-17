import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/app/routes.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/feature_module_registry.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';

import '../../scripts/ci/check_shape_sync.dart';
import '../helpers/feature_modules.dart';
import '../helpers/in_memory_preferences_repository.dart';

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

  test('the remote step never disables inventoryData, export, or delete', () {
    final asked = <String>[];
    final registry = FeatureModuleRegistry.parse(
      catalog,
      remoteEnabled: (key) {
        asked.add(key);
        return false;
      },
    );

    for (final id in ['inventoryData', 'dataPortability']) {
      expect(registry.module(id).killSwitchable, isFalse, reason: id);
      expect(registry.module(id).remoteConfigKey, isNull, reason: id);
    }
    // Built and not kill-switchable: still enabled with every remote
    // switch off. dataPortability stays spec-ahead, so the build step
    // keeps it off until it ships.
    expect(registry.isEnabled('inventoryData'), isTrue);
    expect(registry.isEnabled('dataPortability'), isFalse);
    expect(asked, isEmpty);
  });

  test('inventory may be switched off remotely; inventoryData never', () {
    final registry = FeatureModuleRegistry.parse(catalog);

    final inventory = registry.module(FeatureModuleIds.inventory);
    expect(inventory.killSwitchable, isTrue);
    expect(inventory.remoteConfigKey, 'module_inventory');
    expect(inventory.dependencies, [FeatureModuleIds.inventoryData]);
    expect(
      registry.module(FeatureModuleIds.inventoryData).dependencies,
      isEmpty,
    );
  });

  test(
    'switching module_inventory off disables it and its dependents only',
    () {
      final registry = FeatureModuleRegistry.parse(
        catalog,
        remoteEnabled: (key) => key != 'module_inventory',
      );

      expect(registry.isEnabled(FeatureModuleIds.inventory), isFalse);
      // The dependents follow the switched-off module.
      expect(registry.isEnabled(FeatureModuleIds.barcodeScan), isFalse);
      expect(registry.isEnabled(FeatureModuleIds.receiptScan), isFalse);
      expect(registry.isEnabled(FeatureModuleIds.expiryTracking), isFalse);
      // Access to one's own data and to export and delete stay on.
      expect(registry.isEnabled(FeatureModuleIds.inventoryData), isTrue);
      expect(registry.module('dataPortability').killSwitchable, isFalse);
    },
  );

  test('the barcode scan route redirects while the module is off', () async {
    addTearDown(getIt.reset);
    String? redirect() => barcodeScanRedirect(_Context(), _State());

    expect(redirect(), isNull);

    final preferences = signedInPreferences(InMemoryPreferencesRepository());
    addTearDown(preferences.dispose);
    final enabledResolver = bundledResolver(preferences);
    addTearDown(enabledResolver.dispose);
    getIt.registerSingleton(enabledResolver);
    expect(redirect(), isNull);

    await getIt.reset();
    final disabledResolver = bundledResolver(
      preferences,
      off: {'module_barcode_scan'},
    );
    addTearDown(disabledResolver.dispose);
    getIt.registerSingleton(disabledResolver);
    expect(redirect(), '/dashboard');
  });

  test(
    'the shared-catalog registry route redirects while the module is off',
    () async {
      addTearDown(getIt.reset);
      String? redirect() => sharedCatalogRegistryRedirect(_Context(), _State());

      expect(redirect(), isNull);

      final preferences = signedInPreferences(InMemoryPreferencesRepository());
      addTearDown(preferences.dispose);
      final enabledResolver = bundledResolver(preferences);
      addTearDown(enabledResolver.dispose);
      getIt.registerSingleton(enabledResolver);
      expect(redirect(), isNull);
      expect(enabledResolver.isEnabled(FeatureModuleIds.sharedCatalog), isTrue);

      await getIt.reset();
      final disabledResolver = bundledResolver(
        preferences,
        off: {'module_shared_catalog'},
      );
      addTearDown(disabledResolver.dispose);
      getIt.registerSingleton(disabledResolver);
      expect(redirect(), '/dashboard');
      expect(
        disabledResolver.isEnabled(FeatureModuleIds.sharedCatalog),
        isFalse,
      );
    },
  );

  group('resolution order (ADR 0008)', () {
    FeatureModule module(
      String id, {
      List<String> dependencies = const [],
      String entitlement = 'standard',
      bool userHideable = true,
      bool killSwitchable = true,
      String status = 'built',
    }) => FeatureModule(
      id: id,
      dependencies: dependencies,
      costClass: 'onDevice',
      entitlement: entitlement,
      userHideable: userHideable,
      trialable: false,
      killSwitchable: killSwitchable,
      remoteConfigKey: killSwitchable ? 'module_$id' : null,
      status: status,
    );

    Map<String, bool> resolve(
      List<FeatureModule> modules, {
      Set<String> off = const {},
      Set<String> hidden = const {},
    }) {
      final registry = FeatureModuleRegistry(
        modules,
        remoteEnabled: (key) => !off.contains(key),
        hidden: hidden,
      );
      return {for (final m in modules) m.id: registry.isEnabled(m.id)};
    }

    test('1. a module the build does not support is off, with dependents', () {
      expect(
        resolve([
          module('a', status: 'spec-ahead'),
          module('b', dependencies: ['a']),
          module('c', dependencies: ['b']),
          module('d'),
        ]),
        {'a': false, 'b': false, 'c': false, 'd': true},
      );
    });

    test('2. a module switched off remotely is off, with dependents', () {
      expect(
        resolve(
          [
            module('a'),
            module('b', dependencies: ['a']),
            module('c', dependencies: ['b']),
            module('d'),
          ],
          off: {'module_a'},
        ),
        {'a': false, 'b': false, 'c': false, 'd': true},
      );
    });

    test('2b. a non-kill-switchable built module skips the remote step', () {
      var remoteCalls = 0;
      final registry = FeatureModuleRegistry(
        [module('dataPortability', killSwitchable: false, userHideable: false)],
        remoteEnabled: (_) {
          remoteCalls++;
          return false;
        },
      );

      expect(registry.isEnabled('dataPortability'), isTrue);
      expect(remoteCalls, 0);
    });

    test('3. the free plan leaves paid modules off, with dependents', () {
      expect(
        resolve([
          module('a', entitlement: 'automation'),
          module('b', dependencies: ['a']),
          module('c', entitlement: 'cloud'),
          module('d'),
        ]),
        {'a': false, 'b': false, 'c': false, 'd': true},
      );
    });

    test('4. a hidden module is off, with dependents', () {
      expect(
        resolve(
          [
            module('a'),
            module('b', dependencies: ['a']),
            module('c', dependencies: ['b']),
            module('d'),
          ],
          hidden: {'a'},
        ),
        {'a': false, 'b': false, 'c': false, 'd': true},
      );
    });

    test('checks build, remote, then plan in order (short-circuiting)', () {
      final trace = <String>[];
      final registry = FeatureModuleRegistry(
        [
          module('unbuilt', status: 'spec-ahead'),
          module('killed'),
          module('allowed'),
        ],
        remoteEnabled: (key) {
          trace.add('remote:$key');
          return key != 'module_killed';
        },
        planIncludes: (m) {
          trace.add('plan:${m.id}');
          return true;
        },
      );

      expect(registry.isEnabled('unbuilt'), isFalse);
      expect(trace, isEmpty);

      expect(registry.isEnabled('killed'), isFalse);
      expect(trace, ['remote:module_killed']);

      trace.clear();
      expect(registry.isEnabled('allowed'), isTrue);
      expect(trace, ['remote:module_allowed', 'plan:allowed']);
    });

    test('a module the user may not hide ignores hiding', () {
      expect(resolve([module('a', userHideable: false)], hidden: {'a'}), {
        'a': true,
      });
    });

    test('only hideable modules that are otherwise on can be hidden', () {
      final registry = FeatureModuleRegistry(
        [
          module('a'),
          module('b', userHideable: false),
          module('c', status: 'spec-ahead'),
          module('d', dependencies: ['a']),
        ],
        hidden: {'a'},
      );

      expect(
        {for (final id in 'abcd'.split('')) id: registry.isHideable(id)},
        {'a': true, 'b': false, 'c': false, 'd': true},
      );
    });

    test('resolving again keeps the catalog and replaces only the inputs', () {
      final registry = FeatureModuleRegistry([module('a'), module('b')]);
      final resolved = registry.resolve(
        remoteEnabled: (key) => key != 'module_a',
        hidden: {'b'},
      );

      expect(resolved.isEnabled('a'), isFalse);
      expect(resolved.isEnabled('b'), isFalse);
      expect(registry.isEnabled('a'), isTrue);
      expect(registry.isEnabled('b'), isTrue);
    });
  });

  group('bundled Remote Config defaults', () {
    final registry = FeatureModuleRegistry.parse(catalog);

    test('cover exactly the kill-switchable modules', () {
      expect(registry.remoteConfigDefaults(production: true).keys.toSet(), {
        for (final m in registry.modules)
          if (m.killSwitchable) m.remoteConfigKey,
      });
    });

    for (final production in [true, false]) {
      test('keep standard modules on and paid modules '
          '${production ? 'off' : 'on'} '
          '${production ? 'in' : 'outside'} production', () {
        final defaults = registry.remoteConfigDefaults(production: production);
        for (final m in registry.modules.where((m) => m.killSwitchable)) {
          expect(
            defaults[m.remoteConfigKey],
            m.entitlement == 'standard' || !production,
            reason: m.id,
          );
        }
      });
    }
  });

  test('an unknown module id is an error', () {
    expect(
      () => FeatureModuleRegistry.parse(catalog).isEnabled('missing'),
      throwsArgumentError,
    );
  });
}
