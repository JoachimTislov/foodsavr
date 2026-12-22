// ignore_for_file: depend_on_referenced_packages

import 'dart:async';

import 'package:clock/clock.dart';
import 'package:fake_async/fake_async.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/integration_capabilities.dart';
import 'package:foodsavr/contracts/loyalty_code.dart';
import 'package:foodsavr/features/loyalty_cards/loyalty_cards_controller.dart';
import 'package:foodsavr/features/loyalty_cards/models/loyalty_card_entry.dart';
import 'package:foodsavr/features/loyalty_cards/services/loyalty_card_store.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/i_integration_bff_client.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/source_adapter.dart';
import 'package:foodsavr/features/third_party_integration/services/integration_availability_evaluator.dart';
import 'package:foodsavr/features/third_party_integration/services/source_adapter_registry.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/platform/storage/local_key_value_store.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';

class _MockAuthService extends Mock implements IAuthService {}

class _FakeBffClient implements IIntegrationBffClient {
  @override
  bool isConfigured = true;

  @override
  Uri? get baseUri =>
      isConfigured ? Uri.parse('https://bff.example.com') : null;

  List<BffConnectionStatus> connections = const [];
  CapabilitiesSnapshot? capabilities;
  Object? connectionsError;
  Object? capabilitiesError;

  final List<({String sourceId, LoyaltyCodeMode? mode})> fetchCalls = [];
  Future<LoyaltyCodePayload> Function(String sourceId, LoyaltyCodeMode? mode)?
  onFetchLoyaltyCode;

  @override
  Future<List<BffConnectionStatus>> listConnections() async {
    if (connectionsError != null) throw connectionsError!;
    return connections;
  }

  @override
  Future<CapabilitiesSnapshot> fetchCapabilities() async {
    if (capabilitiesError != null) throw capabilitiesError!;
    return capabilities ?? CapabilitiesSnapshot.empty(DateTime.utc(2026));
  }

