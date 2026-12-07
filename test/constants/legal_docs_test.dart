import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/constants/legal_docs.dart';

import '../../scripts/ci/check_shape_sync.dart';

const _schemaPath = 'specs/schemas/legal-documents.schema.json';

String _manifestJson(String environment) =>
    File(LegalDocs.manifestPathFor(environment)).readAsStringSync();

Map<String, dynamic> _manifest(String environment) =>
    jsonDecode(_manifestJson(environment)) as Map<String, dynamic>;

List<String> _errors(String environment, Map<String, dynamic> manifest) =>
    legalManifestErrors(
      LegalDocs.manifestPathFor(environment),
      jsonEncode(manifest),
      File(_schemaPath).readAsStringSync(),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('legal document manifests', () {
    for (final environment in LegalDocs.environments) {
      test('$environment validates against the schema', () {
        expect(_errors(environment, _manifest(environment)), isEmpty);
      });
    }

    test('the schema rejects tester terms in production', () {
      final manifest = _manifest('production');
      (manifest['documents'] as List).add(
        (_manifest('development')['documents'] as List).first,
      );
      expect(_errors('production', manifest), isNotEmpty);
    });

    test('the schema requires tester terms outside production', () {
      final manifest = _manifest('test');
      (manifest['documents'] as List).removeWhere(
        (document) => (document as Map)['kind'] == 'tester',
      );
      expect(_errors('test', manifest), isNotEmpty);
    });

    test('the schema requires an operator contact email', () {
      final manifest = _manifest('staging');
      (manifest['operator'] as Map).remove('contactEmail');
      expect(_errors('staging', manifest), isNotEmpty);
    });

    test('a manifest must name the environment of its file', () {
      expect(_errors('production', _manifest('development')), isNotEmpty);
    });

    test('every legal text is referenced and none is duplicated', () {
      final referenced = {
        for (final environment in LegalDocs.environments)
          for (final document in _manifest(environment)['documents'] as List)
            ...((document as Map)['locales'] as Map).values.cast<String>(),
      };
      final texts = Directory('assets/legal')
          .listSync()
          .whereType<File>()
          .map((file) => file.path)
          .where((path) => !path.endsWith('.json'))
          .toSet();
      expect(referenced, texts);

      final contents = <String, String>{};
      for (final path in referenced) {
        final content = File(path).readAsStringSync().trim();
        expect(
          contents[content],
          isNull,
          reason: '$path duplicates ${contents[content]}',
        );
        contents[content] = path;
      }
    });
  });

  group('LegalDocs', () {
    test('rejects an unknown environment', () {
      expect(() => LegalDocs.manifestPathFor('unknown'), throwsStateError);
    });

    test('outside production the terms are the tester terms', () async {
      for (final environment in const ['development', 'test', 'staging']) {
        final manifest = await LegalDocs.loadManifest(environment: environment);
        expect(
          manifest.documentFor(LegalDoc.terms).kind,
          LegalDocumentKind.tester,
        );
        expect(
          manifest.documentFor(LegalDoc.privacy).assetPathFor('en'),
          'assets/legal/tester_privacy_en.txt',
        );
      }
    });

    test(
      'non-production selects tester terms even when terms is also present',
      () {
        final productionTerms =
            (_manifest('production')['documents'] as List).firstWhere(
                  (document) => (document as Map)['kind'] == 'terms',
                )
                as Map<String, dynamic>;
        for (final environment in const ['development', 'test', 'staging']) {
          final json = _manifest(environment);
          (json['documents'] as List).insert(0, productionTerms);
          final manifest = LegalDocumentManifest.fromJson(json);
          expect(
            manifest.documentFor(LegalDoc.terms).kind,
            LegalDocumentKind.tester,
            reason: environment,
          );
        }
      },
    );

    test('production shows the privacy policy and terms of service', () async {
      final manifest = await LegalDocs.loadManifest(environment: 'production');
      expect(
        manifest.documentFor(LegalDoc.terms).assetPathFor('nb'),
        'assets/legal/terms_of_service_nb.md',
      );
      expect(
        manifest.documentFor(LegalDoc.privacy).assetPathFor('en'),
        'assets/legal/privacy_notice.md',
      );
    });

    test('a language without a text falls back to English', () async {
      expect(
        await LegalDocs.load(LegalDoc.terms, 'fr', environment: 'production'),
        await LegalDocs.load(LegalDoc.terms, 'en', environment: 'production'),
      );
    });

    test('texts show the manifest contact and are finalized', () async {
      for (final environment in LegalDocs.environments) {
        final manifest = await LegalDocs.loadManifest(environment: environment);
        final contact = manifest.operator.contactEmail;
        for (final locale in const ['en', 'nb']) {
          for (final doc in LegalDoc.values) {
            final content = await LegalDocs.load(
              doc,
              locale,
              environment: environment,
            );
            final where = '$environment/$locale/$doc';
            expect(content, contains(contact), reason: where);
            expect(content, contains('LettMat'), reason: where);
            for (final marker in const [
              LegalDocs.contactEmailToken,
              'TODO',
              'Draft for human review',
              'Utkast til manuell gjennomgang',
            ]) {
              expect(content, isNot(contains(marker)), reason: where);
            }
          }
        }
      }
    });
  });
}
