// Keeps service-locator lookups in the composition roots (#593) and every DI
// registration wired to a caller reachable from one (#962).
//
// Only the composition roots and the DI wiring may call `getIt`; everything
// else receives its dependencies through its constructor or parameters.
// Files that still call it are listed with their call count in
// scripts/ci/di_roots_baseline.txt. The baseline only shrinks: a new file or
// a higher count fails, and so does an entry that is lower than listed, so a
// fix updates the baseline in the same change.
//
// Registration itself lives in injectable annotations and `@module` providers,
// which the import-closure gate cannot see on its own because the generated
// `lib/injection.config.dart` is gitignored. So this checker reads the
// annotations from source and requires every registered type to be referenced
// by a file reachable from a composition root (through the same import
// closure the test selection uses). A registration with no such caller is
// listed as `unwired <Type> <reason>` in the baseline; a new unwired
// registration fails, a baselined entry without a reason fails, and an entry
// whose type is wired again fails, so that list only shrinks too.
//
// Run with `dart run scripts/ci/check_di_roots.dart`; pass `--update` to
// rewrite the baseline after removing calls or wiring a registration.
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

/// The DI wiring itself: it registers and resolves the graph. The generated
/// config is excluded entirely (it references every registration
/// mechanically); the hand-written files are import-closure edges and count
/// as callers through `getIt<T>` lookups only.
const wiring = [
  'lib/injection.dart',
  'lib/injection.config.dart',
  'lib/service_locator.dart',
  'lib/register_module.dart',
  'lib/di/',
];

/// Build outputs are excluded: their imports mirror the sources they were
/// generated from (all gitignored), so they never extend the closure.
bool isGenerated(String path) =>
    path.endsWith('.g.dart') ||
    path.endsWith('.freezed.dart') ||
    path == 'lib/injection.config.dart';

bool isRoot(String path) => roots.any(
  (root) => root.endsWith('/') ? path.startsWith(root) : path == root,
);

bool isWiring(String path) =>
    wiring.any((w) => w.endsWith('/') ? path.startsWith(w) : path == w);

final call = RegExp(r'\bgetIt\b');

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

List<File> libFiles() {
  return Directory('lib')
      .listSync(recursive: true)
      .whereType<File>()
      .where((f) => f.path.endsWith('.dart'))
      .toList()
    ..sort((a, b) => a.path.compareTo(b.path));
}

List<File> packageLibFiles() {
  final dir = Directory('packages');
  if (!dir.existsSync()) return const [];
  final out = <File>[];
  for (final pkg in dir.listSync().whereType<Directory>()) {
    final lib = Directory('${pkg.path}/lib');
    if (!lib.existsSync()) continue;
    for (final entity in lib.listSync(recursive: true)) {
      if (entity is File && entity.path.endsWith('.dart')) {
        out.add(entity);
      }
    }
  }
  out.sort((a, b) => a.path.compareTo(b.path));
  return out;
}

