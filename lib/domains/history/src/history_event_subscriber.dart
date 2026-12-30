/// The bridge from the platform event bus to the history log (ADR 0013).
library;

import 'package:domain/history.dart' as domain;
import 'package:injectable/injectable.dart';

import '../../../platform/events/domain_event_bus.dart';

/// Records every published domain event in the history log.
@Named('history')
@LazySingleton(as: DomainEventSubscriber)
class HistoryEventSubscriber extends domain.HistoryEventSubscriber {
  HistoryEventSubscriber(super.api);
}
