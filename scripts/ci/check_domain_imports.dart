// Enforces the domain and non-domain layer boundaries of ADR 0013 (#766, S2).
//
// The declared domains and their allowed DAG edges come from
// specs/registries/domains.yaml. Every import under lib/ is checked against the
// layer rules in specs/domains.md, and Tarjan's algorithm fails on any import
// cycle outside the two conditional-import stub trios that P0.5 (#769) keeps.
//
// Run with `dart run scripts/ci/check_domain_imports.dart`. Pass `--update` to
// rewrite scripts/ci/domain_imports_baseline.txt after a legacy import was
// migrated. The baseline only shrinks: a new or larger violation fails, and so
// does an entry that no longer violates, so the fix updates the baseline in the
// same change.
import 'dart:io';

import 'package:yaml/yaml.dart';

const registryPath = 'specs/registries/domains.yaml';
const baselinePath = 'scripts/ci/domain_imports_baseline.txt';

/// Conditional-import stub trios whose cross-imports are intentional.
const allowedCycles = <Set<String>>[
  {
    'lib/services/camera_permission_service.dart',
    'lib/services/camera_permission_service_stub.dart',
    'lib/services/camera_permission_service_web.dart',
  },
  {
    'lib/services/receipt_ocr/receipt_photo_reader.dart',
    'lib/services/receipt_ocr/receipt_photo_reader_stub.dart',
    'lib/services/receipt_ocr/receipt_photo_reader_web.dart',
  },
  {
    'lib/services/catalog_jobs_service.dart',
    'lib/services/catalog_jobs_service_io.dart',
    'lib/services/catalog_jobs_service_web.dart',
  },
];

/// Build outputs are excluded: their imports mirror the source files they
/// were generated from (all gitignored: `*.g.dart`, `*.freezed.dart`, and
/// the injectable config).
bool isGenerated(String path) =>
    path.endsWith('.g.dart') ||
    path.endsWith('.freezed.dart') ||
    path == 'lib/injection.config.dart';

/// Declared domains from [registry]: each domain's path and allowed dependencies.
class DomainConfig {
  const DomainConfig({required this.paths, required this.dependencies});

  /// Domain id to its `lib/domains/<domain>` path.
  final Map<String, String> paths;

  /// Domain id to the ids of the domains whose `api.dart` it may import.
  final Map<String, Set<String>> dependencies;

  /// The domain that owns [path], or null when it is not under a domain.
  String? domainOf(String path) {
    for (final MapEntry(key: id, value: domainPath) in paths.entries) {
      if (isUnder(path, domainPath)) return id;
    }
    return null;
  }
}

/// Parses the `domains` list of [yaml]. The registry is validated separately
/// by check_shape_sync.dart; here only the graph and the paths are needed.
DomainConfig parseDomains(String yaml) {
  final document = loadYaml(yaml) as YamlMap;
  final domains = (document['domains'] as YamlList).cast<YamlMap>();
  return DomainConfig(
    paths: {
      for (final domain in domains)
        domain['id'] as String: domain['path'] as String,
    },
    dependencies: {
      for (final domain in domains)
        domain['id'] as String: {
          for (final dependency in domain['dependencies'] as YamlList)
            dependency as String,
        },
    },
  );
}

bool isUnder(String path, String prefix) =>
    path == prefix || path.startsWith('$prefix/');

/// One import that breaks a boundary rule.
class ImportViolation {
  const ImportViolation({
    required this.file,
    required this.importUri,
    required this.reason,
  });

  final String file;
  final String importUri;
  final String reason;

  /// Stable identity for the ratcheting baseline.
  String get key => '$file|$importUri';

  @override
  String toString() => '$file imports $importUri: $reason';
}

String _normalize(String path) {
  final segments = path.replaceAll('\\', '/').split('/');
  final out = <String>[];
  for (final segment in segments) {
    if (segment.isEmpty || segment == '.') continue;
    if (segment == '..') {
      if (out.isNotEmpty) out.removeLast();
      continue;
    }
    out.add(segment);
  }
  return out.join('/');
}

/// Resolves an import [spec] found in [fromPath] to a repo-relative path, or
/// null for the Dart SDK and external packages.
String? resolveImport(String fromPath, String spec) {
  if (spec.startsWith('dart:')) return null;
  if (spec.startsWith('package:')) {
    final rest = spec.substring('package:'.length);
    final slash = rest.indexOf('/');
    if (slash < 0) return null;
    final package = rest.substring(0, slash);
    final path = rest.substring(slash + 1);
    if (package == 'foodsavr') return _normalize('lib/$path');
    if (Directory('packages/$package/lib').existsSync() || package == 'core') {
      return _normalize('packages/$package/lib/$path');
    }
    return null;
  }
  final directory = fromPath.contains('/')
      ? fromPath.substring(0, fromPath.lastIndexOf('/'))
      : '';
  return _normalize('$directory/$spec');
}

