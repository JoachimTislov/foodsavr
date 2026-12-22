import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/contracts.dart';

void main() {
  group('CapabilityState', () {
    test('round-trips through JSON and exposes helper getters', () {
      final updatedAt = DateTime.utc(2026, 12, 22, 8, 30);
      final state = CapabilityState(
        availability: CapabilityAvailability.quarantined,
        reason: CapabilityReason.transientOutage,
        updatedAt: updatedAt,
        retryAfter: const Duration(minutes: 5),
        consecutiveFailures: 3,
        consecutivePasses: 1,
        operatorAlertActive: true,
      );

      final restored = CapabilityState.fromJson(state.toJson());
      expect(restored, state);
      expect(restored.hashCode, state.hashCode);
      expect(restored.isUsable, isFalse);
      expect(restored.isQuarantinedOrDisabled, isTrue);
      expect(restored.requiresOperatorIntervention, isFalse);
      expect(restored.isAutoRecoverable, isTrue);
    });

    test('parses all availabilities, reasons, and snake_case fields', () {
      for (final availability in CapabilityAvailability.values) {
        final parsed = CapabilityState.fromJson({
          'availability': availability.name,
        });
        expect(parsed.availability, availability);
        expect(parsed.reason, CapabilityReason.none);
      }

      const reasonCases = {
        'none': CapabilityReason.none,
        'manual_override': CapabilityReason.manualOverride,
        'probe_failure': CapabilityReason.probeFailure,
        'schema_changed': CapabilityReason.schemaChanged,
        'auth_drift': CapabilityReason.authDrift,
        'transient_outage': CapabilityReason.transientOutage,
        'canary_auth_expired': CapabilityReason.canaryAuthExpired,
      };
      for (final entry in reasonCases.entries) {
        final parsed = CapabilityState.fromJson({
          'availability': 'degraded',
          'reason': entry.key,
          'updated_at': '2026-12-22T09:00:00Z',
          'retry_after_seconds': 90,
          'consecutive_failures': 2,
          'consecutive_passes': 1,
          'operator_alert_active': true,
          'unknownExtraDebugField': 'ignored',
        });
        expect(parsed.reason, entry.value);
        expect(parsed.retryAfter, const Duration(seconds: 90));
        expect(parsed.consecutiveFailures, 2);
        expect(parsed.consecutivePasses, 1);
        expect(parsed.operatorAlertActive, isTrue);
        expect(parsed.isUsable, isTrue);
      }
    });

    test('classifies operator intervention vs auto-recoverable states', () {
      const schemaQuarantined = CapabilityState(
        availability: CapabilityAvailability.quarantined,
        reason: CapabilityReason.schemaChanged,
        operatorAlertActive: true,
      );
      expect(schemaQuarantined.requiresOperatorIntervention, isTrue);
      expect(schemaQuarantined.isAutoRecoverable, isFalse);

      const authDriftQuarantined = CapabilityState(
        availability: CapabilityAvailability.quarantined,
        reason: CapabilityReason.authDrift,
        operatorAlertActive: true,
      );
      expect(authDriftQuarantined.requiresOperatorIntervention, isTrue);
      expect(authDriftQuarantined.isAutoRecoverable, isFalse);

      const manualDisabled = CapabilityState(
        availability: CapabilityAvailability.disabled,
        reason: CapabilityReason.manualOverride,
      );
      expect(manualDisabled.requiresOperatorIntervention, isTrue);
      expect(manualDisabled.isQuarantinedOrDisabled, isTrue);
    });

    test('throws FormatException on invalid JSON fields', () {
      expect(
        () => CapabilityState.fromJson({'availability': 'unknown'}),
        throwsFormatException,
      );
      expect(
        () => CapabilityState.fromJson({
          'availability': 'enabled',
          'reason': 'not_a_reason',
        }),
        throwsFormatException,
      );
      expect(
        () => CapabilityState.fromJson({
          'availability': 'enabled',
          'retryAfterSeconds': -1,
        }),
        throwsFormatException,
      );
    });
  });

  group('StoreCapabilities', () {
    test(
      'supports per-capability granularity and manual override precedence',
      () {
        const store = StoreCapabilities(
          sourceId: 'chain-alpha',
          storeState: CapabilityState.enabled,
          capabilities: {
            IntegrationCapabilityKey.loyaltyRotatingQr: CapabilityState(
              availability: CapabilityAvailability.quarantined,
              reason: CapabilityReason.transientOutage,
              retryAfter: Duration(minutes: 5),
            ),
            IntegrationCapabilityKey.loyaltyStatic: CapabilityState.enabled,
            IntegrationCapabilityKey.receipts: CapabilityState.enabled,
          },
        );

        expect(
          store
              .stateFor(IntegrationCapabilityKey.loyaltyRotatingQr)
              .availability,
          CapabilityAvailability.quarantined,
        );
        expect(
          store.stateFor(IntegrationCapabilityKey.loyaltyStatic).availability,
          CapabilityAvailability.enabled,
        );
        expect(
          store.stateFor(IntegrationCapabilityKey.receipts).availability,
          CapabilityAvailability.enabled,
        );
        expect(
          store.stateFor(IntegrationCapabilityKey.productEnrichment),
          CapabilityState.enabled,
        );

        const overriddenStore = StoreCapabilities(
          sourceId: 'chain-alpha',
          storeState: CapabilityState(
            availability: CapabilityAvailability.disabled,
            reason: CapabilityReason.manualOverride,
          ),
          capabilities: {
            IntegrationCapabilityKey.loyaltyStatic: CapabilityState.enabled,
            IntegrationCapabilityKey.receipts: CapabilityState.enabled,
          },
        );
        expect(
          overriddenStore
              .stateFor(IntegrationCapabilityKey.loyaltyStatic)
              .availability,
          CapabilityAvailability.disabled,
        );
        expect(
          overriddenStore.stateFor(IntegrationCapabilityKey.receipts).reason,
          CapabilityReason.manualOverride,
        );
      },
    );

    test('ignores unknown capability keys safely', () {
      final store = StoreCapabilities.fromJson({
        'sourceId': 'chain-alpha',
        'capabilities': {
          'loyalty_static': {'availability': 'enabled'},
          'loyalty_rotating_qr': {
            'availability': 'quarantined',
            'reason': 'schema_changed',
          },
          'product_enrichment': {'availability': 'degraded'},
          'future_unknown_capability': {'availability': 'disabled'},
        },
      });

      expect(store.capabilities.keys, {
        IntegrationCapabilityKey.loyaltyStatic,
        IntegrationCapabilityKey.loyaltyRotatingQr,
        IntegrationCapabilityKey.productEnrichment,
      });
    });
  });

  group('CapabilitiesSnapshot', () {
    test('round-trips map format and parses list format cleanly', () {
      final fetchedAt = DateTime.utc(2026, 12, 22, 8, 45);
      final snapshot = CapabilitiesSnapshot(
        fetchedAt: fetchedAt,
        stores: {
          'chain-alpha': StoreCapabilities(
            sourceId: 'chain-alpha',
            storeState: CapabilityState(
              availability: CapabilityAvailability.enabled,
              updatedAt: fetchedAt,
            ),
            capabilities: {
              IntegrationCapabilityKey.loyaltyRotatingQr: CapabilityState(
                availability: CapabilityAvailability.quarantined,
                reason: CapabilityReason.transientOutage,
                retryAfter: const Duration(seconds: 300),
                consecutiveFailures: 3,
              ),
              IntegrationCapabilityKey.loyaltyStatic: CapabilityState.enabled,
              IntegrationCapabilityKey.receipts: CapabilityState.enabled,
            },
          ),
        },
      );

      final restored = CapabilitiesSnapshot.fromJson(snapshot.toJson());
      expect(restored, snapshot);
      expect(restored.hashCode, snapshot.hashCode);
      expect(restored.forStore('chain-alpha'), isNotNull);
      expect(restored.forStore('missing'), isNull);

      final fromList = CapabilitiesSnapshot.fromJson({
        'updated_at': '2026-12-22T08:45:00Z',
        'stores': [
          {
            'source_id': 'chain-beta',
            'store_state': {
              'availability': 'degraded',
              'reason': 'probe_failure',
            },
            'capabilities': {
              'receipts': {
                'availability': 'degraded',
                'reason': 'probe_failure',
              },
              'loyalty_static': {'availability': 'enabled'},
            },
          },
        ],
      });
      expect(fromList.fetchedAt, fetchedAt);
      expect(
        fromList
            .forStore('chain-beta')!
            .stateFor(IntegrationCapabilityKey.receipts)
            .availability,
        CapabilityAvailability.degraded,
      );
      expect(
        fromList
            .forStore('chain-beta')!
            .stateFor(IntegrationCapabilityKey.loyaltyStatic)
            .availability,
        CapabilityAvailability.enabled,
      );
    });

    test('empty() builds empty snapshot and rejects missing stores field', () {
      final at = DateTime.utc(2026, 12, 22, 9);
      final empty = CapabilitiesSnapshot.empty(at);
      expect(empty.fetchedAt, at);
      expect(empty.stores, isEmpty);

      expect(
        () => CapabilitiesSnapshot.fromJson({'unexpected': true}),
        throwsFormatException,
      );
    });
  });
}
