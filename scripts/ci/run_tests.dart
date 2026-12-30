// Test runner implementing ADR 0002's hash-based caching:
// runs the selected slice (SELECTED_FILES or ALL when FORCE_ALL), skipping
// any test whose per-test input hash matches a previously green run.
// Hash = test file + transitive imports (via select_tests.dart closure) +
// fixture inputs that select the test (Widgetbook translations, WIDGETS.md) +
// flutter/dart SDK version, stored in .test-hashes/<sanitized>.json.
import 'dart:convert';
import 'dart:io';

String get selected => Platform.environment['SELECTED_FILES'] ?? 'ALL';
bool get forceAll => Platform.environment['FORCE_ALL'] == 'true';
const hashDir = '.test-hashes';
const corePackageDir = 'packages/core';
const domainPackageDir = 'packages/domain';
const cliPackageDir = 'packages/foodsavr_cli';
const deployPackageDir = 'packages/foodsavr_deploy';
const testRoots = <String>[
  'test',
  '$corePackageDir/test',
  '$domainPackageDir/test',
  '$cliPackageDir/test',
  'integration_test',
  '$deployPackageDir/test',
];
const corePackageInputs = <String>[
  '$corePackageDir/pubspec.yaml',
  '$corePackageDir/analysis_options.yaml',
  '$corePackageDir/pubspec.lock',
];
const domainPackageInputs = <String>[
  '$domainPackageDir/pubspec.yaml',
  '$domainPackageDir/analysis_options.yaml',
  '$domainPackageDir/pubspec.lock',
];
const cliPackageInputs = <String>[
  '$cliPackageDir/pubspec.yaml',
  '$cliPackageDir/analysis_options.yaml',
  '$cliPackageDir/pubspec.lock',
];
const deployPackageInputs = <String>[
  '$deployPackageDir/pubspec.yaml',
  '$deployPackageDir/analysis_options.yaml',
  '$deployPackageDir/pubspec.lock',
];

Set<String> transitiveDeps(String entry) {
  final seen = <String>{};
  final queue = <String>[entry];
  final importRe = RegExp(r"""(?:import|export|part)\s+['"]([^'"]+)['"]""");
  final condRe = RegExp(
    r"""^\s*['"]([^'"]+)['"]\s+if\s*\(.*?\)\s*['"]([^'"]+)['"]""",
  );
  while (queue.isNotEmpty) {
    final file = queue.removeLast();
    if (!seen.add(file)) continue;
    if (!File(file).existsSync()) continue;
    for (final match in importRe.allMatches(File(file).readAsStringSync())) {
      final specs = <String>[match.group(1)!];
      while (specs.isNotEmpty) {
        final spec = specs.removeLast();
        if (spec.startsWith('dart:')) continue;
        final cond = condRe.firstMatch(spec);
        if (cond != null) {
          specs
            ..add(cond.group(1)!)
            ..add(cond.group(2)!);
          continue;
        }
        String path;
        if (spec.startsWith('package:')) {
          final rest = spec.substring('package:'.length);
          final slash = rest.indexOf('/');
          if (slash < 0) {
            path = '';
          } else {
            final package = rest.substring(0, slash);
            final tail = rest.substring(slash + 1);
            final lib = 'packages/$package/lib';
            path = package == 'foodsavr'
                ? 'lib/$tail'
                : Directory(lib).existsSync()
                ? '$lib/$tail'
                : '';
          }
        } else {
          final base = File(file).parent.path;
          final candidate = Uri.file(
            '$base/$spec',
          ).normalizePath().toFilePath();
          path = File(candidate).existsSync() ? candidate : '';
        }
        if (path.isNotEmpty &&
            File(path).existsSync() &&
            !path.contains('.dart_tool')) {
          queue.add(path);
        }
      }
    }
  }
  return seen;
}

/// Non-Dart files that select a test and must therefore invalidate its hash.
List<String> fixtureHashInputs(String test) {
  final inputs = <String>[];
  if (test.startsWith('test/widgetbook/')) {
    final translations = Directory('assets/translations');
    if (translations.existsSync()) {
      for (final file in translations.listSync()) {
        if (file is File && file.path.endsWith('.json')) {
          inputs.add('assets/translations/${file.uri.pathSegments.last}');
        }
      }
    }
  }
  if (test == 'test/widgetbook/catalog_coverage_test.dart' &&
      File('design/WIDGETS.md').existsSync()) {
    inputs.add('design/WIDGETS.md');
  }
  return inputs;
}

Future<String> hashOf(String test) async {
  final deps = transitiveDeps(test).toList();
  // Package tests also depend on the package manifest and lints, which select
  // them (select_tests.dart) and must therefore invalidate cached-green runs.
  if (test.startsWith('$corePackageDir/')) {
    for (final input in corePackageInputs) {
      if (File(input).existsSync()) deps.add(input);
    }
  }
  if (test.startsWith('$domainPackageDir/')) {
    for (final input in domainPackageInputs) {
      if (File(input).existsSync()) deps.add(input);
    }
  }
  if (test.startsWith('$cliPackageDir/')) {
    for (final input in cliPackageInputs) {
      if (File(input).existsSync()) deps.add(input);
    }
  }
  if (test.startsWith('$deployPackageDir/')) {
    for (final input in deployPackageInputs) {
      if (File(input).existsSync()) deps.add(input);
    }
  }
  deps.addAll(fixtureHashInputs(test));
  deps.sort();
  final sink = StringBuffer();
  for (final dep in deps) {
    sink.write(dep);
    sink.write(await File(dep).readAsString());
  }
  sink.write(Platform.version);
  final digest = await _sha256(sink.toString());
  return digest;
}