Map<String, int> scan(List<File> files) {
  final found = <String, int>{};
  for (final file in files) {
    final path = file.path.replaceAll(r'\', '/');
    if (isRoot(path)) continue;
    final count = countCalls(file.readAsStringSync());
    if (count > 0) found[path] = count;
  }
  return found;
}

/// Strips line and block comments so doc references do not count as callers.
String stripComments(String source) {
  final out = StringBuffer();
  var i = 0;
  while (i < source.length) {
    final two = i + 1 < source.length ? source.substring(i, i + 2) : '';
    if (two == '//') {
      final nl = source.indexOf('\n', i);
      i = nl < 0 ? source.length : nl;
    } else if (two == '/*') {
      final end = source.indexOf('*/', i + 2);
      out.write(' ');
      i = end < 0 ? source.length : end + 2;
    } else {
      out.write(source[i]);
      i++;
    }
  }
  return out.toString();
}

/// A DI registration found in source: the injectable annotations and the
/// `@module` providers are git-visible even though the generated config is
/// not, so the gate reads them here.
class Registration {
  const Registration(this.type, this.file);

  final String type;
  final String file;
}

const _ann =
    r'@(?:injectable|Injectable|lazySingleton|LazySingleton|singleton|Singleton|factory|Factory)\b\s*(\(([^()]*)\))?';
const _stack = r'(?:\s*@\w+(?:\([^()]*\))?)*';
final _classDecl = RegExp(
  '$_ann$_stack\\s*(?:abstract\\s+)?(?:class|mixin|enum)\\s+([A-Za-z_]\\w*)',
);
final _providerDecl = RegExp(
  '$_ann$_stack\\s*(?:Future\\s*<\\s*([A-Za-z_]\\w*)\\s*>|([A-Za-z_]\\w*))'
  '\\s*(?:<[^;{}()]*>)?\\s+(?:get\\s+)?[A-Za-z_]\\w*\\s*(?:\\(|=>|;|\\{)',
);
final _asTarget = RegExp(r'\bas\s*:\s*([A-Za-z_]\w*)');
final _explicitRegister = RegExp(
  r'\bgetIt\s*\.\s*register\w*\s*<\s*([A-Za-z_]\w*)',
);
final _isModule = RegExp(r'@module\b');
final _upper = RegExp(r'^[A-Z]');
const _primitives = {'String', 'Object', 'Null', 'Future', 'dynamic'};

String? serviceType(String? args, String fallback) {
  final as = args == null ? null : _asTarget.firstMatch(args)?.group(1);
  final type = as ?? fallback;
  if (!_upper.hasMatch(type) || _primitives.contains(type)) return null;
  return type;
}

List<Registration> scanRegistrations(List<File> files) {
  final found = <String, Registration>{};
  void add(String? type, String path) {
    if (type != null && !found.containsKey(type)) {
      found[type] = Registration(type, path);
    }
  }

  for (final file in files) {
    final path = file.path.replaceAll(r'\', '/');
    if (isGenerated(path)) continue;
    final source = stripComments(file.readAsStringSync());
    for (final m in _classDecl.allMatches(source)) {
      add(serviceType(m.group(2), m.group(3)!), path);
    }
    if (_isModule.hasMatch(source)) {
      for (final m in _providerDecl.allMatches(source)) {
        add(serviceType(m.group(2), m.group(3) ?? m.group(4) ?? ''), path);
      }
    }
    if (isWiring(path)) {
      for (final m in _explicitRegister.allMatches(source)) {
        add(m.group(1), path);
      }
    }
  }
  final list = found.values.toList()..sort((a, b) => a.type.compareTo(b.type));
  return list;
}

final _directive = RegExp(
  r'^\s*(?:import|export|part)\s+[^;]*;',
  multiLine: true,
);
final _uri = RegExp(r"""['"]([^'"]+\.dart)['"]""");

/// Resolves one import/export/part URI to a repo path, like select_tests.dart.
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

/// Files reachable from the composition roots (the `roots` minus the DI
/// wiring) through the same import closure the test selection uses, plus the
/// DI wiring itself: `main.dart` imports it, and the generated
/// `lib/injection.config.dart` (gitignored, so approximated here by the
/// registration annotations) imports every registered class.
Set<String> reachableFromRoots(
  List<File> files,
  List<Registration> registrations,
) {
  bool seed(String path) =>
      !isWiring(path) &&
      !isGenerated(path) &&
      (path == 'lib/main.dart' ||
          path == 'lib/routes/routes.dart' ||
          path.startsWith('lib/app/') ||
          path.startsWith('lib/domains/') ||
          path.startsWith('lib/views/'));

  final byPath = {for (final f in files) f.path.replaceAll(r'\', '/'): f};
  final seen = <String>{};
  final queue = <String>[
    for (final path in byPath.keys)
      if (seed(path)) path,
    for (final r in registrations) r.file,
  ];
  while (queue.isNotEmpty) {
    final path = queue.removeLast();
    if (!seen.add(path)) continue;
    final file = byPath[path];
    if (file == null) continue;
    final dir = file.parent.path.replaceAll(r'\', '/');
    for (final directive in _directive.allMatches(file.readAsStringSync())) {
      for (final uri in _uri.allMatches(directive.group(0)!)) {
        for (final resolved in resolveSpec(uri.group(1)!, dir)) {
          if ((resolved.startsWith('lib/') ||
                  resolved.startsWith('packages/')) &&
              !resolved.contains('/.dart_tool/') &&
              !isGenerated(resolved)) {
            queue.add(resolved);
          }
        }
      }
    }
  }
  return seen;
}

/// Whether [code] (already comment-stripped) references [type] in a consuming
/// position: a `getIt<T>` lookup, a typed field or parameter, a cast. The
/// declaration of the type itself and `implements`/`extends`/`with` clauses do
/// not count.
bool mentions(String code, String type) {
  if (!code.contains(type)) return false;
  final t = RegExp.escape(type);
  var cleaned = code.replaceAll(
    RegExp(
      '\\b(?:(?:abstract|interface|base|final|sealed|mixin)\\s+)*'
      '(?:class|mixin|enum|extension|typedef)\\s+$t\\b',
    ),
    ' ',
  );
  cleaned = cleaned.replaceAll(
    RegExp(r'\b(?:implements|extends|with)\s+[^;{\n]*'),
    ' ',
  );
  final re = RegExp('\\b$t\\b');
  for (final line in cleaned.split('\n')) {
    final trimmed = line.trimLeft();
    if (trimmed.startsWith('import ') ||
        trimmed.startsWith('export ') ||
        trimmed.startsWith('part ')) {
      continue;
    }
    if (re.hasMatch(line)) return true;
  }
  return false;
}

/// Whether [code] resolves [type] through the service locator. The hand-written
/// wiring files count only through this lookup: their provider declarations
/// would otherwise reference every type they register.
bool lookup(String code, String type) => RegExp(
  '\\bgetIt(?:\\.\\w+)?\\s*<\\s*${RegExp.escape(type)}\\b',
).hasMatch(code);

/// Strips injectable annotations (`@lazySingleton`, `@LazySingleton(as: T)`,
/// ...) so a registration's own file does not count its annotation as a
/// caller. Constructor params and field declarations in the same file still
/// count: a registered class that another registered class in the same file
/// takes through its constructor is wired through that class.
String stripAnnotations(String source) =>
    source.replaceAll(RegExp(r'@\w+(?:\([^()]*\))?'), ' ');

/// Registered types with no caller reachable from a composition root. The
/// hand-written wiring files count as callers through `getIt<T>` lookups only;
/// the generated config is excluded because it references every registration.
/// A registration's own file is scanned with its annotations stripped, so
/// constructor-injected fields and params of sibling classes in that file
/// count as callers (#1006).
Map<String, String> unwiredRegistrations(
  List<Registration> registrations,
  Set<String> reachable,
  Map<String, String> sources,
) {
  final unwired = <String, String>{};
  for (final r in registrations) {
    var wired = false;
    for (final entry in sources.entries) {
      final path = entry.key;
      if (isGenerated(path)) continue;
      if (!reachable.contains(path)) continue;
      if (isWiring(path) && path == r.file) continue;
      final code = entry.value;
      final hit = isWiring(path)
          ? lookup(code, r.type)
          : mentions(path == r.file ? stripAnnotations(code) : code, r.type);
      if (hit) {
        wired = true;
        break;
      }
    }
    if (!wired) unwired[r.type] = r.file;
  }
  return unwired;
}

class Baseline {
  Baseline(this.calls, this.unwired);

  /// `getIt` call counts by file.
  final Map<String, int> calls;

  /// Raw `unwired <Type> <reason>` lines by type.
  final Map<String, String> unwired;
}

String reasonOf(String rawLine, String type) =>
    rawLine.substring('unwired '.length + type.length).trim();

Baseline readBaseline() {
  final file = File(baselinePath);
  if (!file.existsSync()) return Baseline({}, {});
  final calls = <String, int>{};
  final unwired = <String, String>{};
  for (final line in file.readAsLinesSync()) {
    final trimmed = line.trim();
    if (trimmed.isEmpty || trimmed.startsWith('#')) continue;
    if (trimmed.startsWith('unwired ')) {
      final rest = trimmed.substring('unwired '.length);
      final space = rest.indexOf(RegExp(r'\s'));
      final type = space < 0 ? rest : rest.substring(0, space);
      unwired[type] = trimmed;
    } else {
      final parts = trimmed.split(RegExp(r'\s+'));
      calls[parts[1]] = int.parse(parts[0]);
    }
  }
  return Baseline(calls, unwired);
}

void writeBaseline(Map<String, int> found, Map<String, String> unwired) {
  final types = unwired.keys.toList()..sort();
  final lines = [
    '# getIt calls outside the composition roots (#593); only shrinks.',
    '# Regenerate with: dart run scripts/ci/check_di_roots.dart --update',
    for (final entry in found.entries) '${entry.value} ${entry.key}',
    '',
    '# DI registrations with no caller reachable from a composition root (#962).',
    '# Format: `unwired <Type> <reason>`; the reason is required. Only shrinks.',
    for (final type in types) unwired[type]!,
  ];
  File(baselinePath).writeAsStringSync('${lines.join('\n')}\n');
}

void main(List<String> args) {
  final files = libFiles();
  final allFiles = [...files, ...packageLibFiles()];
  final found = scan(files);
  final sources = <String, String>{
    for (final f in allFiles)
      f.path.replaceAll(r'\', '/'): stripComments(f.readAsStringSync()),
  };
  final registrations = scanRegistrations(files);
  final reachable = reachableFromRoots(allFiles, registrations);
  final unwired = unwiredRegistrations(registrations, reachable, sources);
  final baseline = readBaseline();

  if (args.contains('--update')) {
    final first = !File(baselinePath).existsSync();
    final grown = found.entries.where(
      (e) => !first && e.value > (baseline.calls[e.key] ?? 0),
    );
    if (grown.isNotEmpty) {
      for (final e in grown) {
        stderr.writeln('DI-ROOTS FAIL: ${e.key} has ${e.value} getIt calls');
      }
      stderr.writeln('--update only shrinks the baseline.');
      exit(1);
    }
    final newUnwired = unwired.keys.where(
      (t) => !first && !baseline.unwired.containsKey(t),
    );
    if (newUnwired.isNotEmpty) {
      for (final t in newUnwired) {
        stderr.writeln(
          'DI-WIRING FAIL: $t is registered in ${unwired[t]} with no caller '
          'reachable from a composition root and is not baselined',
        );
      }
      stderr.writeln(
        '--update only shrinks the baseline; add `unwired <Type> <reason>` '
        'to $baselinePath by hand.',
      );
      exit(1);
    }
    final kept = <String, String>{
      for (final t in (first ? unwired.keys : baseline.unwired.keys))
        if (unwired.containsKey(t))
          t: first ? 'unwired $t' : baseline.unwired[t]!,
    };
    writeBaseline(found, kept);
    stdout.writeln(
      'DI-ROOTS: baseline has ${found.length} files, '
      '${kept.length} unwired registrations.',
    );
    return;
  }

  var failures = 0;
  for (final e in found.entries) {
    final allowed = baseline.calls[e.key] ?? 0;
    if (e.value > allowed) {
      stderr.writeln(
        'DI-ROOTS FAIL: ${e.key} calls getIt ${e.value}x (allowed $allowed). '
        'Inject the dependency through the constructor and resolve it in the '
        'view, main.dart, or routes.dart.',
      );
      failures++;
    }
  }
  for (final e in baseline.calls.entries) {
    final now = found[e.key] ?? 0;
    if (now < e.value) {
      stderr.writeln(
        'DI-ROOTS FAIL: ${e.key} is down to $now getIt calls; '
        'run `dart run scripts/ci/check_di_roots.dart --update`.',
      );
      failures++;
    }
  }
  for (final t in unwired.keys) {
    final raw = baseline.unwired[t];
    if (raw == null) {
      stderr.writeln(
        'DI-WIRING FAIL: $t is registered in ${unwired[t]} but nothing '
        'reachable from a composition root references it. Wire a caller, '
        'remove the registration, or add `unwired $t <reason>` to '
        '$baselinePath.',
      );
      failures++;
    } else if (reasonOf(raw, t).isEmpty) {
      stderr.writeln(
        'DI-WIRING FAIL: `unwired $t` in $baselinePath needs a reason.',
      );
      failures++;
    }
  }
  for (final t in baseline.unwired.keys) {
    if (!unwired.containsKey(t)) {
      stderr.writeln(
        'DI-WIRING FAIL: $t has a caller reachable from a composition root '
        'again; run `dart run scripts/ci/check_di_roots.dart --update`.',
      );
      failures++;
    }
  }
  if (failures > 0) exit(1);
  stdout.writeln('DI-ROOTS OK: ${found.length} files left in the baseline.');
  stdout.writeln(
    'DI-WIRING OK: ${registrations.length - unwired.length} of '
    '${registrations.length} registrations wired, '
    '${baseline.unwired.length} baselined.',
  );
}
