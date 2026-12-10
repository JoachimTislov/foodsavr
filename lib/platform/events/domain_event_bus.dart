/// The awaitable, fail-soft bus a domain publishes facts to (D11, ADR 0013).
///
/// A producer calls `publish(event)` after it changed stock or a list; the bus
/// awaits every subscriber before it returns, so a subscriber that writes to
/// Firestore has its write queued for offline persistence before the user
/// action completes. A subscriber that throws is logged and skipped: the
/// producer is never blocked by a paused or failing recorder, such as the
/// history domain's device cache.
library;

import 'dart:async';

import 'package:logger/logger.dart';

import 'package:foodsavr/contracts/domain_event.dart';

/// Handles one published [DomainEvent]; may run async work.
typedef DomainEventHandler = FutureOr<void> Function(DomainEvent event);

/// A named subscriber the bus is constructed with, such as the history
/// domain's recorder. Subscribers registered this way never need to
/// unsubscribe.
abstract interface class DomainEventSubscriber {
  /// Identifies the subscriber in logs; no user data.
  String get name;

  FutureOr<void> onEvent(DomainEvent event);
}

/// Publishes domain events to every subscriber and handler, fail-soft.
abstract interface class DomainEventBus {
  /// Notifies every subscriber and handler of [event], one after another, and
  /// resolves only after the last one finished (or failed, which is logged).
  Future<void> publish(DomainEvent event);

  /// Registers [handler] and returns its unsubscribe callback, which is safe
  /// to call more than once.
  void Function() subscribe(DomainEventHandler handler, {String? name});
}

/// An in-process bus: constructor subscribers first, then live handlers, each
/// awaited sequentially.
class InMemoryDomainEventBus implements DomainEventBus {
  InMemoryDomainEventBus({
    Iterable<DomainEventSubscriber> subscribers = const [],
    Logger? logger,
  }) : _subscribers = List.of(subscribers),
       _logger = logger;

  final List<DomainEventSubscriber> _subscribers;
  final List<_HandlerEntry> _handlers = [];
  final Logger? _logger;

  @override
  Future<void> publish(DomainEvent event) async {
    // Snapshot before iterating: a handler that unsubscribes during dispatch
    // must not fail the loop with a ConcurrentModificationError.
    final subscribers = List.of(_subscribers);
    final handlers = List.of(_handlers);
    for (final subscriber in subscribers) {
      try {
        await subscriber.onEvent(event);
      } on Object catch (error, stackTrace) {
        // Fail-soft: log and keep notifying the remaining subscribers, so one
        // broken recorder never blocks the producer or its peers. The event
        // itself stays out of the log: it may carry user data.
        _logger?.w(
          'Domain event subscriber "${subscriber.name}" failed on '
          '${event.type}: ${error.runtimeType}: $error',
          error: error,
          stackTrace: stackTrace,
        );
      }
    }
    for (final entry in handlers) {
      try {
        await entry.handler(event);
      } on Object catch (error, stackTrace) {
        _logger?.w(
          'Domain event handler "${entry.name}" failed on '
          '${event.type}: ${error.runtimeType}: $error',
          error: error,
          stackTrace: stackTrace,
        );
      }
    }
  }

  @override
  void Function() subscribe(DomainEventHandler handler, {String? name}) {
    final entry = _HandlerEntry(handler, name ?? 'anonymous');
    _handlers.add(entry);
    var unsubscribed = false;
    return () {
      if (unsubscribed) return;
      unsubscribed = true;
      _handlers.remove(entry);
    };
  }
}

/// One handler registered through [DomainEventBus.subscribe].
class _HandlerEntry {
  const _HandlerEntry(this.handler, this.name);

  final DomainEventHandler handler;
  final String name;
}
