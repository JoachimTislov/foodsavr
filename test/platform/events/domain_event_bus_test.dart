import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/contracts.dart';
import 'package:foodsavr/platform/events/domain_event_bus.dart';
import 'package:logger/logger.dart';

/// Collects what the bus logs, so the fail-soft tests can assert it.
class _RecordingOutput extends LogOutput {
  final messages = <String>[];

  @override
  void output(OutputEvent event) => messages.add(event.lines.join(' '));
}

Logger _logger(_RecordingOutput output) =>
    Logger(filter: ProductionFilter(), level: Level.all, output: output);

DomainEvent _event(String id) => StockAdded(
  eventId: id,
  ownerId: const OwnerId('owner-1'),
  occurredAt: DateTime.utc(2026, 12, 10, 8, 30),
  operationId: const OperationId('op-1'),
  lines: const [],
);

/// A subscriber whose behavior is scripted per test.
class _Subscriber implements DomainEventSubscriber {
  _Subscriber(this.name, this.behavior);

  @override
  final String name;

  final FutureOr<void> Function(DomainEvent event) behavior;

  final received = <String>[];

  @override
  FutureOr<void> onEvent(DomainEvent event) {
    received.add(event.eventId);
    return behavior(event);
  }
}

void main() {
  test('publish awaits each subscriber before the next one runs', () async {
    final release = Completer<void>();
    final first = _Subscriber('first', (_) => release.future);
    final second = _Subscriber('second', (_) {});
    final bus = InMemoryDomainEventBus(subscribers: [first, second]);

    var publishResolved = false;
    final published = bus.publish(_event('evt-1')).then((_) {
      publishResolved = true;
    });

    await Future<void>.delayed(Duration.zero);
    expect(publishResolved, isFalse, reason: 'publish must await subscribers');
    expect(second.received, isEmpty, reason: 'subscribers run sequentially');

    release.complete();
    await published;
    expect(publishResolved, isTrue);
    expect(first.received, ['evt-1']);
    expect(second.received, ['evt-1']);
  });

  test('a subscriber list is delivered the published events', () async {
    final first = _Subscriber('first', (_) {});
    final second = _Subscriber('second', (_) {});
    final bus = InMemoryDomainEventBus(subscribers: [first, second]);

    await bus.publish(_event('evt-1'));
    await bus.publish(_event('evt-2'));

    expect(first.received, ['evt-1', 'evt-2']);
    expect(second.received, ['evt-1', 'evt-2']);
  });

  test('a throwing subscriber fails soft and the rest still run', () async {
    final logs = _RecordingOutput();
    final ok = _Subscriber('healthy', (_) {});
    final syncThrower = _Subscriber(
      'sync-thrower',
      (event) => throw StateError('sync boom ${event.eventId}'),
    );
    final asyncThrower = _Subscriber(
      'async-thrower',
      (event) => Future<void>.error(StateError('async boom ${event.eventId}')),
    );
    final bus = InMemoryDomainEventBus(
      subscribers: [ok, syncThrower, asyncThrower, ok],
      logger: _logger(logs),
    );

    await bus.publish(_event('evt-1'));

    expect(ok.received, ['evt-1', 'evt-1']);
    expect(syncThrower.received, ['evt-1']);
    expect(asyncThrower.received, ['evt-1']);
    expect(
      logs.messages,
      containsAll([contains('sync-thrower'), contains('async-thrower')]),
      reason: 'each failure is logged with the subscriber name',
    );
    for (final message in logs.messages) {
      expect(message, contains('StateError'));
      expect(
        message,
        isNot(contains('evt-1')),
        reason: 'the event id and raw exception text stay out of the log',
      );
      expect(message, isNot(contains('boom')));
    }
  });

  test('a throwing handler fails soft too', () async {
    final logs = _RecordingOutput();
    final seen = <String>[];
    final bus = InMemoryDomainEventBus(logger: _logger(logs));
    bus
      ..subscribe(
        (event) => throw StateError('handler boom ${event.eventId}'),
        name: 'thrower',
      )
      ..subscribe((event) => seen.add(event.eventId));

    await bus.publish(_event('evt-1'));

    expect(seen, ['evt-1']);
    expect(logs.messages, everyElement(contains('thrower')));
    expect(logs.messages, everyElement(isNot(contains('evt-1'))));
    expect(logs.messages, everyElement(isNot(contains('boom'))));
  });

  test('handlers run after the constructor subscribers', () async {
    final order = <String>[];
    final bus = InMemoryDomainEventBus(
      subscribers: [_Subscriber('subscriber', (_) => order.add('subscriber'))],
    );
    bus.subscribe((_) => order.add('handler'), name: 'handler');

    await bus.publish(_event('evt-1'));
    expect(order, ['subscriber', 'handler']);
  });

  test('unsubscribe stops delivery and is idempotent', () async {
    final bus = InMemoryDomainEventBus();
    var calls = 0;
    final unsubscribe = bus.subscribe((_) => calls++, name: 'counted');

    await bus.publish(_event('evt-1'));
    expect(calls, 1);

    unsubscribe();
    unsubscribe();

    await bus.publish(_event('evt-2'));
    expect(calls, 1, reason: 'the handler is gone after unsubscribing');
  });

  test('unsubscribing during dispatch does not break the publish', () async {
    final bus = InMemoryDomainEventBus();
    var calls = 0;
    void Function() removeOther = () {};
    bus.subscribe((event) {
      calls++;
      // Runs first: drop the other handler mid-dispatch.
      removeOther();
    }, name: 'first');
    removeOther = bus.subscribe((_) => calls++, name: 'second');

    await bus.publish(_event('evt-1'));
    // The dispatch snapshot still holds the removed handler for this event.
    expect(calls, 2);

    await bus.publish(_event('evt-2'));
    expect(calls, 3, reason: 'only the first handler runs afterwards');
  });
}
