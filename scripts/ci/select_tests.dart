// Selects the tests to run for a CI trigger, per ADR 0002
// (specs/decisions/0002-intent-gated-specs-optimized-verification.md):
// hash-based caching + relational (import) selection + core-workflow pinning.
//
// Inputs (env or defaults):
//   BASE_REF  - git ref to diff against (default: origin/develop)
// Outputs (written to $GITHUB_OUTPUT of the calling step):
//   files     - space-separated selected test paths ("ALL" forces full suite)
//   reason    - human-readable selection reason
//
// Generated files (all gitignored) close a closure but never extend one:
// their imports mirror their sources or aggregate DI metadata, so they are
// not real dependency edges.
import 'dart:convert';
import 'dart:io';

const coreWorkflows = <String>[
  'test/services/auth_service_test.dart',
  'test/router_auth_flow_test.dart',
  'test/services/receipt_ingestion_service_test.dart',
  'test/services/collection_service_integration_test.dart',
  'test/models/product_model_test.dart',
];

/// Directories holding tests. `packages/core/test` and
/// `packages/foodsavr_deploy/test` run with `dart test` inside their package,
/// `integration_test/` on the Firebase emulators (see run_tests.dart).
const testRoots = <String>[
  'test',
  'packages/core/test',
  'packages/domain/test',
  'packages/foodsavr_cli/test',
  'integration_test',
  'packages/foodsavr_deploy/test',
];

/// Package inputs that are not Dart sources but affect every package test.
const corePackageInputs = <String>[
  'packages/core/pubspec.yaml',
  'packages/core/analysis_options.yaml',
  'packages/core/pubspec.lock',
];

/// Package inputs for the shared pure-Dart domain package.
const domainPackageInputs = <String>[
  'packages/domain/pubspec.yaml',
  'packages/domain/analysis_options.yaml',
  'packages/domain/pubspec.lock',
];

/// Package inputs for the text-mode FoodSavr CLI package.
const cliPackageInputs = <String>[
  'packages/foodsavr_cli/pubspec.yaml',
  'packages/foodsavr_cli/analysis_options.yaml',
  'packages/foodsavr_cli/pubspec.lock',
];

/// The same inputs of the deployment-levels CLI package.
const deployPackageInputs = <String>[
  'packages/foodsavr_deploy/pubspec.yaml',
  'packages/foodsavr_deploy/analysis_options.yaml',
  'packages/foodsavr_deploy/pubspec.lock',
];

const selfScope = <String>[
  'scripts/ci/select_tests.dart',
  '.github/workflows/pull-request.yml',
  '.github/workflows/_reusable-dart-checks.yml',
  'pubspec.yaml',
  'pubspec.lock',
  'analysis_options.yaml',
];

/// A changed line of a `--unified=0` diff that only rewrites the `version:` line
/// of pubspec.yaml. The bump happens at merge time on develop (#1167), so such a
/// hunk must not force the full suite.
final _versionLineChange = RegExp(
  r'^[+-]version:[ \t]*\d+\.\d+\.\d+\+\d+[ \t]*$',
);

/// True when every changed line of [diff] is a `version:` line (#1167).
bool isVersionOnlyPubspecDiff(String diff) {
  final changed = diff
      .split('\n')
      .where((l) => l.startsWith('+') || l.startsWith('-'))
      .where((l) => !l.startsWith('+++') && !l.startsWith('---'))
      .toList();
  return changed.isNotEmpty && changed.every(_versionLineChange.hasMatch);
}

/// Tests that boot the real generated DI graph (`configureDependencies()`) and
/// assert on registered implementations. Ordinary tests stop at
/// `lib/injection.config.dart` so unrelated edits don't fan out, while these
/// composition tests follow the generated DI graph so changes to registered
/// classes still select them.
const diCompositionTests = <String>{
  'test/features/third_party_integration/source_adapter_di_test.dart',
};

/// Build outputs, all gitignored: their imports mirror the sources they
/// were generated from (`*.g.dart`, `*.freezed.dart`) or aggregate DI
/// metadata (`lib/injection.config.dart`, which imports every registered
/// class). Traversing them would couple each registered class to every
/// DI-booting test, so a closure contains them but never follows their
/// imports unless explicitly requested for a [diCompositionTests] entry.
bool isGenerated(String path) =>
    path.endsWith('.g.dart') ||
    path.endsWith('.freezed.dart') ||
    path == 'lib/injection.config.dart';

