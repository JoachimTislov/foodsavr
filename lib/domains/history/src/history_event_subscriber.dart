/// The bridge from the platform event bus to the history log (ADR 0013).
///
/// Producers never import the history domain: they publish a `DomainEvent` on
/// the bus, and this subscriber — registered as a `DomainEventSubscriber`
/// plugin and discovered by the composition root through `GetIt.findAll` —
/// hands every event to [HistoryApi.record]. Because `publish` awaits its
/// subscribers, the Firestore write is queued for offline persistence before
/// the producer's user action returns, and a failing recorder is caught by
/// the bus's fail-soft dispatch, so no producer is ever blocked.
library;

import 'package:injectable/injectable.dart';

import '../../../contracts/domain_event.dart';
import '../../../platform/events/domain_event_bus.dart';
import '../api.dart';

/// Records every published domain event in the history log.
@Named('history')
@LazySingleton(as: DomainEventSubscriber)
class HistoryEventSubscriber implements DomainEventSubscriber {
  HistoryEventSubscriber(this._api);

  final HistoryApi _api;

  @override
  String get name => 'history';

  @override
  Future<void> onEvent(DomainEvent event) => _api.record(event);
}
