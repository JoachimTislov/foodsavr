/// Pure-Dart thresholded circuit breaker contract for store integration probes
/// (ADR 0013).
///
/// Models deterministic auto-quarantine and recovery transitions:
/// - Single transient probe failures degrade without quarantining.
/// - Sustained transient failures quarantine after [CircuitBreakerPolicy.failureThreshold].
/// - Canary `401` responses raise an operator alert without quarantining users.
/// - Schema changes quarantine immediately; sustained `403` auth drift quarantines
///   after [CircuitBreakerPolicy.authDriftThreshold].
/// - Transient outages auto-recover after [CircuitBreakerPolicy.recoveryThreshold]
///   consecutive passes, whereas breaking drift stays quarantined until an
///   operator clears it.
/// - Manual overrides take precedence over automated probes.
library;

import 'integration_capabilities.dart';

/// Outcome of a single automated integration probe or canary check.
enum ProbeOutcome {
  success,
  transientFailure,
  canaryUnauthorized,
  authDrift,
  schemaChanged,
}

/// Threshold configuration for [CapabilityCircuitBreaker].
final class CircuitBreakerPolicy {
  const CircuitBreakerPolicy({
    this.failureThreshold = 3,
    this.recoveryThreshold = 2,
    this.authDriftThreshold = 2,
    this.defaultRetryAfter = const Duration(minutes: 5),
  }) : assert(failureThreshold >= 2),
       assert(recoveryThreshold >= 1),
       assert(authDriftThreshold >= 1);

  final int failureThreshold;
  final int recoveryThreshold;
  final int authDriftThreshold;
  final Duration defaultRetryAfter;
}

/// Deterministic state machine for per-capability probe evaluation.
final class CapabilityCircuitBreaker {
  const CapabilityCircuitBreaker({this.policy = const CircuitBreakerPolicy()});

  final CircuitBreakerPolicy policy;

  /// Evaluates [outcome] against [current] at [now] and returns the next state.
  CapabilityState recordProbe(
    CapabilityState current,
    ProbeOutcome outcome, {
    required DateTime now,
    Duration? retryAfter,
  }) {
    final nowUtc = now.toUtc();

    if (current.reason == CapabilityReason.manualOverride) {
      return current;
    }

    if (current.availability == CapabilityAvailability.disabled) {
      return current;
    }

    return switch (outcome) {
      ProbeOutcome.canaryUnauthorized => _recordCanaryUnauthorized(
        current,
        nowUtc,
      ),
      ProbeOutcome.transientFailure => _recordTransientFailure(
        current,
        nowUtc,
        retryAfter: retryAfter,
      ),
      ProbeOutcome.schemaChanged => CapabilityState(
        availability: CapabilityAvailability.quarantined,
        reason: CapabilityReason.schemaChanged,
        updatedAt: nowUtc,
        retryAfter: retryAfter,
        consecutiveFailures: current.consecutiveFailures + 1,
        consecutivePasses: 0,
        operatorAlertActive: true,
      ),
      ProbeOutcome.authDrift => _recordAuthDrift(current, nowUtc),
      ProbeOutcome.success => _recordSuccess(current, nowUtc),
    };
  }

  /// Applies an explicit operator override for [availability].
  CapabilityState applyManualOverride(
    CapabilityState current, {
    required CapabilityAvailability availability,
    required DateTime now,
  }) => CapabilityState(
    availability: availability,
    reason: CapabilityReason.manualOverride,
    updatedAt: now.toUtc(),
    retryAfter: null,
    consecutiveFailures: 0,
    consecutivePasses: 0,
    operatorAlertActive: false,
  );

  /// Clears a manual override or operator-held quarantine back to enabled.
  CapabilityState clearManualOverride(
    CapabilityState current, {
    required DateTime now,
  }) => CapabilityState(
    availability: CapabilityAvailability.enabled,
    reason: CapabilityReason.none,
    updatedAt: now.toUtc(),
    retryAfter: null,
    consecutiveFailures: 0,
    consecutivePasses: 0,
    operatorAlertActive: false,
  );

