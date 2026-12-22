import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/integration_capabilities.dart';
import 'package:foodsavr/features/third_party_integration/services/integration_availability_evaluator.dart';

void main() {
  const evaluator = IntegrationAvailabilityEvaluator();
  final now = DateTime.utc(2026, 12, 22, 9, 0);

  group('IntegrationAvailabilityEvaluator precedence', () {
    test(
      'Remote Config kill switch overrides BFF manual override and enabled state',
      () {
        final snapshot = CapabilitiesSnapshot(
          fetchedAt: now,
          stores: {
            'chain-alpha': const StoreCapabilities(
              sourceId: 'chain-alpha',
              storeState: CapabilityState.enabled,
              capabilities: {
                IntegrationCapabilityKey.loyaltyStatic: CapabilityState(
                  availability: CapabilityAvailability.enabled,
                  reason: CapabilityReason.manualOverride,
                ),
              },
            ),
          },
        );

        final decision = evaluator.evaluate(
          sourceId: 'chain-alpha',
          capability: IntegrationCapabilityKey.loyaltyStatic,
          snapshot: snapshot,
          isRemoteConfigModuleEnabled: false,
          isAlreadyConnected: true,
        );

        expect(decision.availability, CapabilityAvailability.disabled);
        expect(decision.reason, CapabilityReason.manualOverride);
        expect(decision.disabledByRemoteConfig, isTrue);
        expect(decision.canStartNewConnection, isFalse);
        expect(decision.showTemporarilyUnavailable, isTrue);
        expect(decision.pauseAutoRetries, isTrue);
        expect(decision.canDisconnect, isTrue);
        expect(decision.canUseCachedStaticBarcode, isFalse);
      },
    );

    test(
      'BFF manual override overrides automated probe state at store level',
      () {
        final snapshot = CapabilitiesSnapshot(
          fetchedAt: now,
          stores: {
            'chain-alpha': const StoreCapabilities(
              sourceId: 'chain-alpha',
              storeState: CapabilityState(
                availability: CapabilityAvailability.disabled,
                reason: CapabilityReason.manualOverride,
              ),
              capabilities: {
                IntegrationCapabilityKey.receipts: CapabilityState.enabled,
              },
            ),
          },
        );

        final decision = evaluator.evaluate(
          sourceId: 'chain-alpha',
          capability: IntegrationCapabilityKey.receipts,
          snapshot: snapshot,
          isRemoteConfigModuleEnabled: true,
          isAlreadyConnected: false,
        );

        expect(decision.availability, CapabilityAvailability.disabled);
        expect(decision.reason, CapabilityReason.manualOverride);
        expect(decision.disabledByRemoteConfig, isFalse);
        expect(decision.canStartNewConnection, isFalse);
        expect(decision.showTemporarilyUnavailable, isTrue);
        expect(decision.pauseAutoRetries, isTrue);
        expect(decision.canDisconnect, isFalse);
      },
    );
  });

  group('Client UX guarantees', () {
    test(
      'quarantined capability blocks new Connect for unconnected users while '
      'preserving Disconnect and cached static barcode for connected users',
      () {
        final snapshot = CapabilitiesSnapshot(
          fetchedAt: now,
          stores: {
            'chain-alpha': const StoreCapabilities(
              sourceId: 'chain-alpha',
              capabilities: {
                IntegrationCapabilityKey.loyaltyRotatingQr: CapabilityState(
                  availability: CapabilityAvailability.quarantined,
                  reason: CapabilityReason.transientOutage,
                  retryAfter: Duration(minutes: 5),
                ),
                IntegrationCapabilityKey.loyaltyStatic: CapabilityState.enabled,
                IntegrationCapabilityKey.receipts: CapabilityState.enabled,
              },
            ),
          },
        );

        final unconnectedQr = evaluator.evaluate(
          sourceId: 'chain-alpha',
          capability: IntegrationCapabilityKey.loyaltyRotatingQr,
          snapshot: snapshot,
          isAlreadyConnected: false,
        );
        expect(unconnectedQr.availability, CapabilityAvailability.quarantined);
        expect(unconnectedQr.canStartNewConnection, isFalse);
        expect(unconnectedQr.showTemporarilyUnavailable, isTrue);
        expect(unconnectedQr.pauseAutoRetries, isTrue);
        expect(unconnectedQr.canDisconnect, isFalse);
        expect(unconnectedQr.canUseCachedStaticBarcode, isFalse);
        expect(unconnectedQr.retryAfter, const Duration(minutes: 5));

        final connectedQrWithoutCache = evaluator.evaluate(
          sourceId: 'chain-alpha',
          capability: IntegrationCapabilityKey.loyaltyRotatingQr,
          snapshot: snapshot,
          isAlreadyConnected: true,
          hasCachedStaticBarcode: false,
        );
        expect(
          connectedQrWithoutCache.availability,
          CapabilityAvailability.quarantined,
        );
        expect(connectedQrWithoutCache.canStartNewConnection, isFalse);
        expect(connectedQrWithoutCache.showTemporarilyUnavailable, isTrue);
        expect(connectedQrWithoutCache.pauseAutoRetries, isTrue);
        expect(connectedQrWithoutCache.canDisconnect, isTrue);
        expect(connectedQrWithoutCache.canUseCachedStaticBarcode, isFalse);

        final connectedQrWithCache = evaluator.evaluate(
          sourceId: 'chain-alpha',
          capability: IntegrationCapabilityKey.loyaltyRotatingQr,
          snapshot: snapshot,
          isAlreadyConnected: true,
          hasCachedStaticBarcode: true,
        );
        expect(
          connectedQrWithCache.availability,
          CapabilityAvailability.quarantined,
        );
        expect(connectedQrWithCache.canDisconnect, isTrue);
        expect(connectedQrWithCache.canUseCachedStaticBarcode, isTrue);

        final connectedStatic = evaluator.evaluate(
          sourceId: 'chain-alpha',
          capability: IntegrationCapabilityKey.loyaltyStatic,
          snapshot: snapshot,
          isAlreadyConnected: true,
          hasCachedStaticBarcode: true,
        );
        expect(connectedStatic.availability, CapabilityAvailability.enabled);
        expect(connectedStatic.canStartNewConnection, isTrue);
        expect(connectedStatic.showTemporarilyUnavailable, isFalse);
        expect(connectedStatic.pauseAutoRetries, isFalse);
        expect(connectedStatic.canDisconnect, isTrue);
        expect(connectedStatic.canUseCachedStaticBarcode, isTrue);
      },
    );

    test('defaults cleanly to enabled when snapshot or store is absent', () {
      final decision = evaluator.evaluate(
        sourceId: 'chain-unknown',
        capability: IntegrationCapabilityKey.receipts,
        snapshot: null,
        isAlreadyConnected: false,
      );

      expect(decision.availability, CapabilityAvailability.enabled);
      expect(decision.reason, CapabilityReason.none);
      expect(decision.canStartNewConnection, isTrue);
      expect(decision.showTemporarilyUnavailable, isFalse);
      expect(decision.pauseAutoRetries, isFalse);
      expect(decision.canDisconnect, isFalse);
    });
  });
}
