import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/contracts.dart';

/// The contracts must stay pure Dart (ADR 0013): importable by a server or a
/// test without Flutter or Firebase, and free of storage paths and product
/// wording that a later rename would have to chase through data.
void main() {
  final files =
      [
            ...Directory('packages/contracts/lib').listSync(recursive: true),
            ...Directory('lib/contracts').listSync(recursive: true),
          ]
          .whereType<File>()
          .where((file) => file.path.endsWith('.dart'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));

  test('the contracts library has sources to check', () {
    expect(
      files.map((file) => file.path),
      containsAll([
        'packages/contracts/lib/contracts.dart',
        'lib/contracts/contracts.dart',
      ]),
    );
    expect(files, isNotEmpty);
  });

  test('no contract imports Flutter, Firebase, or a storage SDK', () {
    final forbidden = RegExp(
      r'''^\s*(import|export|part)\s+['"](package:flutter/|dart:ui|package:firebase_|package:cloud_firestore|package:firebase)''',
      multiLine: true,
    );

    for (final file in files) {
      expect(
        forbidden.allMatches(file.readAsStringSync()).map((m) => m.group(0)),
        isEmpty,
        reason: file.path,
      );
    }
  });

  test('no contract imports the rest of the app', () {
    final appImport = RegExp(
      r'''^\s*(import|export)\s+['"]package:foodsavr/(?!contracts/)''',
      multiLine: true,
    );

    for (final file in files) {
      expect(
        appImport.allMatches(file.readAsStringSync()).map((m) => m.group(0)),
        isEmpty,
        reason: file.path,
      );
    }
  });

  test('no contract names a database collection or a storage type', () {
    // Code only: prose such as "a loyalty transaction" is a domain word.
    final code = RegExp(r'^\s*///?', multiLine: true);
    final forbidden = RegExp(
      r'owners/|\{ownerId\}/|rawEvents|DocumentSnapshot|CollectionReference|'
      r'FieldValue|Transaction|WriteBatch',
      caseSensitive: false,
    );

    for (final file in files) {
      final source = file
          .readAsLinesSync()
          .where((line) => !code.hasMatch(line))
          .join('\n');
      expect(
        forbidden.allMatches(source).map((m) => m.group(0)),
        isEmpty,
        reason: file.path,
      );
    }
  });

  test('no contract carries a project prefix or vertical wording', () {
    const forbidden = ['foodsavr_', 'household', 'family', 'pantry'];

    for (final file in files) {
      final source = file.readAsStringSync().toLowerCase();
      for (final word in forbidden) {
        expect(source, isNot(contains(word)), reason: '${file.path}: $word');
      }
    }
  });

  test('the contracts compile without Flutter: only Dart and own imports', () {
    final import = RegExp(
      r'''^\s*import\s+['"]([^'"]+)['"]''',
      multiLine: true,
    );
    final allowed = RegExp(
      r'^(dart:|package:contracts/|package:foodsavr/contracts/|src/|[a-z_]+\.dart$)',
    );

    for (final file in files) {
      for (final match in import.allMatches(file.readAsStringSync())) {
        expect(match.group(1), matches(allowed), reason: file.path);
      }
    }
  });

  group('portability interfaces', () {
    test(
      'a domain can contribute an export section and erase its data',
      () async {
        final contributor = _Inventory();
        final handler = _Inventory();

        final section = await contributor.export(OwnerId('owner-1'));
        await handler.erase(OwnerId('owner-1'));

        expect(section.domain, 'inventory');
        expect(section.data, {'entries': 3});
        expect(handler.erased, ['owner-1']);
      },
    );
  });
}

final class _Inventory implements ExportContributor, ErasureHandler {
  final erased = <String>[];

  @override
  Future<ExportSection> export(OwnerId ownerId) async =>
      ExportSection(domain: 'inventory', data: {'entries': 3});

  @override
  Future<void> erase(OwnerId ownerId) async => erased.add(ownerId.value);
}
