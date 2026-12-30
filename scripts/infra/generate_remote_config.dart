// Writes the Remote Config templates from the feature-module catalog.
//
// Usage: dart run scripts/infra/generate_remote_config.dart
//
// The templates are the bundled defaults the app uses. Publishing them to a
// Firebase project is an owner step (`./foodsavr deploy remote-config publish --apply`).
import 'dart:convert';
import 'dart:io';

import 'package:foodsavr/services/feature_module_registry.dart';

const templates = {
  false: 'deploy/remote-config/test.json',
  true: 'deploy/remote-config/production.json',
};

void main() {
  final catalog = File(featureModuleCatalogAsset).readAsStringSync();
  final registry = FeatureModuleRegistry.parse(catalog);
  const encoder = JsonEncoder.withIndent('  ');
  for (final MapEntry(key: production, value: path) in templates.entries) {
    final file = File(path);
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(
      '${encoder.convert(registry.remoteConfigTemplate(production: production))}\n',
    );
    stdout.writeln('wrote $path');
  }
}