  CapabilityState _recordCanaryUnauthorized(
    CapabilityState current,
    DateTime nowUtc,
  ) {
    final nextReason = switch (current.availability) {
      CapabilityAvailability.enabled ||
      CapabilityAvailability.degraded => CapabilityReason.canaryAuthExpired,
      CapabilityAvailability.quarantined ||
      CapabilityAvailability.disabled => current.reason,
    };
    return current.copyWith(
      reason: nextReason,
      updatedAt: nowUtc,
      operatorAlertActive: true,
    );
  }

  CapabilityState _recordTransientFailure(
    CapabilityState current,
    DateTime nowUtc, {
    Duration? retryAfter,
  }) {
    final failures = current.consecutiveFailures + 1;

    if (current.availability == CapabilityAvailability.quarantined) {
      if (current.requiresOperatorIntervention) {
        return current.copyWith(
          updatedAt: nowUtc,
          consecutiveFailures: failures,
          consecutivePasses: 0,
          operatorAlertActive: true,
        );
      }
      return CapabilityState(
        availability: CapabilityAvailability.quarantined,
        reason: CapabilityReason.transientOutage,
        updatedAt: nowUtc,
        retryAfter:
            retryAfter ?? current.retryAfter ?? policy.defaultRetryAfter,
        consecutiveFailures: failures,
        consecutivePasses: 0,
        operatorAlertActive: current.operatorAlertActive,
      );
    }

    if (failures >= policy.failureThreshold) {
      return CapabilityState(
        availability: CapabilityAvailability.quarantined,
        reason: CapabilityReason.transientOutage,
        updatedAt: nowUtc,
        retryAfter: retryAfter ?? policy.defaultRetryAfter,
        consecutiveFailures: failures,
        consecutivePasses: 0,
        operatorAlertActive: current.operatorAlertActive,
      );
    }

    return CapabilityState(
      availability: CapabilityAvailability.degraded,
      reason: CapabilityReason.probeFailure,
      updatedAt: nowUtc,
      retryAfter: null,
      consecutiveFailures: failures,
      consecutivePasses: 0,
      operatorAlertActive: current.operatorAlertActive,
    );
  }

  CapabilityState _recordAuthDrift(CapabilityState current, DateTime nowUtc) {
    final failures = current.consecutiveFailures + 1;

    if (current.availability == CapabilityAvailability.quarantined &&
        current.reason == CapabilityReason.schemaChanged) {
      return current.copyWith(
        updatedAt: nowUtc,
        consecutiveFailures: failures,
        consecutivePasses: 0,
        operatorAlertActive: true,
      );
    }

    if (failures >= policy.authDriftThreshold) {
      return CapabilityState(
        availability: CapabilityAvailability.quarantined,
        reason: CapabilityReason.authDrift,
        updatedAt: nowUtc,
        retryAfter: null,
        consecutiveFailures: failures,
        consecutivePasses: 0,
        operatorAlertActive: true,
      );
    }

    return CapabilityState(
      availability: CapabilityAvailability.degraded,
      reason: CapabilityReason.probeFailure,
      updatedAt: nowUtc,
      retryAfter: null,
      consecutiveFailures: failures,
      consecutivePasses: 0,
      operatorAlertActive: current.operatorAlertActive,
    );
  }

  CapabilityState _recordSuccess(CapabilityState current, DateTime nowUtc) {
    if (current.availability == CapabilityAvailability.quarantined) {
      if (current.requiresOperatorIntervention) {
        return current.copyWith(
          updatedAt: nowUtc,
          consecutivePasses: current.consecutivePasses + 1,
          operatorAlertActive: true,
        );
      }
      final passes = current.consecutivePasses + 1;
      if (passes >= policy.recoveryThreshold) {
        return CapabilityState(
          availability: CapabilityAvailability.enabled,
          reason: CapabilityReason.none,
          updatedAt: nowUtc,
          retryAfter: null,
          consecutiveFailures: 0,
          consecutivePasses: 0,
          operatorAlertActive: false,
        );
      }
      return current.copyWith(updatedAt: nowUtc, consecutivePasses: passes);
    }

    return CapabilityState(
      availability: CapabilityAvailability.enabled,
      reason: CapabilityReason.none,
      updatedAt: nowUtc,
      retryAfter: null,
      consecutiveFailures: 0,
      consecutivePasses: 0,
      operatorAlertActive: false,
    );
  }
}
