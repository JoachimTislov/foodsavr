import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/utils/in_flight_guard.dart';

void main() {
  test('ignores calls while one is in flight and reports busy', () async {
    final guard = InFlightGuard();
    final pending = Completer<int>();
    var calls = 0;
    Future<int> action() {
      calls++;
      return pending.future;
    }

    final first = guard.run(action);
    final second = guard.run(action);
    expect(guard.busy.value, isTrue);
    expect(await second, isNull);

    pending.complete(7);
    expect(await first, 7);
    expect(calls, 1);
    expect(guard.busy.value, isFalse);
  });

  test('releases after a failed call', () async {
    final guard = InFlightGuard();
    await expectLater(
      guard.run<int>(() async => throw StateError('x')),
      throwsStateError,
    );
    expect(guard.busy.value, isFalse);
    expect(await guard.run(() async => 1), 1);
  });

  test('completes without error when disposed mid-flight', () async {
    final guard = InFlightGuard();
    final pending = Completer<int>();
    final result = guard.run(() => pending.future);
    guard.dispose();
    pending.complete(3);
    expect(await result, 3);
  });
}
