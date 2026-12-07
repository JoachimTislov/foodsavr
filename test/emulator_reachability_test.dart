import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/main.dart';
import 'package:http/http.dart' as http;

void main() {
  final uri = Uri.parse('http://10.0.2.2:9099/');

  group('ensureEmulatorReachable', () {
    test('returns once a later attempt answers within the window', () async {
      var calls = 0;
      await ensureEmulatorReachable(
        uri,
        get: (_) async {
          calls++;
          if (calls < 3) throw const SocketLikeError('connection refused');
          return http.Response('', 200);
        },
        retryDelay: const Duration(milliseconds: 1),
        window: const Duration(seconds: 5),
      );
      expect(calls, 3);
    });

    test('treats a non-200 response as reachable', () async {
      var calls = 0;
      await ensureEmulatorReachable(
        uri,
        get: (_) async {
          calls++;
          return http.Response('not found', 404);
        },
      );
      expect(calls, 1);
    });

    test('retries a request that times out', () async {
      var calls = 0;
      await ensureEmulatorReachable(
        uri,
        get: (_) {
          calls++;
          if (calls == 1) return Completer<http.Response>().future;
          return Future.value(http.Response('', 200));
        },
        attemptTimeout: const Duration(milliseconds: 20),
        retryDelay: const Duration(milliseconds: 1),
        window: const Duration(seconds: 5),
      );
      expect(calls, 2);
    });

    test('throws with the last error once the window runs out', () async {
      var calls = 0;
      await expectLater(
        ensureEmulatorReachable(
          uri,
          get: (_) async {
            calls++;
            throw SocketLikeError('refused #$calls');
          },
          retryDelay: const Duration(milliseconds: 10),
          window: const Duration(milliseconds: 100),
        ),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'message',
            allOf(
              contains('Firebase Emulators are not running!'),
              contains('$uri'),
              contains('refused #'),
            ),
          ),
        ),
      );
      expect(calls, greaterThan(1));
    });
  });
}

class SocketLikeError implements Exception {
  const SocketLikeError(this.message);
  final String message;

  @override
  String toString() => message;
}
