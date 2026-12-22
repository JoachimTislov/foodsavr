import 'package:foodsavr/contracts/integration_capabilities.dart';
import 'package:injectable/injectable.dart';

/// In-memory cache holding the latest sanitized [CapabilitiesSnapshot]
/// fetched from the integration BFF so adapters and fallback services resolved
/// through DI share live quarantine and override state without circular
/// controller dependencies.
@LazySingleton()
class IntegrationCapabilitiesCache {
  CapabilitiesSnapshot? _current;

  CapabilitiesSnapshot? get current => _current;

  void update(CapabilitiesSnapshot snapshot) {
    _current = snapshot;
  }

  void clear() {
    _current = null;
  }
}
