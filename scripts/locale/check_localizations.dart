import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'literal_text.dart';
import 'plural_translation_keys.dart';

// understand with: ./regex-cheatsheet.md
final _trMethodRegex = RegExp(r'''['"]([^'"]+)['"]\s*\.tr(?:With)?''');
final _trFunctionRegex = RegExp(r'''tr\(['"]([^'"]+)['"]''');

Set<String> _flattenKeys(Map<String, dynamic> map, [String prefix = '']) {
  final keys = <String>{};
  map.forEach((key, value) {
    final fullKey = prefix.isEmpty ? key : '$prefix.$key';
    if (value is Map<String, dynamic>) {
      keys.addAll(_flattenKeys(value, fullKey));
    } else {
      keys.add(fullKey);
    }
  });
  return keys;
}

Set<String> _extractUsedKeys(
  List<String> sourceDirs,
  List<String> ignorePaths,
) {
  final usedKeys = <String>{};
  final repoRoot = Directory.current.path;
  for (final dirName in sourceDirs) {
    final dir = Directory('$repoRoot/$dirName');
    if (!dir.existsSync()) continue;

    for (final entity in dir.listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;

      final relativePath = p.relative(entity.path, from: repoRoot);
      bool shouldIgnore = false;
      for (final ignorePath in ignorePaths) {
        if (p.isWithin(ignorePath, relativePath) ||
            p.equals(ignorePath, relativePath)) {
          shouldIgnore = true;
          break;
        }
      }
      if (shouldIgnore) continue;

      final content = entity.readAsStringSync();
      usedKeys.addAll(pluralTranslationKeys(content));
      for (final match in _trMethodRegex.allMatches(content)) {
        usedKeys.add(match.group(1)!);
      }
      for (final match in _trFunctionRegex.allMatches(content)) {
        usedKeys.add(match.group(1)!);
      }
    }
  }
  return usedKeys;
}

List<String> _findLiteralText() {
  final repoRoot = Directory.current.path;
  final findings = <String>[];
  for (final dirName in literalTextDirs) {
    final dir = Directory('$repoRoot/$dirName');
    if (!dir.existsSync()) continue;
    final files =
        dir
            .listSync(recursive: true)
            .whereType<File>()
            .where((f) => f.path.endsWith('.dart'))
            .toList()
          ..sort((a, b) => a.path.compareTo(b.path));
    for (final file in files) {
      final relativePath = p.relative(file.path, from: repoRoot);
      for (final literal in findLiteralText(file.readAsStringSync())) {
        findings.add('$relativePath:$literal');
      }
    }
  }
  return findings;
}

List<File> _getLocaleFiles(Directory localeDir) {
  if (!localeDir.existsSync()) return [];
  return localeDir
      .listSync()
      .whereType<File>()
      .where((f) => f.path.endsWith('.json'))
      .toList()
    ..sort((a, b) => a.path.compareTo(b.path));
}

void main() {
  final sourceDirs = ['lib', 'integration_test', 'test'];
  final ignorePaths = [
    p.normalize('test/scripts/'),
  ]; // Ignore tool tests as they use dummy keys
  final repoRoot = Directory.current.path;
  final localeDir = Directory('$repoRoot/assets/translations');

  _handleValidate(sourceDirs, ignorePaths, localeDir);
}

void _handleValidate(
  List<String> sourceDirs,
  List<String> ignorePaths,
  Directory localeDir,
) {
  final usedKeys = _extractUsedKeys(sourceDirs, ignorePaths);
  final localeFiles = _getLocaleFiles(localeDir);

  if (localeFiles.isEmpty) {
    stderr.writeln('No locale JSON files found in ${localeDir.path}');
    exit(1);
  }

  var hasIssues = false;
  final allLocaleKeys = <String, Set<String>>{};
  final unionOfAllKeys = <String>{};

  for (final file in localeFiles) {
    final fileName = file.uri.pathSegments.last;
    final map = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    final keys = _flattenKeys(map);
    allLocaleKeys[fileName] = keys;
    unionOfAllKeys.addAll(keys);

    // Top-level keys stay sorted (A1, ADR 0013), so domain key blocks append
    // without merge conflicts; nested key order is free.
    final topLevelKeys = map.keys.toList();
    for (var i = 1; i < topLevelKeys.length; i++) {
      final earlier = topLevelKeys[i - 1];
      final later = topLevelKeys[i];
      if (earlier.compareTo(later) > 0) {
        hasIssues = true;
        stdout
          ..writeln('\n[$fileName]')
          ..writeln(
            '  Top-level keys are not sorted alphabetically: '
            '"$later" must come before "$earlier".',
          )
          ..writeln(
            '  Hint: sort only the top-level keys of $fileName with a '
            'standard a.compareTo(b) order; leave nested keys as they are.',
          );
        break;
      }
    }

    final missing = usedKeys.difference(keys).toList()..sort();
    final unused = keys.difference(usedKeys).toList()..sort();

    if (missing.isNotEmpty || unused.isNotEmpty) {
      hasIssues = true;
      stdout.writeln('\n[$fileName]');
      if (missing.isNotEmpty) {
        stdout.writeln('  Missing keys from source (${missing.length}):');
        for (final key in missing) {
          stdout.writeln('    - $key');
        }
      }
      if (unused.isNotEmpty) {
        stdout.writeln('  Unused keys (${unused.length}):');
        for (final key in unused) {
          stdout.writeln('    - $key');
        }
      }
    }
  }

  final literals = _findLiteralText();
  if (literals.isNotEmpty) {
    hasIssues = true;
    stdout.writeln(
      '\nUnlocalized text literals (${literals.length}); use a translation key '
      'or mark the line with // $literalTextIgnore:',
    );
    for (final literal in literals) {
      stdout.writeln('    - $literal');
    }
  }

  // Structure consistency check
  stdout.writeln('\nChecking structure consistency across all locale files...');
  for (final entry in allLocaleKeys.entries) {
    final fileName = entry.key;
    final keys = entry.value;
    final missingFromOther = unionOfAllKeys.difference(keys).toList()..sort();
    if (missingFromOther.isNotEmpty) {
      hasIssues = true;
      stdout.writeln('  [$fileName] is missing keys present in other locales:');
      for (final key in missingFromOther) {
        stdout.writeln('    - $key');
      }
    }
  }

  if (hasIssues) {
    stderr.writeln(
      '\nLocalization validation failed. '
      'Please add missing keys and remove unused keys in your locale JSON files, '
      'or run the localization generator tool to update them.',
    );
    exit(1);
  } else {
    stdout.writeln(
      'Localization validation passed (${usedKeys.length} used keys checked).',
    );
  }
}
