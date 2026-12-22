/// Pure-Dart contracts shared by every domain.
///
/// This library holds IDs, value snapshots, commands, outcomes, events, route
/// intents, and portability interfaces. It imports only the Dart SDK: no
/// Flutter, no Firebase, and no database type or collection path, so a domain
/// can change its storage without changing a contract (ADR 0013).
library;

export 'capability_circuit_breaker.dart';
export 'domain_event.dart';
export 'domain_lifecycle.dart';
export 'ids.dart';
export 'integration_capabilities.dart';
export 'loyalty_code.dart';
export 'portability.dart';
export 'product_enrichment.dart';
export 'shared_catalog.dart';
export 'shared_catalog_command.dart';
export 'product_snapshot.dart';
export 'purchase_observed.dart';
export 'route_intent.dart';
export 'stock_command.dart';
export 'stock_line.dart';
export 'stock_outcome.dart';
