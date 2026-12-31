// Validates the shaped spec artifacts against the code, per ADR 0004
// (specs/decisions/0004-truth-in-shapes.md).
//
// Checks:
// 1. Every registry entry with status built/stub/built-skeleton has an anchor
//    file that exists. Entries with status researched/spec-ahead require no
//    anchor.
// 2. Every schema property name matches a field in its declared code anchor
//    (Dart class), and every required schema property is present in code.
// 3. The bundled feature-module catalog validates against its schema, its
//    dependency graph and keys are consistent, built modules have an existing
//    anchor, and the schema's module properties match FeatureModule.
// 4. The domain registry validates against its schema, its dependency graph
//    names only declared domains and is acyclic, and its labels are the
//    domain/* labels of .agents/github/labels.json (ADR 0013).
// 5. The checked-in Remote Config templates match the feature-module catalog
//    defaults for test and production.
// Exits non-zero on any mismatch, so CI fails loudly on spec/code drift.
import 'dart:convert';
import 'dart:io';

import 'package:foodsavr/services/app_mode_catalog.dart';
import 'package:foodsavr/services/feature_module_registry.dart';
import 'package:json_schema/json_schema.dart';
import 'package:yaml/yaml.dart';

final repo = Directory.current.path;
int failures = 0;

const featureRegistrySchema = 'specs/schemas/feature-registry.schema.json';
const appModesRegistrySchema = 'specs/schemas/app-modes.schema.json';
const legalDocumentsSchema = 'specs/schemas/legal-documents.schema.json';
const legalDocumentsAnchor = 'lib/constants/legal_docs.dart';
const domainsRegistrySchema = 'specs/schemas/domains-registry.schema.json';
const domainsRegistry = 'specs/registries/domains.yaml';
const labelsConfig = '.agents/github/labels.json';

void fail(String message) {
  stderr.writeln('SHAPE-SYNC FAIL: $message');
  failures++;
}

void checkAnchors() {
  final reg = File('$repo/specs/registries/services.yaml').readAsStringSync();
  final anchors = <String>[];
  final entries = <Map<String, String>>[];
  for (final line in reg.split('\n')) {
    final id = RegExp(r'^\s*-\s+id:\s*(\S+)\s*$').firstMatch(line);
    if (id != null) {
      entries.add({'id': id.group(1)!});
      continue;
    }
    if (entries.isEmpty) continue;
    final anchor = RegExp(r'^\s+anchor:\s*(\S+)').firstMatch(line);
    if (anchor != null) {
      entries.last['anchor'] = anchor.group(1)!;
      if (anchor.group(1) != 'null') anchors.add(anchor.group(1)!);
    }
    final status = RegExp(r'^\s+status:\s*(\S+)').firstMatch(line);
    if (status != null) entries.last['status'] = status.group(1)!;
  }
  for (final entry in entries) {
    final status = entry['status'];
    final anchor = entry['anchor'];
    if (status == null) {
      fail('registry entry ${entry['id']} is missing a status');
      continue;
    }
    final requiresAnchor =
        status == 'built' || status == 'stub' || status == 'built-skeleton';
    if (requiresAnchor && (anchor == null || anchor == 'null')) {
      fail(
        'registry entry ${entry['id']} with status $status requires an '
        'anchor',
      );
      continue;
    }
    if (anchor == null || anchor == 'null') continue;
    if (!File('$repo/$anchor').existsSync() &&
        !Directory('$repo/$anchor').existsSync()) {
      fail('registry anchor missing in repo: $anchor');
    }
  }
  stdout.writeln(
    'anchors: ${anchors.length} checked, ${entries.length} registry entries',
  );
}