  @override
  Future<LoyaltyCodePayload> fetchLoyaltyCode(
    String sourceId, {
    LoyaltyCodeMode? mode,
  }) async {
    fetchCalls.add((sourceId: sourceId, mode: mode));
    if (onFetchLoyaltyCode != null) {
      return onFetchLoyaltyCode!(sourceId, mode);
    }
    throw const SourceException(SourceErrorKind.unavailable, 'offline');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeAdapter implements SourceAdapter {
  _FakeAdapter(this.id, this.displayName);

  @override
  final String id;

  @override
  final String displayName;

  @override
  String get logoPath => 'assets/logos/$id.svg';

  @override
  Set<SourceCapability> get capabilities => const {
    SourceCapability.loyaltyCode,
  };

  @override
  bool get usesWebView => false;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late _MockAuthService authService;
  late InMemoryLocalKeyValueStore localStore;
  late LoyaltyCardStore cardStore;
  late _FakeBffClient bffClient;
  late IntegrationAvailabilityEvaluator evaluator;
  late SourceAdapterRegistry registry;
  final logger = Logger(level: Level.off);

  String? currentUid = 'owner-1';

  setUp(() {
    currentUid = 'owner-1';
    authService = _MockAuthService();
    when(() => authService.getUserId()).thenAnswer((_) => currentUid);
    when(() => authService.currentUser).thenReturn(null);
    when(
      () => authService.authStateChanges,
    ).thenAnswer((_) => const Stream<User?>.empty());

    localStore = InMemoryLocalKeyValueStore();
    cardStore = LoyaltyCardStore(localStore);
    bffClient = _FakeBffClient();
    evaluator = const IntegrationAvailabilityEvaluator();
    registry = SourceAdapterRegistry([
      _FakeAdapter('rema', 'Rema 1000'),
      _FakeAdapter('coop', 'Coop'),
    ]);
  });

  LoyaltyCardsController buildController({
    Clock? clock,
    Duration refreshLeadTime = const Duration(seconds: 15),
    bool? isModuleEnabledOverride,
  }) => LoyaltyCardsController(
    authService,
    cardStore,
    bffClient,
    evaluator,
    registry,
    logger,
    clock: clock,
    refreshLeadTime: refreshLeadTime,
    isModuleEnabledOverride: isModuleEnabledOverride,
  );

  group('LoyaltyCardStore', () {
    test(
      'isolates manual and cached cards per owner and preserves manual on clearSourceCache',
      () async {
        await cardStore.saveManualStaticCard(
          'owner-a',
          chainName: 'Rema 1000',
          ean13: '4006381333931',
          sourceId: 'rema',
        );
        await cardStore.cacheStaticCode(
          'owner-a',
          'rema',
          'Rema 1000',
          const LoyaltyCodePayload(
            sourceId: 'rema',
            chainName: 'Rema 1000',
            format: LoyaltyCodeFormat.ean13,
            value: '7038010000010',
            mode: LoyaltyCodeMode.staticOffline,
          ),
        );
        await cardStore.saveManualStaticCard(
          'owner-b',
          chainName: 'Coop',
          ean13: '5901234123457',
          sourceId: 'coop',
        );

        final ownerACards = await cardStore.loadCards('owner-a');
        final ownerBCards = await cardStore.loadCards('owner-b');
        expect(ownerACards, hasLength(2));
        expect(ownerBCards, hasLength(1));
        expect(ownerBCards.single.chainName, 'Coop');

        await cardStore.clearSourceCache('owner-a', 'rema');
        final afterCacheClear = await cardStore.loadCards('owner-a');
        expect(afterCacheClear, hasLength(1));
        expect(afterCacheClear.single.origin, LoyaltyCardOrigin.manualStatic);

        await cardStore.clearAllForOwner('owner-a');
        expect(await cardStore.loadCards('owner-a'), isEmpty);
        expect(await cardStore.loadCards('owner-b'), hasLength(1));
      },
    );

    test('rejects invalid EAN-13 checksum when saving manual card', () async {
      expect(
        () => cardStore.saveManualStaticCard(
          'owner-a',
          chainName: 'Rema 1000',
          ean13: '7038010000018',
        ),
        throwsArgumentError,
      );
    });
  });

  group('LoyaltyCardsController', () {
    test(
      'supports local-only manual static EAN-13 add/edit/delete without BFF',
      () async {
        bffClient.isConfigured = false;
        final controller = buildController();
        addTearDown(controller.dispose);

        await controller.load();
        expect(controller.cards, isEmpty);

        final added = await controller.addManualStaticCard(
          chainName: 'Rema 1000',
          ean13: '4006381333931',
          sourceId: 'rema',
        );
        expect(controller.cards, hasLength(1));
        expect(controller.activeCard?.id, added.id);
        expect(controller.activeCode?.value, '4006381333931');
        expect(controller.activeCode?.isStatic, isTrue);

        final updated = await controller.updateManualStaticCard(
          id: added.id,
          chainName: 'Coop',
          ean13: '7038010000010',
          sourceId: 'coop',
        );
        expect(updated.chainName, 'Coop');
        expect(controller.activeCode?.value, '7038010000010');

        await controller.deleteCard(added.id);
        expect(controller.cards, isEmpty);
        expect(controller.activeCard, isNull);
        expect(controller.activeCode, isNull);
      },
    );

    test(
      'displays cached static barcode offline when BFF is unreachable',
      () async {
        await cardStore.cacheStaticCode(
          'owner-1',
          'rema',
          'Rema 1000',
          const LoyaltyCodePayload(
            sourceId: 'rema',
            chainName: 'Rema 1000',
            format: LoyaltyCodeFormat.ean13,
            value: '4006381333931',
            mode: LoyaltyCodeMode.staticOffline,
          ),
        );
        bffClient.connectionsError = const SourceException(
          SourceErrorKind.unavailable,
          'Network offline',
        );
        bffClient.capabilitiesError = const SourceException(
          SourceErrorKind.unavailable,
          'Network offline',
        );

        final controller = buildController();
        addTearDown(controller.dispose);

        await controller.load();
        expect(controller.cards, hasLength(1));
        expect(
          controller.activeCard?.origin,
          LoyaltyCardOrigin.bffCachedStatic,
        );
        expect(controller.activeCode?.value, '4006381333931');
        expect(controller.codeError, isNull);
        expect(bffClient.fetchCalls, isEmpty);
      },
    );

    test(
      'tracks rotating QR countdown, auto-refreshes ahead of expiry, and switches modes',
      () {
        fakeAsync((async) {
          final baseTime = DateTime.utc(2026, 12, 22, 10, 0, 0);
          final fakeClock = Clock(() => baseTime.add(async.elapsed));

          bffClient.connections = const [
            BffConnectionStatus(
              sourceId: 'rema',
              state: BffConnectionState.connected,
              capabilities: {SourceCapability.loyaltyCode},
            ),
          ];

          var counter = 0;
          bffClient.onFetchLoyaltyCode = (sourceId, mode) async {
            counter++;
            final now = fakeClock.now().toUtc();
            return LoyaltyCodePayload(
              sourceId: sourceId,
              chainName: 'Rema 1000',
              format: LoyaltyCodeFormat.qr,
              value: 'QR-TOKEN-$counter-${mode?.name}',
              mode: mode ?? LoyaltyCodeMode.bonusId,
              expiresAt: now.add(const Duration(seconds: 30)),
              ttlSeconds: 30,
              refreshable: true,
              fetchedAt: now,
            );
          };

          final controller = buildController(
            clock: fakeClock,
            refreshLeadTime: const Duration(seconds: 15),
          );
          unawaited(controller.load());
          async.flushMicrotasks();

          expect(controller.activeCode?.value, 'QR-TOKEN-1-bonusId');
          expect(controller.remaining?.inSeconds, 30);
          expect(bffClient.fetchCalls, hasLength(1));

          // Advance 10 seconds -> remaining is 20s (> 15s lead time): no refresh yet.
          async.elapse(const Duration(seconds: 10));
          expect(controller.remaining?.inSeconds, 20);
          expect(bffClient.fetchCalls, hasLength(1));

          // Advance 5 more seconds -> remaining is 15s (<= 15s): proactive auto-refresh!
          async.elapse(const Duration(seconds: 5));
          async.flushMicrotasks();
          expect(bffClient.fetchCalls, hasLength(2));
          expect(controller.activeCode?.value, 'QR-TOKEN-2-bonusId');
          expect(controller.remaining?.inSeconds, 30);

          // Mode switching fetches payment code.
          unawaited(controller.selectMode(LoyaltyCodeMode.payment));
          async.flushMicrotasks();
          expect(bffClient.fetchCalls, hasLength(3));
          expect(bffClient.fetchCalls.last.mode, LoyaltyCodeMode.payment);
          expect(controller.activeCode?.value, 'QR-TOKEN-3-payment');

          controller.dispose();
        });
      },
    );

    test(
      'quarantined loyaltyRotatingQr pauses auto-retries and keeps cached static EAN-13 usable',
      () {
        fakeAsync((async) {
          final baseTime = DateTime.utc(2026, 12, 22, 10, 0, 0);
          final fakeClock = Clock(() => baseTime.add(async.elapsed));

          unawaited(
            cardStore.cacheStaticCode(
              'owner-1',
              'rema',
              'Rema 1000',
              const LoyaltyCodePayload(
                sourceId: 'rema',
                chainName: 'Rema 1000',
                format: LoyaltyCodeFormat.ean13,
                value: '4006381333931',
                mode: LoyaltyCodeMode.staticOffline,
              ),
            ),
          );
          async.flushMicrotasks();

          bffClient.connections = const [
            BffConnectionStatus(
              sourceId: 'rema',
              state: BffConnectionState.connected,
              capabilities: {SourceCapability.loyaltyCode},
            ),
          ];
          bffClient.capabilities = CapabilitiesSnapshot(
            fetchedAt: baseTime,
            stores: const {
              'rema': StoreCapabilities(
                sourceId: 'rema',
                capabilities: {
                  IntegrationCapabilityKey.loyaltyRotatingQr: CapabilityState(
                    availability: CapabilityAvailability.quarantined,
                    reason: CapabilityReason.probeFailure,
                    retryAfter: Duration(minutes: 5),
                  ),
                },
              ),
            },
          );

          final controller = buildController(clock: fakeClock);
          unawaited(controller.load(initialSourceId: 'rema'));
          async.flushMicrotasks();

          expect(controller.isCapabilityUnavailable, isTrue);
          expect(controller.activeRotatingQrDecision?.pauseAutoRetries, isTrue);
          expect(
            controller.activeRotatingQrDecision?.canUseCachedStaticBarcode,
            isTrue,
          );
          expect(controller.isShowingCachedStaticFallback, isTrue);
          expect(controller.activeCode?.value, '4006381333931');
          expect(bffClient.fetchCalls, isEmpty);

          // Advance time — auto-retries stay paused.
          async.elapse(const Duration(seconds: 60));
          expect(bffClient.fetchCalls, isEmpty);

          controller.dispose();
        });
      },
    );

    test('surfaces offline error state and recovers on manual retry', () async {
      bffClient.connections = const [
        BffConnectionStatus(
          sourceId: 'rema',
          state: BffConnectionState.connected,
          capabilities: {SourceCapability.loyaltyCode},
        ),
      ];
      bffClient.onFetchLoyaltyCode = (_, _) async =>
          throw const SourceException(
            SourceErrorKind.unavailable,
            'No network',
          );

      final controller = buildController();
      addTearDown(controller.dispose);

      await controller.load();
      expect(controller.isOfflineError, isTrue);
      expect(controller.codeError, isNotNull);
      expect(controller.activeCode, isNull);

      bffClient.onFetchLoyaltyCode = (sourceId, mode) async =>
          LoyaltyCodePayload(
            sourceId: sourceId,
            chainName: 'Rema 1000',
            format: LoyaltyCodeFormat.qr,
            value: 'RECOVERED-QR',
            mode: mode ?? LoyaltyCodeMode.bonusId,
            expiresAt: DateTime.now().toUtc().add(const Duration(seconds: 60)),
            ttlSeconds: 60,
            refreshable: true,
          );

      await controller.refreshActiveCode();
      expect(controller.isOfflineError, isFalse);
      expect(controller.codeError, isNull);
      expect(controller.activeCode?.value, 'RECOVERED-QR');
    });
  });
}
