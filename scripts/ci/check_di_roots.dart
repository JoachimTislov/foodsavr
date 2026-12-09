// Keeps service-locator lookups in the composition roots (#593).
//
// Only the composition roots and the DI wiring may call `getIt`; everything
// else receives its dependencies through its constructor or parameters.
// Files that still call it are listed with their call count in
// scripts/ci/di_roots_baseline.txt. The baseline only shrinks: a new file or
// a higher count fails, and so does an entry that is lower than listed, so a
// fix updates the baseline in the same change.
//
// Run with `dart run scripts/ci/check_di_roots.dart`; pass `--update` to
// rewrite the baseline after removing calls.
import 'dart:io';

const baselinePath = 'scripts/ci/di_roots_baseline.txt';

/// Composition roots and DI wiring, as path prefixes or exact paths.
const roots = [
  'lib/main.dart',
  'lib/app/',
  'lib/domains/',
  'lib/views/',
  'lib/routes/routes.dart',
  'lib/injection.dart',
  'lib/injection.config.dart',
  'lib/service_locator.dart',
  'lib/register_module.dart',
  'lib/di/',
];

final call = RegExp(r'\bgetIt\b');

bool isRoot(String path) => roots.any(
  (root) => root.endsWith('/') ? path.startsWith(root) : path == root,
);

int countCalls(String source) {
  var count = 0;
  for (final line in source.split('\n')) {
    final code = line.split('//').first;
    if (code.trimLeft().startsWith('import ') ||
        code.trimLeft().startsWith('export ')) {
      continue;
    }
    count += call.allMatches(code).length;
  }
  return count;
}

Map<String, int> scan() {
  final found = <String, int>{};
  final files =
      Directory('lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));
  for (final file in files) {
    final path = file.path.replaceAll(r'\', '/');
    if (isRoot(path)) continue;
    final count = countCalls(file.readAsStringSync());
    if (count > 0) found[path] = count;
  }
  return found;
}

Map<String, int> readBaseline() {
  final file = File(baselinePath);
  if (!file.existsSync()) return {};
  final entries = <String, int>{};
  for (final line in file.readAsLinesSync()) {
    final trimmed = line.trim();
    if (trimmed.isEmpty || trimmed.startsWith('#')) continue;
    final parts = trimmed.split(RegExp(r'\s+'));
    entries[parts[1]] = int.parse(parts[0]);
  }
  return entries;
}

void writeBaseline(Map<String, int> found) {
  final lines = [
    '# getIt calls outside the composition roots (#593); only shrinks.',
    '# Regenerate with: dart run scripts/ci/check_di_roots.dart --update',
    for (final entry in found.entries) '${entry.value} ${entry.key}',
  ];
  File(baselinePath).writeAsStringSync('${lines.join('\n')}\n');
}

void main(List<String> args) {
  final found = scan();
  if (args.contains('--update')) {
    final first = !File(baselinePath).existsSync();
    final baseline = readBaseline();
    final grown = found.entries.where(
      (e) => !first && e.value > (baseline[e.key] ?? 0),
    );
    if (grown.isNotEmpty) {
      for (final e in grown) {
        stderr.writeln('DI-ROOTS FAIL: ${e.key} has ${e.value} getIt calls');
      }
      stderr.writeln('--update only shrinks the baseline.');
      exit(1);
    }
    writeBaseline(found);
    stdout.writeln('DI-ROOTS: baseline has ${found.length} files.');
    return;
  }

  final baseline = readBaseline();
  var failures = 0;
  for (final e in found.entries) {
    final allowed = baseline[e.key] ?? 0;
    if (e.value > allowed) {
      stderr.writeln(
        'DI-ROOTS FAIL: ${e.key} calls getIt ${e.value}x (allowed $allowed). '
        'Inject the dependency through the constructor and resolve it in the '
        'view, main.dart, or routes.dart.',
      );
      failures++;
    }
  }
  for (final e in baseline.entries) {
    final now = found[e.key] ?? 0;
    if (now < e.value) {
      stderr.writeln(
        'DI-ROOTS FAIL: ${e.key} is down to $now getIt calls; '
        'run `dart run scripts/ci/check_di_roots.dart --update`.',
      );
      failures++;
    }
  }
  if (failures > 0) exit(1);
  stdout.writeln('DI-ROOTS OK: ${found.length} files left in the baseline.');
}
