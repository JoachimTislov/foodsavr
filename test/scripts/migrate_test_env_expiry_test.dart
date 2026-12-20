import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:mocktail/mocktail.dart';
import 'package:test/test.dart';

import '../../scripts/migrate_test_env_expiry.dart';

class MockClient extends Mock implements http.Client {}

Map<String, dynamic> productDoc(String id, [Map<String, dynamic>? fields]) => {
  'name': 'projects/demo-project/databases/(default)/documents/products/$id',
  'fields':
      fields ??
      {
        'name': {'stringValue': id},
      },
};

void main() {
  late MockClient mockClient;
  late TestEnvExpiryMigration migration;

  const projectId = 'demo-project';

  setUpAll(() {
    registerFallbackValue(Uri.parse('http://example.com'));
  });

  setUp(() {
    mockClient = MockClient();
    migration = TestEnvExpiryMigration(
      projectId: projectId,
      client: mockClient,
    );
  });

  group('TestEnvExpiryMigration', () {
    test('checkEmulators returns true when the emulator answers', () async {
      when(
        () => mockClient.get(any()),
      ).thenAnswer((_) async => http.Response('OK', 200));
      expect(await migration.checkEmulators(), isTrue);
    });

    test('checkEmulators returns false on connection error', () async {
      when(() => mockClient.get(any())).thenThrow(Exception('refused'));
      expect(await migration.checkEmulators(), isFalse);
    });

    test(
      'run removes expiry fields and leaves clean documents alone',
      () async {
        when(
          () => mockClient.get(any(), headers: any(named: 'headers')),
        ).thenAnswer(
          (_) async => http.Response(
            jsonEncode({
              'documents': [
                productDoc('a', {
                  'name': {'stringValue': 'a'},
                  'expiries': {
                    'arrayValue': {
                      'values': [
                        {
                          'mapValue': {
                            'fields': {
                              'quantity': {'integerValue': '2'},
                              'expirationDate': {
                                'stringValue': '2026-01-01T00:00:00Z',
                              },
                            },
                          },
                        },
                      ],
                    },
                  },
                }),
                productDoc('b'),
                productDoc('c', {
                  'name': {'stringValue': 'c'},
                  'expiryDate': {'stringValue': '2026-02-01T00:00:00Z'},
                }),
              ],
            }),
            200,
          ),
        );

        final patched = <Uri>[];
        when(
          () => mockClient.patch(
            any(),
            headers: any(named: 'headers'),
            body: any(named: 'body'),
          ),
        ).thenAnswer((invocation) async {
          patched.add(invocation.positionalArguments.first as Uri);
          return http.Response('{}', 200);
        });

        final report = await migration.run();

        expect(report.productsScanned, 3);
        expect(report.productsCleaned, 2);
        expect(report.fieldsRemoved, 2);
        expect(patched, hasLength(2));
        expect(
          patched[0].toString(),
          contains('products/a?updateMask.fieldPaths=expiries'),
        );
        expect(
          patched[1].toString(),
          contains('products/c?updateMask.fieldPaths=expiryDate'),
        );
      },
    );

    test('run follows pagination', () async {
      var calls = 0;
      when(
        () => mockClient.get(any(), headers: any(named: 'headers')),
      ).thenAnswer((_) async {
        calls++;
        if (calls == 1) {
          return http.Response(
            jsonEncode({
              'documents': [productDoc('a')],
              'nextPageToken': 'tok',
            }),
            200,
          );
        }
        return http.Response(
          jsonEncode({
            'documents': [productDoc('b')],
          }),
          200,
        );
      });

      final report = await migration.run();
      expect(calls, 2);
      expect(report.productsScanned, 2);
      expect(report.productsCleaned, 0);
    });

    test('run is a no-op when no product carries an expiry field', () async {
      when(
        () => mockClient.get(any(), headers: any(named: 'headers')),
      ).thenAnswer(
        (_) async => http.Response(
          jsonEncode({
            'documents': [productDoc('a')],
          }),
          200,
        ),
      );
      when(
        () => mockClient.patch(
          any(),
          headers: any(named: 'headers'),
          body: any(named: 'body'),
        ),
      ).thenAnswer((_) async => fail('no document should be patched'));

      final report = await migration.run();
      expect(report.productsCleaned, 0);
      expect(report.fieldsRemoved, 0);
    });

    test('run throws when listing fails', () async {
      when(
        () => mockClient.get(any(), headers: any(named: 'headers')),
      ).thenAnswer((_) async => http.Response('boom', 500));
      expect(migration.run(), throwsException);
    });

    test('run throws when a cleanup patch fails', () async {
      when(
        () => mockClient.get(any(), headers: any(named: 'headers')),
      ).thenAnswer(
        (_) async => http.Response(
          jsonEncode({
            'documents': [
              productDoc('a', {
                'expiries': {
                  'arrayValue': {'values': []},
                },
              }),
            ],
          }),
          200,
        ),
      );
      when(
        () => mockClient.patch(
          any(),
          headers: any(named: 'headers'),
          body: any(named: 'body'),
        ),
      ).thenAnswer((_) async => http.Response('boom', 500));
      expect(migration.run(), throwsException);
    });
  });
}
