import 'package:foodsavr/contracts/integration_capabilities.dart';
import 'package:injectable/injectable.dart';

/// Client UX decision for one `(sourceId, capability)` pair after combining
/// Remote Config kill switches, BFF manual overrides, and automated probe /
/// circuit-breaker states.
final class EffectiveCapabilityDecision {
  const EffectiveCapabilityDecision({
    required this.availability,
    required this.reason,
    required this.disabledByRemoteConfig,
    required this.canStartNewConnection,
    required this.showTemporarilyUnavailable,
    required this.pauseAutoRetries,
    required this.canDisconnect,
    required this.canUseCachedStaticBarcode,
    this.retryAfter,
  });

  final CapabilityAvailability availability;
  final CapabilityReason reason;
  final bool disabledByRemoteConfig;
  final bool canStartNewConnection;
  final bool showTemporarilyUnavailable;
  final bool pauseAutoRetries;
  final bool canDisconnect;
  final bool canUseCachedStaticBarcode;
  final Duration? retryAfter;

  @override
  bool operator ==(Object other) =>
      other is EffectiveCapabilityDecision &&
      other.availability == availability &&
      other.reason == reason &&
      other.disabledByRemoteConfig == disabledByRemoteConfig &&
      other.canStartNewConnection == canStartNewConnection &&
      other.showTemporarilyUnavailable == showTemporarilyUnavailable &&
      other.pauseAutoRetries == pauseAutoRetries &&
      other.canDisconnect == canDisconnect &&
      other.canUseCachedStaticBarcode == canUseCachedStaticBarcode &&
      other.retryAfter == retryAfter;

  @override
  int get hashCode => Object.hash(
    runtimeType,
    availability,
    reason,
    disabledByRemoteConfig,
    canStartNewConnection,
    showTemporarilyUnavailable,
    pauseAutoRetries,
    canDisconnect,
    canUseCachedStaticBarcode,
    retryAfter,
  );

  @override
  String toString() =>
      'EffectiveCapabilityDecision(availability: ${availability.name}, '
      'reason: ${reason.name}, '
      'disabledByRemoteConfig: $disabledByRemoteConfig, '
      'canStartNewConnection: $canStartNewConnection, '
      'showTemporarilyUnavailable: $showTemporarilyUnavailable, '
      'pauseAutoRetries: $pauseAutoRetries, '
      'canDisconnect: $canDisconnect, '
      'canUseCachedStaticBarcode: $canUseCachedStaticBarcode, '
      'retryAfter: $retryAfter)';
}

/// Evaluates effective per-store / per-capability client UX decisions.
///
/// Precedence:
/// 1. Client Remote Config module kill switch (`!isRemoteConfigModuleEnabled`).
/// 2. BFF manual admin override at store or capability level.
/// 3. Automated probe / circuit-breaker state (`quarantined` / `degraded`).
/// 4. Enabled default when no override or quarantine applies.
@lazySingleton
class IntegrationAvailabilityEvaluator {
  const IntegrationAvailabilityEvaluator();

  EffectiveCapabilityDecision evaluate({
    required String sourceId,
    required IntegrationCapabilityKey capability,
    CapabilitiesSnapshot? snapshot,
    bool isRemoteConfigModuleEnabled = true,
    bool isAlreadyConnected = false,
    bool hasCachedStaticBarcode = false,
  }) {
    if (!isRemoteConfigModuleEnabled) {
      return EffectiveCapabilityDecision(
        availability: CapabilityAvailability.disabled,
        reason: CapabilityReason.manualOverride,
        disabledByRemoteConfig: true,
        canStartNewConnection: false,
        showTemporarilyUnavailable: true,
        pauseAutoRetries: true,
        canDisconnect: isAlreadyConnected,
        canUseCachedStaticBarcode: false,
      );
    }

    final store = snapshot?.forStore(sourceId);
    final effective = store?.stateFor(capability) ?? CapabilityState.enabled;
    final unavailable = effective.isQuarantinedOrDisabled;
    final offlineStaticUsable = isAlreadyConnected || hasCachedStaticBarcode;

    return EffectiveCapabilityDecision(
      availability: effective.availability,
      reason: effective.reason,
      disabledByRemoteConfig: false,
      canStartNewConnection: !unavailable,
      showTemporarilyUnavailable: unavailable,
      pauseAutoRetries: unavailable,
      canDisconnect: isAlreadyConnected,
      canUseCachedStaticBarcode: offlineStaticUsable,
      retryAfter: effective.retryAfter,
    );
  }
}