void checkSchemas() {
  final schemaDir = Directory('$repo/specs/schemas');
  for (final entity in schemaDir.listSync(recursive: true)) {
    if (entity is! File || !entity.path.endsWith('.schema.json')) continue;
    // Anchored per module, not at the top level: see checkFeatureCatalog.
    if (entity.path.endsWith(featureRegistrySchema.split('/').last)) continue;
    // Anchored per mode, not at the top level: see checkAppModeCatalog.
    if (entity.path.endsWith(appModesRegistrySchema.split('/').last)) continue;
    // Anchored per class, with its manifests: see checkLegalManifests.
    if (entity.path.endsWith(legalDocumentsSchema.split('/').last)) continue;
    // No code anchor; see checkDomainsRegistry.
    if (entity.path.endsWith(domainsRegistrySchema.split('/').last)) continue;
    final schema =
        jsonDecode(entity.readAsStringSync()) as Map<String, dynamic>;
    final desc = schema['description'] as String? ?? '';
    final anchorMatch = RegExp(
      r'Code anchor:\s*([\w/.]+\.dart|[\w/.]+)',
    ).firstMatch(desc);
    if (anchorMatch == null) {
      fail('${entity.path}: no "Code anchor:" in description');
      continue;
    }
    final anchorPath = anchorMatch.group(1)!;
    final anchorFile = File('$repo/$anchorPath');
    if (!anchorFile.existsSync()) {
      fail('schema anchor file not found: $anchorPath');
      continue;
    }
    final code = anchorFile.readAsStringSync();
    final props = (schema['properties'] as Map<String, dynamic>).keys.toSet();
    final title = schema['title'] as String? ?? '';
    final fields = _declaredFields(code, title);
    for (final p in props.where((p) => !fields.contains(p))) {
      fail(
        '${entity.uri.pathSegments.last}: property "$p" not found in code '
        'anchor $anchorPath',
      );
    }
    final modelName = title;
    for (final f in fields.where((f) => !props.contains(f))) {
      fail(
        '${entity.uri.pathSegments.last}: model field "$f" of $modelName '
        'missing from schema properties',
      );
    }
    stdout.writeln(
      'schema ${entity.uri.pathSegments.last}: ${props.length} properties '
      'checked against $anchorPath',
    );
  }
}

/// Field names declared by the anchored Dart class: constructor parameters
/// and plain `final` field declarations.
Set<String> _declaredFields(String code, String className) {
  final fields = <String>{};
  final enumValues = <String>{};
  for (final m in RegExp(
    r'enum\s+\w+\s*\{(.*?)\}',
    dotAll: true,
  ).allMatches(code)) {
    for (final v in m.group(1)!.split(',')) {
      final vm = RegExp(r'([a-zA-Z][a-zA-Z0-9]*)').allMatches(v.trim());
      if (vm.isNotEmpty) enumValues.add(vm.last.group(1)!);
    }
  }
  final ctor = RegExp(
    [r'(?:const\s+)?(?:factory\s+)?', className, r'\s*\((.*)'].join(),
    dotAll: true,
  );
  final ctorMatch = ctor.firstMatch(code);
  if (ctorMatch != null) {
    final body = ctorMatch.group(1)!;
    final end = _matchingParenIndex(body);
    if (end != null) {
      final params = body.substring(0, end);
      var cleaned = params
          .replaceAll(RegExp(r'//[^\n]*'), ' ')
          .replaceAll(RegExp(r'\s+'), ' ');
      // Type arguments such as Map<String, T> hold commas that do not
      // separate parameters.
      final typeArguments = RegExp(r'<[^<>]*>');
      while (typeArguments.hasMatch(cleaned)) {
        cleaned = cleaned.replaceAll(typeArguments, '');
      }
      for (final raw in cleaned.split(',')) {
        final param = raw.trim();
        final m = RegExp(r'([a-zA-Z][a-zA-Z0-9]*)$').firstMatch(param);
        if (m != null && !enumValues.contains(m.group(1)!)) {
          fields.add(m.group(1)!);
        }
      }
    }
  }
  for (final m in RegExp(
    r'final\s+[\w<>?,\s]+?\s+([a-z]\w*)\s*(?:=[^;]+)?;',
  ).allMatches(code)) {
    fields.add(m.group(1)!);
  }
  return fields;
}