Future<String> _sha256(String data) async {
  final tmp = File('.tmp-hash-input');
  await tmp.writeAsString(data, flush: true);
  final res = await Process.run('sha256sum', ['.tmp-hash-input']);
  tmp.deleteSync();
  return (res.stdout as String).split(' ').first.trim();
}

Future<void> main() async {
  Directory(hashDir).createSync(recursive: true);
  final isAll = forceAll || selected == 'ALL';
  List<String> tests;
  if (isAll) {
    tests = [
      for (final root in testRoots)
        if (Directory(root).existsSync())
          ...Directory(root)
              .listSync(recursive: true)
              .whereType<File>()
              .map((f) => f.path)
              .where((p) => p.endsWith('_test.dart')),
    ];
  } else {
    tests = selected.split(' ').where((t) => t.trim().isNotEmpty).toList();
  }

  final toRun = <String>[];
  final cachedGreen = <String>[];
  for (final test in tests) {
    final norm = test.startsWith('./') ? test.substring(2) : test;
    if (!File(norm).existsSync()) {
      stderr.writeln('selected test not found: $norm');
      exit(2);
    }
    final hash = await hashOf(norm);
    final marker = File('$hashDir/$hash.green');
    if (!isAll && marker.existsSync()) {
      cachedGreen.add(norm);
    } else {
      toRun.add(norm);
    }
  }

  stdout.writeln(
    'ADR 0002 runner: ${toRun.length} to run, '
    '${cachedGreen.length} cached-green skipped, '
    '${tests.length} total selected.',
  );

  int exitCode = 0;
  if (toRun.isEmpty) {
    stdout.writeln('All selected tests are cached green.');
    stdout.writeln(
      'No coverage report generated; Codecov upload will be skipped.',
    );
    return;
  }

  final core = toRun.where((t) => t.startsWith('$corePackageDir/')).toList();
  final domain = toRun
      .where((t) => t.startsWith('$domainPackageDir/'))
      .toList();
  final cli = toRun.where((t) => t.startsWith('$cliPackageDir/')).toList();
  final deploy = toRun
      .where((t) => t.startsWith('$deployPackageDir/'))
      .toList();
  final rest = toRun
      .where(
        (t) =>
            !core.contains(t) &&
            !domain.contains(t) &&
            !cli.contains(t) &&
            !deploy.contains(t),
      )
      .toList();
  final unit = rest.where((t) => !t.startsWith('integration_test')).toList();
  final integration = rest
      .where((t) => t.startsWith('integration_test'))
      .toList();
  final ran = <String>[];
  if (core.isNotEmpty) {
    exitCode = await _runPackage(corePackageDir, core);
    ran.addAll(core);
  }
  if (exitCode == 0 && domain.isNotEmpty) {
    exitCode = await _runPackage(domainPackageDir, domain);
    ran.addAll(domain);
  }
  if (exitCode == 0 && cli.isNotEmpty) {
    exitCode = await _runPackage(cliPackageDir, cli);
    ran.addAll(cli);
  }
  if (exitCode == 0 && deploy.isNotEmpty) {
    exitCode = await _runPackage(deployPackageDir, deploy);
    ran.addAll(deploy);
  }
  if (exitCode == 0 && unit.isNotEmpty) {
    exitCode = await _runFlutter(unit);
    ran.addAll(unit);
  }
  if (exitCode == 0 && integration.isNotEmpty) {
    if (await _emulatorsReachable()) {
      exitCode = await _runFlutter(integration);
      ran.addAll(integration);
    } else {
      // Not a pass and not cached green: the suites need the emulators, which
      // only the Android smoke job (and a local `./foodsavr run emulators start`)
      // provides. They run there, on PRs too.
      stdout.writeln(
        'Skipping ${integration.length} integration test(s), no Firebase '
        'emulators on localhost (Auth 4337, Firestore 8737): '
        '${integration.join(' ')}',
      );
    }
  }
  if (exitCode != 0) {
    exit(exitCode);
  }
  for (final test in ran) {
    final hash = await hashOf(test);
    File('$hashDir/$hash.green').writeAsStringSync(
      jsonEncode({
        'test': test,
        'sha': hash,
        'ts': DateTime.now().toIso8601String(),
      }),
    );
  }
}

Future<int> _runFlutter(List<String> tests) async {
  final res = await Process.run('flutter', [
    'test',
    '--no-pub',
    '--coverage',
    ...tests,
  ], runInShell: true);
  stdout.write(res.stdout);
  stderr.write(res.stderr);
  return res.exitCode;
}

/// Runs a standalone pure-Dart package's tests with `dart test` inside the
/// package, after `dart pub get` (the package has its own dependencies).
Future<int> _runPackage(String packageDir, List<String> tests) async {
  final relative = [for (final t in tests) t.substring('$packageDir/'.length)];
  var res = await Process.run(
    'dart',
    ['pub', 'get'],
    workingDirectory: packageDir,
    runInShell: true,
  );
  if (res.exitCode == 0) {
    res = await Process.run(
      'dart',
      ['test', ...relative],
      workingDirectory: packageDir,
      runInShell: true,
    );
  }
  stdout.write(res.stdout);
  stderr.write(res.stderr);
  return res.exitCode;
}

/// Whether the Firebase emulators answer on the app's ports (the same
/// Auth 4337 / Firestore 8737 that test/constants/emulator_ports_test.dart
/// pins). The integration_test suites drive them over localhost.
Future<bool> _emulatorsReachable() async {
  for (final port in const [4337, 8737]) {
    try {
      final socket = await Socket.connect(
        'localhost',
        port,
        timeout: const Duration(seconds: 1),
      );
      socket.destroy();
    } on Exception {
      return false;
    }
  }
  return true;
}