Future<String> git(List<String> args) async {
  final res = await Process.run('git', args);
  if (res.exitCode != 0) {
    stderr.writeln('git ${args.join(' ')} failed: ${res.stderr}');
    exit(2);
  }
  return (res.stdout as String).trim();
}

/// Transitive dependency closure of [entry] within lib/ and packages/.
///
/// Deleted files stay in the closure, so tests that still import a deleted
/// file remain selected. Set [followDiConfig] for tests that exercise the real
/// generated DI registrations in `lib/injection.config.dart`.
Set<String> transitiveDeps(String entry, {bool followDiConfig = false}) {
  final seen = <String>{};
  final queue = <String>[entry];
  while (queue.isNotEmpty) {
    final file = queue.removeLast();
    if (!seen.add(file)) continue;
    if (!File(file).existsSync()) continue;
    // A generated file is a closure member, but its imports are not
    // followed: they mirror its sources or aggregate DI metadata. Real-DI
    // composition tests opt in to traversing `lib/injection.config.dart`.
    if (isGenerated(file) &&
        !(followDiConfig && file == 'lib/injection.config.dart')) {
      continue;
    }
    final dir = File(file).parent.path;
    final directiveRe = RegExp(
      r'^\s*(?:import|export|part)\s+[^;]*;',
      multiLine: true,
    );
    final uriRe = RegExp(r"""['"]([^'"]+\.dart)['"]""");
    for (final directive in directiveRe.allMatches(
      File(file).readAsStringSync(),
    )) {
      // A directive lists every URI a conditional import/export can select.
      for (final uri in uriRe.allMatches(directive.group(0)!)) {
        for (final path in resolveSpec(uri.group(1)!, dir)) {
          if (!path.contains('/.dart_tool/')) {
            queue.add(path);
          }
        }
      }
    }
  }
  return seen;
}

/// Resolves one import/export/part URI to repo paths.
///
/// `package:<pkg>/...` maps to `packages/<pkg>/lib/...` for any workspace
/// package, `package:foodsavr/...` maps to `lib/...`, and an external package
/// maps to nothing rather than falling back to `lib/`.
List<String> resolveSpec(String spec, String dir) {
  if (spec.startsWith('dart:')) return const [];
  if (spec.startsWith('package:')) {
    final rest = spec.substring('package:'.length);
    final slash = rest.indexOf('/');
    if (slash < 0) return const [];
    final package = rest.substring(0, slash);
    final path = rest.substring(slash + 1);
    if (package == 'foodsavr') return ['lib/$path'];
    final lib = 'packages/$package/lib';
    return Directory(lib).existsSync() ? ['$lib/$path'] : const [];
  }
  final path = Uri.file('$dir/$spec').normalizePath().toFilePath();
  return [path.replaceAll(RegExp(r'/lib/lib/'), '/lib/')];
}

/// Tests that a non-Dart contract, schema or fixture edit affects.
///
/// Dart changes are selected by their import closure; these edits are data
/// files, so they are mapped explicitly (goldens to their suite, the domain
/// registry and schemas to the validating tests, translations to the
/// Widgetbook suite, `design/WIDGETS.md` to the catalog inventory test, and
/// other fixtures to the tests that mention them).
Set<String> fixtureTests(Set<String> changed, List<String> testFiles) {
  final selected = <String>{};

  void addUnder(String directory) {
    for (final test in testFiles) {
      if (test == directory || test.startsWith('$directory/')) {
        selected.add(test);
      }
    }
  }

  for (final file in changed) {
    if (file.startsWith('test/contracts/')) addUnder('test/contracts');
    if (file == 'specs/registries/domains.yaml' ||
        file.startsWith('specs/schemas/')) {
      selected.add('test/scripts/domains_registry_test.dart');
      selected.add('test/constants/legal_docs_test.dart');
    }
    if (file.startsWith('assets/translations/') && file.endsWith('.json')) {
      addUnder('test/widgetbook');
    }
    if (file == 'design/WIDGETS.md') {
      selected.add('test/widgetbook/catalog_coverage_test.dart');
    }
  }

  for (final file in changed) {
    if (!file.startsWith('test/') || file.endsWith('_test.dart')) continue;
    final name = file.split('/').last;
    for (final test in testFiles) {
      final source = File(test).readAsStringSync();
      if (source.contains(file) || source.contains(name)) selected.add(test);
    }
  }

  selected.removeWhere((test) => !File(test).existsSync());
  return selected;
}