/// Index of the `)` matching the `(` that opens [body], or null.
int? _matchingParenIndex(String body) {
  var depth = 1;
  for (var i = 0; i < body.length; i++) {
    if (body[i] == '(') {
      depth++;
    } else if (body[i] == ')') {
      depth--;
      if (depth == 0) return i;
    }
  }
  return null;
}

/// Problems of the feature-module [catalog] (YAML) against [schema] (JSON).
List<String> featureCatalogErrors(String catalog, String schema) {
  final instance = jsonDecode(jsonEncode(loadYaml(catalog)));
  final result = JsonSchema.create(
    jsonDecode(schema) as Map<String, dynamic>,
  ).validate(instance);
  if (!result.isValid) {
    return [for (final error in result.errors) error.toString()];
  }
  try {
    final registry = FeatureModuleRegistry.parse(catalog);
    return [
      for (final entry in (instance as Map<String, dynamic>)['modules'] as List)
        if (registry.module((entry as Map)['id'] as String) case final module
            when module.anchor != null &&
                FileSystemEntity.typeSync('$repo/${module.anchor}') ==
                    FileSystemEntityType.notFound)
          '${module.id}: anchor missing in repo: ${module.anchor}',
    ];
  } on FormatException catch (e) {
    return [e.message];
  }
}

List<String> appModeCatalogErrors(String catalog, String schema) {
  final instance = jsonDecode(jsonEncode(loadYaml(catalog)));
  final result = JsonSchema.create(
    jsonDecode(schema) as Map<String, dynamic>,
  ).validate(instance);
  if (!result.isValid) {
    return [for (final error in result.errors) error.toString()];
  }
  try {
    final parsed = AppModeCatalog.parse(catalog);
    final featureCatalog = File(
      '$repo/$featureModuleCatalogAsset',
    ).readAsStringSync();
    final registry = FeatureModuleRegistry.parse(featureCatalog);
    final moduleIds = {for (final module in registry.modules) module.id};
    final hiddenInProduction = {
      for (final module in registry.modules)
        if (module.remoteConfigKey != null &&
            !registry.remoteConfigDefaults(
              production: true,
            )[module.remoteConfigKey]!)
          module.id,
    };
    return [
      for (final mode in parsed.modes)
        for (final surface in mode.uiSurfaces)
          if (!moduleIds.contains(surface))
            '${mode.id}: uiSurface "$surface" is not a feature module id'
          else if (hiddenInProduction.contains(surface))
            '${mode.id}: uiSurface "$surface" is hidden in production '
                '(productionDefault false); no bundled mode may surface it',
    ];
  } on FormatException catch (e) {
    return [e.message];
  }
}

void checkAppModeCatalog() {
  final schema = File('$repo/$appModesRegistrySchema').readAsStringSync();
  final catalog = File('$repo/$appModeCatalogAsset').readAsStringSync();
  appModeCatalogErrors(
    catalog,
    schema,
  ).forEach((error) => fail('$appModeCatalogAsset: $error'));

  final defs = (jsonDecode(schema) as Map<String, dynamic>)[r'$defs'] as Map;
  final props = ((defs['mode'] as Map)['properties'] as Map).keys.toSet();
  const anchor = 'lib/services/app_mode_catalog.dart';
  final code = File('$repo/$anchor').readAsStringSync();
  final start = code.indexOf('class AppMode {');
  final end = code.indexOf('\n}', start);
  if (start < 0 || end < 0) {
    fail('class AppMode not found in $anchor');
    return;
  }
  final fields = _declaredFields(code.substring(start, end), 'AppMode');
  for (final p in props.where((p) => !fields.contains(p))) {
    fail('mode property "$p" not found in $anchor');
  }
  for (final f in fields.where((f) => !props.contains(f))) {
    fail('model field "$f" of AppMode missing from schema properties');
  }
  stdout.writeln(
    'app-mode catalog: ${props.length} mode properties checked against $anchor',
  );
}