/// Every import, export and part URI in [source], including the branches of a
/// conditional directive. With [parts] false, only import and export
/// directives are read: a part belongs to the library that declares it.
List<String> importUris(String source, {bool parts = true}) {
  final directives = RegExp(
    parts
        ? r'''^\s*(?:import|export|part)\s+[^;]*;'''
        : r'''^\s*(?:import|export)\s+[^;]*;''',
    multiLine: true,
  );
  final uris = RegExp(r'''['"]([^'"]+\.dart)['"]''');
  return [
    for (final directive in directives.allMatches(source))
      for (final uri in uris.allMatches(directive.group(0)!)) uri.group(1)!,
  ];
}

/// Problems in [imports] of [file] against [config] and the layer rules of
/// specs/domains.md. Pure: unit tests drive every rule directly.
List<ImportViolation> importViolations({
  required String file,
  required List<String> imports,
  required DomainConfig config,
}) {
  final violations = <ImportViolation>[];
  final contracts = isUnder(file, 'lib/contracts');
  final ui = isUnder(file, 'lib/ui');
  final platform = isUnder(file, 'lib/platform');
  final app = isUnder(file, 'lib/app');
  final domain = config.domainOf(file);

  void fail(String importUri, String reason) {
    violations.add(
      ImportViolation(file: file, importUri: importUri, reason: reason),
    );
  }

  for (final spec in imports) {
    final target = resolveImport(file, spec);
    final external = target == null;

    if (contracts) {
      if (spec.startsWith('package:flutter/') ||
          spec.startsWith('package:cloud_firestore/') ||
          spec.startsWith('package:firebase_') ||
          (target != null &&
              isUnder(target, 'lib') &&
              !isUnder(target, 'lib/contracts'))) {
        fail(spec, 'contracts must stay pure Dart and self-contained');
      }
      continue;
    }

    if (external) continue;

    if (ui) {
      if (isUnder(target, 'lib/domains') ||
          isUnder(target, 'lib/platform') ||
          isUnder(target, 'lib/app')) {
        fail(spec, 'the design system may not import domains, platform or app');
      }
      continue;
    }

    if (platform) {
      if (isUnder(target, 'lib/domains') ||
          isUnder(target, 'lib/ui') ||
          isUnder(target, 'lib/app')) {
        fail(spec, 'platform may not import domains, ui or app');
      }
      continue;
    }

    if (domain != null) {
      if (isUnder(target, 'lib/app')) {
        fail(spec, 'a domain may not import the composition shell');
        continue;
      }
      if (isUnder(target, 'lib/domains')) {
        final targetDomain = config.domainOf(target);
        if (targetDomain == null) {
          fail(spec, 'domain import outside a declared domain');
        } else if (targetDomain != domain) {
          if (!(config.dependencies[domain]?.contains(targetDomain) ?? false)) {
            fail(
              spec,
              '$domain does not declare a dependency on $targetDomain',
            );
          } else if (!target.endsWith('/api.dart')) {
            fail(
              spec,
              'only a declared dependency\'s api.dart may be imported',
            );
          }
        }
      } else if (isUnder(target, 'lib/contracts') ||
          isUnder(target, 'lib/ui') ||
          isUnder(target, 'lib/platform')) {
        // Shared layers are always allowed.
      } else if (isUnder(target, 'packages/core') ||
          spec.startsWith('package:core/')) {
        if (domain != 'intake') {
          fail(spec, 'only intake may import package:core');
        }
      } else if (isUnder(target, 'lib')) {
        fail(spec, 'a domain may not import legacy lib/ code');
      }
      if (target.endsWith('/testing.dart')) {
        fail(spec, 'testing.dart may not be imported from lib/');
      }
      continue;
    }

    if (app) {
      if (isUnder(target, 'lib/domains')) {
        final targetDomain = config.domainOf(target);
        final allowed =
            targetDomain != null &&
            (target.endsWith('/api.dart') || target.endsWith('/routes.dart'));
        if (!allowed) {
          fail(
            spec,
            'the shell may only import a domain\'s api.dart or routes.dart',
          );
        }
      }
      continue;
    }
  }
  return violations;
}

