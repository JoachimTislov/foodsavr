import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/contracts.dart';

void main() {
  final t0 = DateTime.utc(2026, 12, 22, 8, 0);
  const breaker = CapabilityCircuitBreaker();

  group('CapabilityCircuitBreaker transient failures and recovery', () {
    test('single failed probe degrades without auto-quarantine; N consecutive '
        'failures quarantine with transientOutage', () {
      var state = CapabilityState.enabled;

      state = breaker.recordProbe(
        state,
        ProbeOutcome.transientFailure,
        now: t0,
      );
      expect(state.availability, CapabilityAvailability.degraded);
      expect(state.reason, CapabilityReason.probeFailure);
      expect(state.consecutiveFailures, 1);
      expect(state.isUsable, isTrue);

      state = breaker.recordProbe(
        state,
        ProbeOutcome.transientFailure,
        now: t0.add(const Duration(minutes: 1)),
      );
      expect(state.availability, CapabilityAvailability.degraded);
      expect(state.reason, CapabilityReason.probeFailure);
      expect(state.consecutiveFailures, 2);

      state = breaker.recordProbe(
        state,
        ProbeOutcome.transientFailure,
        now: t0.add(const Duration(minutes: 2)),
      );
      expect(state.availability, CapabilityAvailability.quarantined);
      expect(state.reason, CapabilityReason.transientOutage);
      expect(state.consecutiveFailures, 3);
      expect(state.retryAfter, const Duration(minutes: 5));
      expect(state.isAutoRecoverable, isTrue);
    });

    test(
      'transientOutage auto-recovers after K consecutive passing probes',
      () {
        var state = CapabilityState(
          availability: CapabilityAvailability.quarantined,
          reason: CapabilityReason.transientOutage,
          updatedAt: t0,
          retryAfter: const Duration(minutes: 5),
          consecutiveFailures: 3,
        );

        state = breaker.recordProbe(
          state,
          ProbeOutcome.success,
          now: t0.add(const Duration(minutes: 5)),
        );
        expect(state.availability, CapabilityAvailability.quarantined);
        expect(state.reason, CapabilityReason.transientOutage);
        expect(state.consecutivePasses, 1);

        state = breaker.recordProbe(
          state,
          ProbeOutcome.success,
          now: t0.add(const Duration(minutes: 6)),
        );
        expect(state.availability, CapabilityAvailability.enabled);
        expect(state.reason, CapabilityReason.none);
        expect(state.consecutiveFailures, 0);
        expect(state.consecutivePasses, 0);
        expect(state.retryAfter, isNull);
        expect(state.operatorAlertActive, isFalse);
      },
    );

    test('degraded recovers cleanly on first passing probe', () {
      var state = breaker.recordProbe(
        CapabilityState.enabled,
        ProbeOutcome.transientFailure,
        now: t0,
      );
      expect(state.availability, CapabilityAvailability.degraded);

      state = breaker.recordProbe(
        state,
        ProbeOutcome.success,
        now: t0.add(const Duration(minutes: 1)),
      );
      expect(state.availability, CapabilityAvailability.enabled);
      expect(state.reason, CapabilityReason.none);
      expect(state.consecutiveFailures, 0);
      expect(state.operatorAlertActive, isFalse);
    });
  });

  group('Canary auth isolation', () {
    test(
      'canary 401 raises operatorAlertActive without quarantining users',
      () {
        final next = breaker.recordProbe(
          CapabilityState.enabled,
          ProbeOutcome.canaryUnauthorized,
          now: t0,
        );

        expect(next.availability, CapabilityAvailability.enabled);
        expect(next.reason, CapabilityReason.canaryAuthExpired);
        expect(next.operatorAlertActive, isTrue);
        expect(next.isUsable, isTrue);
        expect(next.isQuarantinedOrDisabled, isFalse);
      },
    );
  });

  group('Breaking drift vs operator-held quarantine', () {
    test(
      'schemaChanged quarantines immediately and holds across passing probes '
      'until operator clears',
      () {
        var state = breaker.recordProbe(
          CapabilityState.enabled,
          ProbeOutcome.schemaChanged,
          now: t0,
        );

        expect(state.availability, CapabilityAvailability.quarantined);
        expect(state.reason, CapabilityReason.schemaChanged);
        expect(state.operatorAlertActive, isTrue);
        expect(state.requiresOperatorIntervention, isTrue);
        expect(state.isAutoRecoverable, isFalse);

        for (var i = 1; i <= 5; i++) {
          state = breaker.recordProbe(
            state,
            ProbeOutcome.success,
            now: t0.add(Duration(minutes: i)),
          );
          expect(state.availability, CapabilityAvailability.quarantined);
          expect(state.reason, CapabilityReason.schemaChanged);
          expect(state.operatorAlertActive, isTrue);
        }

        state = breaker.clearManualOverride(
          state,
          now: t0.add(const Duration(minutes: 10)),
        );
        expect(state.availability, CapabilityAvailability.enabled);
        expect(state.reason, CapabilityReason.none);
        expect(state.operatorAlertActive, isFalse);
      },
    );

    test(
      'sustained 403 authDrift quarantines at threshold and stays quarantined '
      'across passing probes',
      () {
        var state = breaker.recordProbe(
          CapabilityState.enabled,
          ProbeOutcome.authDrift,
          now: t0,
        );
        expect(state.availability, CapabilityAvailability.degraded);
        expect(state.reason, CapabilityReason.probeFailure);

        state = breaker.recordProbe(
          state,
          ProbeOutcome.authDrift,
          now: t0.add(const Duration(minutes: 1)),
        );
        expect(state.availability, CapabilityAvailability.quarantined);
        expect(state.reason, CapabilityReason.authDrift);
        expect(state.operatorAlertActive, isTrue);
        expect(state.requiresOperatorIntervention, isTrue);

        state = breaker.recordProbe(
          state,
          ProbeOutcome.success,
          now: t0.add(const Duration(minutes: 2)),
        );
        state = breaker.recordProbe(
          state,
          ProbeOutcome.success,
          now: t0.add(const Duration(minutes: 3)),
        );
        expect(state.availability, CapabilityAvailability.quarantined);
        expect(state.reason, CapabilityReason.authDrift);
        expect(state.operatorAlertActive, isTrue);
      },
    );
  });

  group('Manual override precedence', () {
    test('automated probes never override manualOverride state', () {
      var state = breaker.applyManualOverride(
        CapabilityState.enabled,
        availability: CapabilityAvailability.disabled,
        now: t0,
      );
      expect(state.availability, CapabilityAvailability.disabled);
      expect(state.reason, CapabilityReason.manualOverride);

      for (final outcome in ProbeOutcome.values) {
        final after = breaker.recordProbe(
          state,
          outcome,
          now: t0.add(const Duration(minutes: 1)),
        );
        expect(after, state, reason: outcome.name);
      }

      state = breaker.applyManualOverride(
        state,
        availability: CapabilityAvailability.enabled,
        now: t0.add(const Duration(minutes: 2)),
      );
      expect(
        breaker.recordProbe(
          state,
          ProbeOutcome.schemaChanged,
          now: t0.add(const Duration(minutes: 3)),
        ),
        state,
      );
    });
  });
}