void checkFeatureCatalog() {
  final schema = File('$repo/$featureRegistrySchema').readAsStringSync();
  final catalog = File('$repo/$featureModuleCatalogAsset').readAsStringSync();
  featureCatalogErrors(
    catalog,
    schema,
  ).forEach((error) => fail('$featureModuleCatalogAsset: $error'));

  final defs = (jsonDecode(schema) as Map<String, dynamic>)[r'$defs'] as Map;
  final props = ((defs['module'] as Map)['properties'] as Map).keys.toSet();
  const anchor = 'lib/services/feature_module_registry.dart';
  final code = File('$repo/$anchor').readAsStringSync();
  final start = code.indexOf('class FeatureModule {');
  final end = code.indexOf('\n}', start);
  if (start < 0 || end < 0) {
    fail('class FeatureModule not found in $anchor');
    return;
  }
  final fields = _declaredFields(code.substring(start, end), 'FeatureModule');
  for (final p in props.where((p) => !fields.contains(p))) {
    fail('module property "$p" not found in $anchor');
  }
  for (final f in fields.where((f) => !props.contains(f))) {
    fail('model field "$f" of FeatureModule missing from schema properties');
  }
  stdout.writeln(
    'feature catalog: ${props.length} module properties checked against '
    '$anchor',
  );
}

const remoteConfigTemplates = {
  false: 'deploy/remote-config/test.json',
  true: 'deploy/remote-config/production.json',
};

void checkRemoteConfigTemplates() {
  final catalog = File('$repo/$featureModuleCatalogAsset').readAsStringSync();
  final registry = FeatureModuleRegistry.parse(catalog);
  for (final MapEntry(key: production, value: path)
      in remoteConfigTemplates.entries) {
    final file = File('$repo/$path');
    if (!file.existsSync()) {
      fail('Remote Config template missing: $path');
      continue;
    }
    final expected = registry.remoteConfigTemplate(production: production);
    final actual = jsonDecode(file.readAsStringSync());
    if (jsonEncode(actual) != jsonEncode(expected)) {
      fail('$path drifted from $featureModuleCatalogAsset');
    }
  }
  stdout.writeln(
    'remote config: ${remoteConfigTemplates.length} templates checked against '
    '$featureModuleCatalogAsset',
  );
}

/// Problems of the legal document [manifest] at [path] against [schema]: the
/// schema, the environment named by the file, and the referenced texts.
List<String> legalManifestErrors(String path, String manifest, String schema) {
  final instance = jsonDecode(manifest);
  final result = JsonSchema.create(
    jsonDecode(schema) as Map<String, dynamic>,
  ).validate(instance, validateFormats: true);
  if (!result.isValid) {
    return [for (final error in result.errors) error.toString()];
  }
  final json = instance as Map<String, dynamic>;
  final environment = json['environment'] as String;
  return [
    if (!path.endsWith('legal_$environment.json'))
      'environment $environment does not match the file name',
    for (final document in json['documents'] as List)
      for (final text in ((document as Map)['locales'] as Map).values)
        if (!File('$repo/$text').existsSync()) 'text missing in repo: $text',
  ];
}

void checkLegalManifests() {
  final schema = File('$repo/$legalDocumentsSchema').readAsStringSync();
  final manifests =
      Directory('$repo/assets/legal')
          .listSync()
          .whereType<File>()
          .where((f) => RegExp(r'legal_\w+\.json$').hasMatch(f.path))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));
  if (manifests.isEmpty) fail('no legal document manifests in assets/legal');
  for (final file in manifests) {
    legalManifestErrors(
      file.path,
      file.readAsStringSync(),
      schema,
    ).forEach((error) => fail('${file.path}: $error'));
  }

  final json = jsonDecode(schema) as Map<String, dynamic>;
  final defs = json[r'$defs'] as Map;
  final shapes = {
    'LegalDocumentManifest': (json['properties'] as Map).keys.toSet(),
    'LegalOperator':
        ((json['properties'] as Map)['operator']['properties'] as Map).keys
            .toSet(),
    'LegalDocument': ((defs['document'] as Map)['properties'] as Map).keys
        .toSet(),
  };
  final code = File('$repo/$legalDocumentsAnchor').readAsStringSync();
  for (final MapEntry(key: className, value: props) in shapes.entries) {
    final start = code.indexOf('class $className {');
    if (start < 0) {
      fail('class $className not found in $legalDocumentsAnchor');
      continue;
    }
    final end = code.indexOf('\n}', start);
    if (end < 0) {
      fail('class $className not found in $legalDocumentsAnchor');
      continue;
    }
    final fields = _declaredFields(code.substring(start, end), className);
    for (final p in props.where((p) => !fields.contains(p))) {
      fail('$className property "$p" not found in $legalDocumentsAnchor');
    }
    for (final f in fields.where((f) => !props.contains(f))) {
      fail('model field "$f" of $className missing from schema properties');
    }
  }
  stdout.writeln(
    'legal documents: ${manifests.length} manifests validated, '
    '${shapes.length} classes checked against $legalDocumentsAnchor',
  );
}

