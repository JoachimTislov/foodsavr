import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/app/routes.dart';
import 'package:foodsavr/domains/catalog/api.dart';
import 'package:foodsavr/domains/catalog/testing.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/routes/feature_module_routes.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/app_mode_catalog.dart';
import 'package:foodsavr/services/app_mode_service.dart';
import 'package:foodsavr/services/feature_module_registry.dart';
import 'package:foodsavr/services/feature_module_remote_config.dart';
import 'package:foodsavr/services/feature_module_resolver.dart';
import 'package:go_router/go_router.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';

import '../../scripts/ci/check_shape_sync.dart';
import '../helpers/feature_modules.dart';
import '../helpers/in_memory_preferences_repository.dart';

class _Context extends Mock implements BuildContext {}

class _State extends Mock implements GoRouterState {}

class _Auth extends Mock implements IAuthService {}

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
      test('respect productionDefault and keep standard modules on and paid '
          'modules ${production ? 'off' : 'on'} '
          '${production ? 'in' : 'outside'} production', () {
        final defaults = registry.remoteConfigDefaults(production: production);
        for (final m in registry.modules.where((m) => m.killSwitchable)) {
          final expected =
              !production ||
              (m.productionDefault ?? m.entitlement == 'standard');
          expect(defaults[m.remoteConfigKey], expected, reason: m.id);
        }
      });
    }

    test(
      'unfinished standard modules default off in production and on in dev',
      () {
        final prodDefaults = registry.remoteConfigDefaults(production: true);
        final devDefaults = registry.remoteConfigDefaults(production: false);
        for (final key in [
          'module_shared_catalog',
          'module_transfers',
          'module_purchase_history',
          'module_facebook_auth',
        ]) {
          expect(prodDefaults[key], isFalse, reason: '$key in prod');
          expect(devDefaults[key], isTrue, reason: '$key in dev');
        }
        expect(prodDefaults['module_inventory'], isTrue);
        expect(prodDefaults['module_barcode_scan'], isTrue);
        expect(prodDefaults['module_receipt_scan'], isTrue);
        expect(prodDefaults['module_shopping_lists'], isTrue);
        expect(prodDefaults['module_activity'], isTrue);
        expect(prodDefaults['module_basic_insights'], isTrue);
      },
    );

    test('the Remote Config template matches the catalog literals', () {
      const alwaysOn = {
        'module_shopping_lists',
        'module_inventory',
        'module_barcode_scan',
        'module_receipt_scan',
        'module_expiry_tracking',
        'module_activity',
        'module_reminders',
        'module_basic_insights',
        'module_meal_suggestions',
        'module_bulk_actions',
        'module_sharing',
        'module_loyalty_cards',
      };
      const productionOff = {
        'module_shared_catalog',
        'module_transfers',
        'module_purchase_history',
        'module_facebook_auth',
        'module_rules',
        'module_auto_shopping_list',
        'module_smart_expiry',
        'module_advanced_insights',
        'module_auto_accept_ingestion',
        'module_store_purchase_sync',
        'module_cloud_receipt_reading',
      };
      for (final production in [true, false]) {
        final parameters =
            registry.remoteConfigTemplate(production: production)['parameters']!
                as Map<String, Object?>;
        expect(parameters.keys.toSet(), {...alwaysOn, ...productionOff});
        for (final key in alwaysOn) {
          final parameter = parameters[key]! as Map<String, Object?>;
          expect(parameter['valueType'], 'BOOLEAN');
          expect(
            (parameter['defaultValue']! as Map)['value'],
            'true',
            reason: key,
          );
        }
        for (final key in productionOff) {
          final parameter = parameters[key]! as Map<String, Object?>;
          expect(parameter['valueType'], 'BOOLEAN');
          expect(
            (parameter['defaultValue']! as Map)['value'],
            production ? 'false' : 'true',
            reason: key,
          );
        }
      }
    });

    test('the checked-in Remote Config templates match the catalog', () {
      const files = {
        false: 'deploy/remote-config/test.json',
        true: 'deploy/remote-config/production.json',
      };
      for (final MapEntry(key: production, value: path) in files.entries) {
        expect(
          jsonDecode(File(path).readAsStringSync()),
          registry.remoteConfigTemplate(production: production),
        );
        final checkedIn =
            jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;
        final parameters = checkedIn['parameters'] as Map<String, dynamic>;
        for (final entry in parameters.entries) {
          expect(
            (entry.value as Map)['valueType'],
            'BOOLEAN',
            reason: entry.key,
          );
        }
        expect((parameters['module_inventory'] as Map)['defaultValue'], {
          'value': 'true',
        });
        expect((parameters['module_expiry_tracking'] as Map)['defaultValue'], {
          'value': 'true',
        });
        expect((parameters['module_shopping_lists'] as Map)['defaultValue'], {
          'value': 'true',
        });
        expect((parameters['module_activity'] as Map)['defaultValue'], {
          'value': 'true',
        });
        expect((parameters['module_basic_insights'] as Map)['defaultValue'], {
          'value': 'true',
        });
        expect((parameters['module_barcode_scan'] as Map)['defaultValue'], {
          'value': 'true',
        });
        expect((parameters['module_receipt_scan'] as Map)['defaultValue'], {
          'value': 'true',
        });
        expect((parameters['module_reminders'] as Map)['defaultValue'], {
          'value': 'true',
        });
        expect((parameters['module_meal_suggestions'] as Map)['defaultValue'], {
          'value': 'true',
        });
        expect((parameters['module_bulk_actions'] as Map)['defaultValue'], {
          'value': 'true',
        });
        expect((parameters['module_sharing'] as Map)['defaultValue'], {
          'value': 'true',
        });
        expect((parameters['module_loyalty_cards'] as Map)['defaultValue'], {
          'value': 'true',
        });
        for (final key in [
          'module_shared_catalog',
          'module_transfers',
          'module_purchase_history',
          'module_facebook_auth',
          'module_rules',
          'module_auto_shopping_list',
          'module_smart_expiry',
          'module_advanced_insights',
          'module_auto_accept_ingestion',
          'module_store_purchase_sync',
          'module_cloud_receipt_reading',
        ]) {
          expect((parameters[key] as Map)['defaultValue'], {
            'value': production ? 'false' : 'true',
          }, reason: key);
        }
      }
    });
  });

  test('featureModuleRedirect redirects gated modules when disabled', () async {
    addTearDown(getIt.reset);
    final preferences = signedInPreferences(InMemoryPreferencesRepository());
    addTearDown(preferences.dispose);
    final resolver = bundledResolver(
      preferences,
      off: {'module_transfers', 'module_purchase_history'},
    );
    addTearDown(resolver.dispose);
    getIt.registerSingleton(resolver);

    expect(
      featureModuleRedirect(FeatureModuleIds.transfers)(_Context(), _State()),
      '/dashboard',
    );
    expect(
      featureModuleRedirect(FeatureModuleIds.purchaseHistory)(
        _Context(),
        _State(),
      ),
      '/dashboard',
    );
    expect(
      featureModuleRedirect(FeatureModuleIds.storePurchaseSync)(
        _Context(),
        _State(),
      ),
      '/dashboard',
    );
    expect(
      anyFeatureModuleRedirect(featureModuleRouteAnyOf['/settings/web-view']!)(
        _Context(),
        _State(),
      ),
      isNull,
    );
    expect(
      featureModuleRedirect(FeatureModuleIds.inventory)(_Context(), _State()),
      isNull,
    );
  });

  test(
    'anyFeatureModuleRedirect blocks /settings/web-view only when all listed modules are off',
    () async {
      addTearDown(getIt.reset);
      final preferences = signedInPreferences(InMemoryPreferencesRepository());
      addTearDown(preferences.dispose);
      final resolver = bundledResolver(
        preferences,
        off: {'module_loyalty_cards'},
      );
      addTearDown(resolver.dispose);
      getIt.registerSingleton(resolver);

      expect(
        anyFeatureModuleRedirect(
          featureModuleRouteAnyOf['/settings/web-view']!,
        )(_Context(), _State()),
        '/dashboard',
      );
    },
  );

  test(
    'shopping lists, activity, insights, and receipt review redirect while off',
    () async {
      addTearDown(getIt.reset);
      final preferences = signedInPreferences(InMemoryPreferencesRepository());
      addTearDown(preferences.dispose);
      final resolver = bundledResolver(
        preferences,
        off: {
          'module_shopping_lists',
          'module_activity',
          'module_basic_insights',
          'module_receipt_scan',
        },
      );
      addTearDown(resolver.dispose);
      getIt.registerSingleton(resolver);

      expect(
        featureModuleRedirect(FeatureModuleIds.shoppingLists)(
          _Context(),
          _State(),
        ),
        '/dashboard',
      );
      expect(
        featureModuleRedirect(FeatureModuleIds.activity)(_Context(), _State()),
        '/dashboard',
      );
      expect(
        featureModuleRedirect(FeatureModuleIds.basicInsights)(
          _Context(),
          _State(),
        ),
        '/dashboard',
      );
      expect(
        featureModuleRedirect(FeatureModuleIds.receiptScan)(
          _Context(),
          _State(),
        ),
        '/dashboard',
      );
    },
  );

  test(
    'shopping mode redirects hidden scan UI and leaves inventory viewing open',
    () async {
      addTearDown(getIt.reset);
      final preferences = signedInPreferences(InMemoryPreferencesRepository());
      addTearDown(preferences.dispose);
      final resolver = bundledResolver(preferences);
      addTearDown(resolver.dispose);
      final modes = AppModeService(
        AppModeCatalog.parse(File(appModeCatalogAsset).readAsStringSync()),
        preferences,
      );
      addTearDown(modes.dispose);
      await modes.applyMode('shopping');
      getIt
        ..registerSingleton(resolver)
        ..registerSingleton(modes);

      expect(
        featureModuleRedirect(FeatureModuleIds.barcodeScan)(
          _Context(),
          _State(),
        ),
        '/dashboard',
      );
      expect(
        featureModuleRedirect(FeatureModuleIds.shoppingLists)(
          _Context(),
          _State(),
        ),
        isNull,
      );
      expect(
        featureModuleRedirect(FeatureModuleIds.inventoryData)(
          _Context(),
          _State(),
        ),
        isNull,
      );
      expect(
        featureModuleRedirect(FeatureModuleIds.transfers)(_Context(), _State()),
        isNull,
      );
      expect(resolver.isEnabled(FeatureModuleIds.barcodeScan), isTrue);
    },
  );

  test('catalogReviewRedirect blocks non-admins and permits admins', () async {
    addTearDown(getIt.reset);
    final auth = _Auth();
    when(auth.getUserId).thenReturn('user-1');
    final catalog = FakeCatalogApi();
    getIt
      ..registerSingleton<IAuthService>(auth)
      ..registerSingleton<CatalogApi>(catalog);

    expect(await catalogReviewRedirect(_Context(), _State()), '/settings');

    catalog.canReview = true;
    expect(await catalogReviewRedirect(_Context(), _State()), isNull);
  });

  test('an unknown module id is an error', () {
    expect(
      () => FeatureModuleRegistry.parse(catalog).isEnabled('missing'),
      throwsArgumentError,
    );
  });

  test(
    'on Web, /settings/integrations and /settings/web-view strictly require storePurchaseSync even when loyaltyCards is on',
    () async {
      addTearDown(getIt.reset);
      final preferences = signedInPreferences(InMemoryPreferencesRepository());
      addTearDown(preferences.dispose);
      final resolver = bundledResolver(
        preferences,
        off: {'module_store_purchase_sync'},
      );
      addTearDown(resolver.dispose);
      getIt.registerSingleton(resolver);

      expect(resolver.isEnabled(FeatureModuleIds.loyaltyCards), isTrue);
      expect(resolver.isEnabled(FeatureModuleIds.storePurchaseSync), isFalse);

      // Mobile allows both routes via loyaltyCards.
      expect(
        requiredFeatureModulesForRoute('/settings/integrations', isWeb: false),
        contains(FeatureModuleIds.loyaltyCards),
      );
      expect(
        integrationsSettingsRedirect(_Context(), _State(), isWeb: false),
        '/settings/functionality',
      );

      // Web strictly requires storePurchaseSync and blocks while it is off.
      expect(
        requiredFeatureModulesForRoute('/settings/integrations', isWeb: true),
        [FeatureModuleIds.storePurchaseSync],
      );
      expect(
        requiredFeatureModulesForRoute('/settings/web-view', isWeb: true),
        [FeatureModuleIds.storePurchaseSync],
      );
      expect(
        integrationsSettingsRedirect(_Context(), _State(), isWeb: true),
        '/dashboard',
      );
      final webViewState = _State();
      when(() => webViewState.uri).thenReturn(Uri.parse('/settings/web-view'));
      expect(
        mappedFeatureModuleRedirect(_Context(), webViewState, isWeb: true),
        '/dashboard',
      );

      // With storePurchaseSync enabled, Web permits /settings/integrations -> /settings/functionality.
      await getIt.reset();
      final enabledRegistry = FeatureModuleRegistry([
        const FeatureModule(
          id: FeatureModuleIds.storePurchaseSync,
          dependencies: [],
          costClass: 'cloud',
          entitlement: 'standard',
          userHideable: true,
          trialable: false,
          killSwitchable: true,
          remoteConfigKey: 'module_store_purchase_sync',
          status: 'built',
        ),
      ]);
      final enabledResolver = FeatureModuleResolver(
        enabledRegistry,
        FeatureModuleRemoteConfig(null, {
          'module_store_purchase_sync': true,
        }, Logger(level: Level.off)),
        preferences,
      );
      addTearDown(enabledResolver.dispose);
      getIt.registerSingleton(enabledResolver);
      expect(
        enabledResolver.isEnabled(FeatureModuleIds.storePurchaseSync),
        isTrue,
      );
      expect(
        integrationsSettingsRedirect(_Context(), _State(), isWeb: true),
        '/settings/functionality',
      );
      expect(
        mappedFeatureModuleRedirect(_Context(), webViewState, isWeb: true),
        isNull,
      );
    },
  );
}
