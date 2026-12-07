import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/controllers/preferences_controller.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/services/collection_service.dart';
import 'package:foodsavr/services/feature_module_registry.dart';
import 'package:foodsavr/services/feature_module_remote_config.dart';
import 'package:foodsavr/services/feature_module_resolver.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';

import 'in_memory_preferences_repository.dart';

class _AuthService extends Mock implements IAuthService {}

class _CollectionService extends Mock implements CollectionService {}

/// The bundled catalog, before the remote and user steps.
FeatureModuleRegistry bundledCatalog() => FeatureModuleRegistry.parse(
  File(featureModuleCatalogAsset).readAsStringSync(),
);

/// Preferences of a signed-in `user-1`, stored in [repository].
PreferencesController signedInPreferences(
  InMemoryPreferencesRepository repository,
) {
  final auth = _AuthService();
  when(() => auth.getUserId()).thenReturn('user-1');
  when(() => auth.authStateChanges).thenAnswer((_) => const Stream.empty());
  return PreferencesController(
    auth,
    repository,
    _CollectionService(),
    Logger(level: Level.off),
  );
}

/// A resolver of the bundled catalog for a signed-in user, both disposed
/// when the test ends. Hiding a module through it updates the entry points
/// below a `FeatureModuleResolverScope` at once.
FeatureModuleResolver liveResolver() {
  final preferences = signedInPreferences(InMemoryPreferencesRepository());
  final resolver = bundledResolver(preferences);
  addTearDown(() {
    resolver.dispose();
    preferences.dispose();
  });
  return resolver;
}

/// A resolver of the bundled catalog with the non-production defaults,
/// [off] Remote Config keys switched off, and no Remote Config backend.
FeatureModuleResolver bundledResolver(
  PreferencesController preferences, {
  Set<String> off = const {},
}) {
  final catalog = bundledCatalog();
  return FeatureModuleResolver(
    catalog,
    FeatureModuleRemoteConfig(null, {
      for (final MapEntry(:key, :value)
          in catalog.remoteConfigDefaults(production: false).entries)
        key: value && !off.contains(key),
    }, Logger(level: Level.off)),
    preferences,
  );
}
