/// The awaitable, fail-soft bus a domain publishes facts to (D11, ADR 0013).
library;

import 'package:domain/events.dart' as domain;
import 'package:logger/logger.dart';

export 'package:domain/events.dart' hide InMemoryDomainEventBus;

/// An in-process bus that logs failed subscribers through [Logger].
class InMemoryDomainEventBus extends domain.InMemoryDomainEventBus {
  InMemoryDomainEventBus({super.subscribers, Logger? logger})
    : super(onWarning: logger?.w);
}