void main(List<String> args) async {
  final forceAll = args.contains('--all');
  var baseRef = Platform.environment['BASE_REF'];
  if (baseRef == null) {
    final hasDevelop =
        (await Process.run('git', [
          'rev-parse',
          '--verify',
          'origin/develop',
        ])).exitCode ==
        0;
    baseRef = hasDevelop ? 'origin/develop' : 'origin/release';
  }

  // Escape hatch: manual or self-scope change forces the full suite.
  if (forceAll) {
    stdout.writeln('reason=forced full run');
    stdout.writeln('files=ALL');
    return;
  }

  final changed = (await git([
    'diff',
    '--name-only',
    baseRef.isNotEmpty ? '$baseRef...HEAD' : 'HEAD',
  ])).split('\n').where((l) => l.trim().isNotEmpty).toSet();

  // A pubspec.yaml diff that only rewrites the `version:` line is the merge-time
  // bump, not a change this selector must react to (#1167).
  if (changed.contains('pubspec.yaml')) {
    final pubspecDiff = await git([
      'diff',
      '--unified=0',
      baseRef.isNotEmpty ? '$baseRef...HEAD' : 'HEAD',
      '--',
      'pubspec.yaml',
    ]);
    if (isVersionOnlyPubspecDiff(pubspecDiff)) {
      changed.remove('pubspec.yaml');
    }
  }

  if (changed.any(selfScope.contains)) {
    stdout.writeln('reason=selection machinery changed; full run');
    stdout.writeln('files=ALL');
    return;
  }

  final changedDart = changed.where((c) => c.endsWith('.dart')).toSet();
  final corePackageChanged = changed.any(corePackageInputs.contains);
  final domainPackageChanged = changed.any(domainPackageInputs.contains);
  final cliPackageChanged = changed.any(cliPackageInputs.contains);
  final deployPackageChanged = changed.any(deployPackageInputs.contains);

  // Relational selection: every test whose transitive import closure
  // intersects the changed files is affected.
  final testFiles = [
    for (final root in testRoots)
      if (Directory(root).existsSync())
        ...Directory(root)
            .listSync(recursive: true)
            .whereType<File>()
            .map((f) => f.path)
            .where((p) => p.endsWith('_test.dart')),
  ];

  // Contract, schema and fixture edits are data: their tests are mapped
  // explicitly instead of by import closure.
  final fixtureAffected = fixtureTests(changed, testFiles);
  if (changedDart.isEmpty &&
      !corePackageChanged &&
      !domainPackageChanged &&
      !cliPackageChanged &&
      !deployPackageChanged &&
      fixtureAffected.isEmpty) {
    // Nothing code-related changed; still pin core workflows (cheap, vital).
    stdout.writeln('reason=no dart changes; core workflow pin only');
    stdout.writeln('files=${coreWorkflows.join(' ')}');
    return;
  }

  final affected = <String>{...coreWorkflows, ...fixtureAffected};
  // Any change under integration_test/ selects its suites: the consolidated
  // entrypoint (all_tests.dart) is not a _test.dart file, so the import
  // closure alone would miss edits to it.
  if (changed.any((c) => c.startsWith('integration_test/'))) {
    for (final test in testFiles) {
      if (test.startsWith('integration_test/')) affected.add(test);
    }
  }
  for (final test in testFiles) {
    final norm = test.startsWith('./') ? test.substring(2) : test;
    if (coreWorkflows.contains(norm)) continue;
    if (corePackageChanged && norm.startsWith('packages/core/')) {
      affected.add(norm);
    } else if (domainPackageChanged && norm.startsWith('packages/domain/')) {
      affected.add(norm);
    } else if (cliPackageChanged && norm.startsWith('packages/foodsavr_cli/')) {
      affected.add(norm);
    } else if (deployPackageChanged &&
        norm.startsWith('packages/foodsavr_deploy/')) {
      affected.add(norm);
    } else if (transitiveDeps(
      norm,
      followDiConfig: diCompositionTests.contains(norm),
    ).any(changedDart.contains)) {
      affected.add(norm);
    }
  }

  // Spec/infra changes (docs, workflows other than self-scope) don't expand
  // the slice; core workflows still run.
  stdout.writeln('reason=relational selection + core workflow pin');
  stdout.writeln('files=${affected.join(' ')}');
  _writeDebug(
    jsonEncode({'changed': changed.toList(), 'selected': affected.toList()}),
  );
}

void _writeDebug(String json) {
  final path = Platform.environment['GITHUB_STEP_SUMMARY'];
  if (path != null) {
    File(path).writeAsStringSync(
      '### Test selection (ADR 0002)\n```json\n$json\n```\n',
      mode: FileMode.append,
    );
  }
}