/// Every source `lib/**/*.dart` file, as repo-relative forward-slash paths,
/// sorted. Generated files are skipped: their imports mirror their sources.
List<String> dartFiles() {
  final files =
      Directory('lib')
          .listSync(recursive: true)
          .whereType<File>()
          .map((file) => file.path.replaceAll(r'\', '/'))
          .where((path) => path.endsWith('.dart') && !isGenerated(path))
          .toList()
        ..sort();
  return files;
}

/// Import graph over the given lib [files], keyed by repo-relative path. An
/// edge points at another lib file only; external packages, the SDK, and
/// `part` files are not nodes: a part belongs to the library that declares
/// it, so the pair is one unit, not a cycle.
Map<String, Set<String>> importGraph(
  List<String> files, {
  required Map<String, String> sources,
}) {
  final nodes = files.toSet();
  final graph = <String, Set<String>>{};
  for (final file in files) {
    final edges = <String>{};
    for (final spec in importUris(
      sources[file] ?? File(file).readAsStringSync(),
      parts: false,
    )) {
      final target = resolveImport(file, spec);
      if (target != null && nodes.contains(target) && target != file) {
        edges.add(target);
      }
    }
    graph[file] = edges;
  }
  return graph;
}

/// Strongly connected components with more than one node.
List<List<String>> stronglyConnectedComponents(Map<String, Set<String>> graph) {
  var index = 0;
  final indices = <String, int>{};
  final lowlinks = <String, int>{};
  final stack = <String>[];
  final onStack = <String>{};
  final components = <List<String>>[];

  void strongConnect(String node) {
    indices[node] = index;
    lowlinks[node] = index;
    index++;
    stack.add(node);
    onStack.add(node);

    for (final next in graph[node] ?? const <String>{}) {
      if (!indices.containsKey(next)) {
        strongConnect(next);
        lowlinks[node] = lowlinks[node]! < lowlinks[next]!
            ? lowlinks[node]!
            : lowlinks[next]!;
      } else if (onStack.contains(next)) {
        lowlinks[node] = lowlinks[node]! < indices[next]!
            ? lowlinks[node]!
            : indices[next]!;
      }
    }

    if (lowlinks[node] == indices[node]) {
      final component = <String>[];
      String member;
      do {
        member = stack.removeLast();
        onStack.remove(member);
        component.add(member);
      } while (member != node);
      if (component.length > 1) components.add(component);
    }
  }

  for (final node in graph.keys) {
    if (!indices.containsKey(node)) strongConnect(node);
  }
  return components;
}

/// Cycles that no allowed conditional-import trio explains.
List<List<String>> unexpectedCycles(Map<String, Set<String>> graph) {
  bool allowed(List<String> component) =>
      allowedCycles.any((trio) => component.every(trio.contains));
  return stronglyConnectedComponents(graph).where((c) => !allowed(c)).toList();
}

Set<String> readBaseline() {
  final file = File(baselinePath);
  if (!file.existsSync()) return {};
  return {
    for (final line in file.readAsLinesSync())
      if (line.trim().isNotEmpty && !line.trim().startsWith('#')) line.trim(),
  };
}

void writeBaseline(Iterable<String> keys) {
  final sorted = keys.toSet().toList()..sort();
  final lines = [
    '# Domain-boundary violations that predate the gate (#770); only shrinks.',
    '# Regenerate with: dart run scripts/ci/check_domain_imports.dart --update',
    ...sorted,
  ];
  File(baselinePath).writeAsStringSync('${lines.join('\n')}\n');
}

int run(List<String> args) {
  final config = parseDomains(File(registryPath).readAsStringSync());
  final files = dartFiles();
  final sources = {
    for (final file in files) file: File(file).readAsStringSync(),
  };

  final violations = <ImportViolation>[];
  for (final file in files) {
    violations.addAll(
      importViolations(
        file: file,
        imports: importUris(sources[file]!),
        config: config,
      ),
    );
  }

  final current = {for (final violation in violations) violation.key};
  final baseline = readBaseline();
  final firstRun = !File(baselinePath).existsSync();

  if (args.contains('--update')) {
    final grown = current.difference(baseline);
    if (!firstRun && grown.isNotEmpty) {
      for (final key in grown) {
        stderr.writeln('DOMAIN-IMPORTS FAIL: new violation $key');
      }
      stderr.writeln('--update only shrinks the baseline.');
      return 1;
    }
    writeBaseline(current);
    stdout.writeln('DOMAIN-IMPORTS: baseline has ${current.length} entries.');
    return 0;
  }

  var failures = 0;
  for (final violation in violations) {
    if (!baseline.contains(violation.key)) {
      stderr.writeln('DOMAIN-IMPORTS FAIL: $violation');
      failures++;
    }
  }
  for (final key in baseline.difference(current)) {
    stderr.writeln(
      'DOMAIN-IMPORTS FAIL: $key no longer violates; run '
      '`dart run scripts/ci/check_domain_imports.dart --update`.',
    );
    failures++;
  }

  final graph = importGraph(files, sources: sources);
  for (final cycle in unexpectedCycles(graph)) {
    final ordered = cycle.toList()..sort();
    stderr.writeln('DOMAIN-IMPORTS FAIL: import cycle ${ordered.join(' -> ')}');
    failures++;
  }

  if (failures > 0) return 1;
  stdout.writeln(
    'DOMAIN-IMPORTS OK: ${files.length} files, ${current.length} baseline '
    'entries, no unexpected cycle.',
  );
  return 0;
}

void main(List<String> args) {
  exitCode = run(args);
}