/// Problems of the domain [registry] (YAML) against [schema] (JSON), and of
/// its labels against the `domain/*` names of [labels] (the labels config).
List<String> domainsRegistryErrors(
  String registry,
  String schema,
  String labels,
) {
  final instance = jsonDecode(jsonEncode(loadYaml(registry)));
  final result = JsonSchema.create(
    jsonDecode(schema) as Map<String, dynamic>,
  ).validate(instance);
  if (!result.isValid) {
    return [for (final error in result.errors) error.toString()];
  }
  final json = instance as Map<String, dynamic>;
  final entries = (json['domains'] as List).cast<Map<String, dynamic>>();
  final dependenciesOf = {
    for (final domain in entries)
      domain['id'] as String: (domain['dependencies'] as List).cast<String>(),
  };
  final errors = [
    for (final MapEntry(key: id, value: dependencies) in dependenciesOf.entries)
      for (final dependency in dependencies)
        if (!dependenciesOf.containsKey(dependency))
          '$id depends on undeclared domain $dependency',
  ];

  // Depth-first search; an edge to a node on the current path closes a cycle.
  final done = <String>{};
  final path = <String>[];
  String? cycle;
  void visit(String id) {
    if (done.contains(id) || cycle != null) return;
    if (path.contains(id)) {
      cycle = '${path.sublist(path.indexOf(id)).join(' -> ')} -> $id';
      return;
    }
    path.add(id);
    dependenciesOf[id]!.forEach(visit);
    path.removeLast();
    done.add(id);
  }

  dependenciesOf.keys.forEach(visit);
  if (cycle != null) errors.add('domain dependency cycle: $cycle');

  final registryLabels = {
    for (final domain in entries) domain['label']! as String,
  };
  final configured = {
    for (final label
        in (jsonDecode(labels) as Map<String, dynamic>)['labels'] as List)
      if ((label as Map)['name'] as String case final name
          when name.startsWith('domain/'))
        name,
  };
  for (final label in registryLabels.difference(configured)) {
    errors.add('domain label missing from $labelsConfig: $label');
  }
  for (final label in configured.difference(registryLabels)) {
    errors.add('label in $labelsConfig is not a registered domain: $label');
  }
  return errors;
}

void checkDomainsRegistry() {
  domainsRegistryErrors(
    File('$repo/$domainsRegistry').readAsStringSync(),
    File('$repo/$domainsRegistrySchema').readAsStringSync(),
    File('$repo/$labelsConfig').readAsStringSync(),
  ).forEach((error) => fail('$domainsRegistry: $error'));
  stdout.writeln(
    'domain registry: validated against $domainsRegistrySchema, acyclic '
    'dependencies, labels match $labelsConfig',
  );
}

void main() {
  checkAnchors();
  checkSchemas();
  checkFeatureCatalog();
  checkAppModeCatalog();
  checkRemoteConfigTemplates();
  checkLegalManifests();
  checkDomainsRegistry();
  if (failures > 0) {
    stderr.writeln('$failures shape-sync failure(s)');
    exit(1);
  }
  stdout.writeln('shape-sync: OK');
}
