import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../integration_test/test_harness.dart';

void main() {
  test('fixture cleanup retries a cancelled delete', () async {
    var attempts = 0;
    final client = MockClient((request) async {
      expect(request.method, 'DELETE');
      expect(request.headers['Authorization'], 'Bearer owner');
      return http.Response('', ++attempts == 1 ? 499 : 404);
    });
    addTearDown(client.close);

    await deleteEmulatorFixture('products/test', client: client);

    expect(attempts, 2);
  });

  test('fixture cleanup stops after a second transient response', () async {
    var attempts = 0;
    final client = MockClient((_) async {
      attempts++;
      return http.Response('unavailable', 503);
    });
    addTearDown(client.close);

    await expectLater(
      deleteEmulatorFixture('products/test', client: client),
      throwsA(isA<StateError>()),
    );
    expect(attempts, 2);
  });

  test('fixture cleanup does not retry a forbidden response', () async {
    var attempts = 0;
    final client = MockClient((_) async {
      attempts++;
      return http.Response('forbidden', 403);
    });
    addTearDown(client.close);

    await expectLater(
      deleteEmulatorFixture('products/test', client: client),
      throwsA(isA<StateError>()),
    );
    expect(attempts, 1);
  });

  test('fixture lookup retries a reset and returns false for 404', () async {
    var attempts = 0;
    final client = MockClient((request) async {
      expect(request.method, 'GET');
      if (++attempts == 1) {
        throw const SocketException('Connection reset by peer');
      }
      return http.Response('', 404);
    });
    addTearDown(client.close);

    expect(
      await emulatorDocumentExists('products/test', client: client),
      false,
    );
    expect(attempts, 2);
  });
}
