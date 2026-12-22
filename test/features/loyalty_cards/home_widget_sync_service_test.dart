// ignore_for_file: depend_on_referenced_packages

import 'package:clock/clock.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/contracts/integration_capabilities.dart';
import 'package:foodsavr/contracts/loyalty_code.dart';
import 'package:foodsavr/features/loyalty_cards/loyalty_cards_controller.dart';
import 'package:foodsavr/features/loyalty_cards/models/home_widget_payload.dart';
import 'package:foodsavr/features/loyalty_cards/models/loyalty_card_entry.dart';
import 'package:foodsavr/features/loyalty_cards/services/home_widget_bridge.dart';
import 'package:foodsavr/features/loyalty_cards/services/home_widget_sync_service.dart';
import 'package:foodsavr/features/loyalty_cards/services/loyalty_card_store.dart';
import 'package:foodsavr/features/loyalty_cards/services/loyalty_cards_erasure_handler.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/i_integration_bff_client.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/i_oauth_service.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/source_adapter.dart';
import 'package:foodsavr/features/third_party_integration/models/connection_model.dart';
import 'package:foodsavr/features/third_party_integration/oauth_controller.dart';
import 'package:foodsavr/features/third_party_integration/services/integration_availability_evaluator.dart';
import 'package:foodsavr/features/third_party_integration/services/source_adapter_registry.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/platform/storage/local_key_value_store.dart';
import 'package:foodsavr/utils/sign_out_flow.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../support/localized_app.dart';

class _MockAuthService extends Mock implements IAuthService {}

class _RecordingBridge implements HomeWidgetPlatformBridge {
  @override
  bool isSupported = true;

  final List<HomeWidgetPayload> writes = [];
  int clearCount = 0;
  Object? clearError;

  @override
  Future<void> writePayload(HomeWidgetPayload payload) async {
    writes.add(payload);
  }

  @override
  Future<void> clearPayload() async {
    clearCount++;
    if (clearError != null) throw clearError!;
  }
}

class _ThrowingClearHomeWidgetSyncService extends HomeWidgetSyncService {
  _ThrowingClearHomeWidgetSyncService(super.logger, {super.bridge});

  @override
  Future<void> clear() async {
    throw StateError('widget clear failed');
  }
}

class _FakeBffClient implements IIntegrationBffClient {
  @override
  bool isConfigured = true;

  @override
  Uri? get baseUri =>
      isConfigured ? Uri.parse('https://bff.example.com') : null;

  List<BffConnectionStatus> connections = const [];
  CapabilitiesSnapshot? capabilities;
  Future<LoyaltyCodePayload> Function(String sourceId, LoyaltyCodeMode? mode)?
  onFetchLoyaltyCode;
  final List<String> disconnected = [];

  @override
  Future<List<BffConnectionStatus>> listConnections() async => connections;

  @override
  Future<CapabilitiesSnapshot> fetchCapabilities() async =>
      capabilities ?? CapabilitiesSnapshot.empty(DateTime.utc(2026));

  @override
  Future<LoyaltyCodePayload> fetchLoyaltyCode(
    String sourceId, {
    LoyaltyCodeMode? mode,
  }) async {
    if (onFetchLoyaltyCode != null) {
      return onFetchLoyaltyCode!(sourceId, mode);
    }
    throw const SourceException(SourceErrorKind.unavailable, 'offline');
  }

  @override
  Future<void> disconnect(String sourceId) async {
    disconnected.add(sourceId);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeAdapter implements SourceAdapter {
  _FakeAdapter(this.id, this.displayName, {this.onDisconnect});

  @override
  final String id;

  @override
  final String displayName;

  final Future<void> Function({String? account})? onDisconnect;

  @override
  String get logoPath => 'assets/logos/$id.svg';

  @override
  Set<SourceCapability> get capabilities => const {
    SourceCapability.loyaltyCode,
  };

  @override
  bool get usesWebView => false;

  int disconnectCalls = 0;

  @override
  Future<Connection?> connection() async => null;

  @override
  Future<void> disconnect({String? account}) async {
    disconnectCalls++;
    await onDisconnect?.call(account: account);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeOAuthService implements IOAuthService {
  @override
  String? signedInAccount = 'owner-1';

  @override
  int signedInSession = 1;

  @override
  WebViewController get webViewController => throw UnimplementedError();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(setUpLocalizedApp);

  late _MockAuthService authService;
  late InMemoryLocalKeyValueStore localStore;
  late LoyaltyCardStore cardStore;
  late _FakeBffClient bffClient;
  late _RecordingBridge bridge;
  late HomeWidgetSyncService syncService;
  final fixedClock = Clock.fixed(DateTime.utc(2026, 12, 22, 10, 0));
  final logger = Logger(level: Level.off);

  setUp(() {
    authService = _MockAuthService();
    when(() => authService.getUserId()).thenReturn('owner-1');
    when(() => authService.currentUser).thenReturn(null);
    when(
      () => authService.authStateChanges,
    ).thenAnswer((_) => const Stream<User?>.empty());
    when(() => authService.signOut()).thenAnswer((_) async {});

    localStore = InMemoryLocalKeyValueStore();
    cardStore = LoyaltyCardStore(localStore, clock: fixedClock);
    bffClient = _FakeBffClient();
    bridge = _RecordingBridge();
    syncService = HomeWidgetSyncService(
      logger,
      bridge: bridge,
      clock: fixedClock,
    );
  });

  group('HomeWidgetPayload', () {
    test('round-trips JSON cleanly and strips invalid or rotating secrets', () {
      final rotatingEntry = LoyaltyCardEntry(
        id: 'bff:rema',
        sourceId: 'rema',
        chainName: 'Rema 1000',
        origin: LoyaltyCardOrigin.bffConnected,
        staticPayload: const LoyaltyCodePayload(
          sourceId: 'rema',
          chainName: 'Rema 1000',
          format: LoyaltyCodeFormat.qr,
          value: 'SECRET_ROTATING_TOKEN_XYZ',
          mode: LoyaltyCodeMode.bonusId,
          refreshable: true,
        ),
        supportsRotatingQr: true,
        supportedModes: const [
          LoyaltyCodeMode.bonusId,
          LoyaltyCodeMode.payment,
        ],
        updatedAt: DateTime.utc(2026, 12, 22, 9, 55),
      );

      final manualEntry = LoyaltyCardEntry(
        id: 'manual_1',
        sourceId: 'manual:manual_1',
        chainName: 'Coop',
        origin: LoyaltyCardOrigin.manualStatic,
        staticPayload: const LoyaltyCodePayload(
          sourceId: 'manual:manual_1',
          chainName: 'Coop',
          format: LoyaltyCodeFormat.ean13,
          value: '4006381333931',
          mode: LoyaltyCodeMode.staticOffline,
        ),
        supportsRotatingQr: false,
        supportedModes: const [LoyaltyCodeMode.staticOffline],
        updatedAt: DateTime.utc(2026, 12, 22, 9, 56),
      );

      final payload = HomeWidgetPayload.fromCards(
        [rotatingEntry, manualEntry],
        activeCardId: 'manual_1',
        updatedAt: DateTime.utc(2026, 12, 22, 10, 0),
      );

      final jsonString = payload.toJsonString();
      expect(jsonString.contains('SECRET_ROTATING_TOKEN_XYZ'), isFalse);

      final decoded = HomeWidgetPayload.fromJsonString(jsonString);
      expect(decoded, payload);
      expect(decoded.schemaVersion, 1);
      expect(decoded.activeCardId, 'manual_1');
      expect(decoded.cards, hasLength(2));

      final rema = decoded.cards[0];
      expect(rema.cardId, 'bff:rema');
      expect(rema.sourceId, 'rema');
      expect(rema.staticEan13, isNull);
      expect(rema.isRotatingQr, isTrue);
      expect(rema.deepLinkUri, 'foodsavr://cards?source=rema');

      final coop = decoded.cards[1];
      expect(coop.cardId, 'manual_1');
      expect(coop.sourceId, isNull);
      expect(coop.staticEan13, '4006381333931');
      expect(coop.isRotatingQr, isFalse);
      expect(coop.deepLinkUri, 'foodsavr://cards?card=manual_1');
    });

    test('fromJson drops invalid EAN-13 strings in staticEan13', () {
      final decoded = HomeWidgetPayload.fromJson({
        'schemaVersion': 1,
        'activeCardId': 'c1',
        'updatedAt': '2026-12-22T10:00:00Z',
        'cards': [
          {
            'cardId': 'c1',
            'sourceId': 'rema',
            'chainName': 'Rema 1000',
            'staticEan13': 'bad-secret-token',
            'isRotatingQr': true,
            'deepLinkUri': 'foodsavr://cards?source=rema',
            'updatedAt': '2026-12-22T10:00:00Z',
          },
        ],
      });

      expect(decoded.cards.single.staticEan13, isNull);
    });
  });

  group('MethodChannelHomeWidgetBridge', () {
    test(
      'invokes MethodChannel when supported and no-ops when unsupported',
      () async {
        const channel = MethodChannel(HomeWidgetPayload.methodChannelName);
        final calls = <MethodCall>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              calls.add(call);
              return null;
            });
        addTearDown(
          () => TestDefaultBinaryMessengerBinding
              .instance
              .defaultBinaryMessenger
              .setMockMethodCallHandler(channel, null),
        );

        final unsupported = MethodChannelHomeWidgetBridge(
          channel: channel,
          isSupportedOverride: false,
        );
        final payload = HomeWidgetPayload(
          cards: [
            HomeWidgetCardSnapshot(
              cardId: 'c1',
              chainName: 'Rema 1000',
              staticEan13: '4006381333931',
              isRotatingQr: false,
              deepLinkUri: 'foodsavr://cards?card=c1',
              updatedAt: DateTime.utc(2026, 12, 22),
            ),
          ],
          activeCardId: 'c1',
          updatedAt: DateTime.utc(2026, 12, 22),
        );
        await unsupported.writePayload(payload);
        await unsupported.clearPayload();
        expect(calls, isEmpty);

        final supported = MethodChannelHomeWidgetBridge(
          channel: channel,
          isSupportedOverride: true,
        );
        await supported.writePayload(payload);
        await supported.clearPayload();

        expect(calls, hasLength(2));
        expect(calls[0].method, 'updateWidgetPayload');
        final args0 = Map<String, dynamic>.from(calls[0].arguments as Map);
        expect(args0['appGroupId'], HomeWidgetPayload.iosAppGroupId);
        expect(args0['storageKey'], HomeWidgetPayload.payloadStorageKey);
        expect(args0['payloadJson'], isA<String>());
        expect(calls[1].method, 'clearWidgetPayload');
      },
    );
  });

  group('HomeWidgetSyncService', () {
    test('no-ops on unsupported platforms (web/desktop)', () async {
      bridge.isSupported = false;
      await syncService.syncCards([
        LoyaltyCardEntry(
          id: 'manual_1',
          sourceId: 'manual:manual_1',
          chainName: 'Coop',
          origin: LoyaltyCardOrigin.manualStatic,
          staticPayload: const LoyaltyCodePayload(
            sourceId: 'manual:manual_1',
            chainName: 'Coop',
            format: LoyaltyCodeFormat.ean13,
            value: '4006381333931',
            mode: LoyaltyCodeMode.staticOffline,
          ),
          updatedAt: DateTime.utc(2026, 12, 22),
        ),
      ]);
      await syncService.clear();

      expect(bridge.writes, isEmpty);
      expect(bridge.clearCount, 0);
    });

    test(
      'syncs on add, edit, select, and clears when last card deleted',
      () async {
        final controller = LoyaltyCardsController(
          authService,
          cardStore,
          bffClient,
          const IntegrationAvailabilityEvaluator(),
          SourceAdapterRegistry([_FakeAdapter('rema', 'Rema 1000')]),
          logger,
          homeWidgetSync: syncService,
          clock: fixedClock,
        );
        addTearDown(controller.dispose);

        await controller.load();
        expect(bridge.clearCount, 1);

        final card1 = await controller.addManualStaticCard(
          chainName: 'Rema 1000',
          ean13: '4006381333931',
        );
        expect(bridge.writes, hasLength(1));
        expect(bridge.writes.last.activeCardId, card1.id);
        expect(bridge.writes.last.cards.single.staticEan13, '4006381333931');

        final card2 = await controller.addManualStaticCard(
          chainName: 'Coop',
          ean13: '7038010000010',
        );
        expect(bridge.writes, hasLength(2));
        expect(bridge.writes.last.activeCardId, card2.id);
        expect(bridge.writes.last.cards, hasLength(2));

        await controller.selectCard(card1.id);
        expect(bridge.writes, hasLength(3));
        expect(bridge.writes.last.activeCardId, card1.id);

        await controller.updateManualStaticCard(
          id: card1.id,
          chainName: 'Rema 1000 Updated',
          ean13: '5901234123457',
        );
        expect(bridge.writes, hasLength(4));
        expect(
          bridge.writes.last.cards
              .firstWhere((c) => c.cardId == card1.id)
              .chainName,
          'Rema 1000 Updated',
        );
        expect(
          bridge.writes.last.cards
              .firstWhere((c) => c.cardId == card1.id)
              .staticEan13,
          '5901234123457',
        );

        await controller.deleteCard(card1.id);
        expect(bridge.writes, hasLength(5));
        expect(bridge.writes.last.cards, hasLength(1));

        await controller.deleteCard(card2.id);
        expect(bridge.clearCount, 2);
      },
    );

    test(
      'syncs rotating QR card without storing raw rotating code and caches static BFF payload',
      () async {
        bffClient.connections = [
          BffConnectionStatus(
            sourceId: 'rema',
            state: BffConnectionState.connected,
            capabilities: const {SourceCapability.loyaltyCode},
            updatedAt: DateTime.utc(2026, 12, 22, 10),
          ),
        ];
        var returnStatic = false;
        bffClient.onFetchLoyaltyCode = (sourceId, mode) async {
          if (returnStatic) {
            return const LoyaltyCodePayload(
              sourceId: 'rema',
              chainName: 'Rema 1000',
              format: LoyaltyCodeFormat.ean13,
              value: '4006381333931',
              mode: LoyaltyCodeMode.staticOffline,
            );
          }
          return LoyaltyCodePayload(
            sourceId: 'rema',
            chainName: 'Rema 1000',
            format: LoyaltyCodeFormat.qr,
            value: 'ROTATING_SECRET_QR_999',
            mode: LoyaltyCodeMode.bonusId,
            expiresAt: DateTime.utc(2026, 12, 22, 10, 1),
            ttlSeconds: 60,
            refreshable: true,
          );
        };

        final controller = LoyaltyCardsController(
          authService,
          cardStore,
          bffClient,
          const IntegrationAvailabilityEvaluator(),
          SourceAdapterRegistry([_FakeAdapter('rema', 'Rema 1000')]),
          logger,
          homeWidgetSync: syncService,
          clock: fixedClock,
        );
        addTearDown(controller.dispose);

        await controller.load();
        expect(bridge.writes, hasLength(1));
        expect(
          bridge.writes.last.toJsonString().contains('ROTATING_SECRET_QR_999'),
          isFalse,
        );
        expect(bridge.writes.last.cards.single.isRotatingQr, isTrue);
        expect(bridge.writes.last.cards.single.staticEan13, isNull);
        expect(
          bridge.writes.last.cards.single.deepLinkUri,
          'foodsavr://cards?source=rema',
        );

        returnStatic = true;
        await controller.refreshActiveCode();
        expect(bridge.writes, hasLength(2));
        expect(bridge.writes.last.cards.single.staticEan13, '4006381333931');
      },
    );

    test(
      'OAuthController.disconnect clears cached BFF code and re-syncs/clears widget',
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
        await cardStore.saveManualStaticCard(
          'owner-1',
          chainName: 'Coop',
          ean13: '7038010000010',
        );

        final remaAdapter = _FakeAdapter('rema', 'Rema 1000');
        final oauthController = OAuthController(
          _FakeOAuthService(),
          logger,
          sources: SourceAdapterRegistry([remaAdapter]),
          bffClient: bffClient,
          loyaltyCardStore: cardStore,
          homeWidgetSync: syncService,
          isWebOverride: false,
        );

        await oauthController.disconnect('rema', account: 'owner-1');
        expect(remaAdapter.disconnectCalls, 1);
        final remaining = await cardStore.loadCards('owner-1');
        expect(remaining, hasLength(1));
        expect(remaining.single.chainName, 'Coop');

        expect(bridge.writes, hasLength(1));
        expect(bridge.writes.last.cards, hasLength(1));
        expect(bridge.writes.last.cards.single.chainName, 'Coop');

        // Removing the manual card and disconnecting Coop clears widget completely.
        await cardStore.deleteCard('owner-1', remaining.single.id);
        await syncService.onSourceDisconnected('owner-1', 'coop', cardStore);
        expect(bridge.clearCount, 1);
      },
    );

    testWidgets(
      'SignOutFlow clears widget storage and swallows widget-clear errors',
      (tester) async {
        await pumpLocalized(
          tester,
          Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => SignOutFlow(
                  authService,
                  logger,
                  homeWidgetSync: syncService,
                ).run(context),
                child: const Text('signout'),
              ),
            ),
          ),
        );

        await tester.tap(find.text('signout'));
        await tester.pumpAndSettle();

        verify(() => authService.signOut()).called(1);
        expect(bridge.clearCount, 1);

        // Even if bridge throws, signOut still completes without error snackbar.
        bridge.clearError = StateError('widget channel unavailable');
        await tester.tap(find.text('signout'));
        await tester.pumpAndSettle();

        expect(bridge.clearCount, 2);
        expect(
          find.text('Failed to sign out. Please try again.'),
          findsNothing,
        );
      },
    );

    test(
      'onSourceDisconnected removes store A while keeping store B rotating-QR entry',
      () async {
        final storeACard = LoyaltyCardEntry(
          id: 'bff:storeA',
          sourceId: 'storeA',
          chainName: 'Store A',
          origin: LoyaltyCardOrigin.bffConnected,
          supportsRotatingQr: true,
          supportedModes: const [LoyaltyCodeMode.bonusId],
          updatedAt: DateTime.utc(2026, 12, 22, 10),
        );
        final storeBCard = LoyaltyCardEntry(
          id: 'bff:storeB',
          sourceId: 'storeB',
          chainName: 'Store B',
          origin: LoyaltyCardOrigin.bffConnected,
          supportsRotatingQr: true,
          supportedModes: const [LoyaltyCodeMode.bonusId],
          updatedAt: DateTime.utc(2026, 12, 22, 10),
        );

        await syncService.syncCards(
          [storeACard, storeBCard],
          activeCardId: storeACard.id,
          ownerId: 'owner-1',
        );
        expect(bridge.writes, hasLength(1));
        expect(bridge.writes.last.cards, hasLength(2));

        await syncService.onSourceDisconnected('owner-1', 'storeA', cardStore);

        expect(bridge.clearCount, 0);
        expect(bridge.writes, hasLength(2));
        final updated = bridge.writes.last;
        expect(updated.cards, hasLength(1));
        expect(updated.cards.single.cardId, 'bff:storeB');
        expect(updated.cards.single.sourceId, 'storeB');
        expect(updated.cards.single.isRotatingQr, isTrue);
        expect(updated.activeCardId, 'bff:storeB');

        // Disconnecting the last remaining connected store clears the widget.
        await syncService.onSourceDisconnected('owner-1', 'storeB', cardStore);
        expect(bridge.clearCount, 1);
      },
    );

    test(
      'OAuthController.disconnect does not overwrite widget when another user signs in mid-disconnect',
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
        await cardStore.saveManualStaticCard(
          'owner-2',
          chainName: 'Coop',
          ean13: '7038010000010',
        );

        final oauthService = _FakeOAuthService()..signedInAccount = 'owner-1';
        final invalidated = <String>[];
        final remaAdapter = _FakeAdapter(
          'rema',
          'Rema 1000',
          onDisconnect: ({account}) async {
            // Simulate user switching to owner-2 while disconnect is in flight.
            oauthService.signedInAccount = 'owner-2';
          },
        );
        final oauthController = OAuthController(
          oauthService,
          logger,
          sources: SourceAdapterRegistry([remaAdapter]),
          bffClient: bffClient,
          loyaltyCardStore: cardStore,
          homeWidgetSync: syncService,
          isWebOverride: false,
          onSourceDisconnected: (id) async => invalidated.add(id),
        );

        await oauthController.disconnect('rema', account: 'owner-1');

        expect(remaAdapter.disconnectCalls, 1);
        expect(invalidated, isEmpty);
        expect(await cardStore.loadCards('owner-1'), isEmpty);
        expect(await cardStore.loadCards('owner-2'), hasLength(1));
        expect(bridge.writes, isEmpty);
        expect(bridge.clearCount, 0);
      },
    );
  });

  group('LoyaltyCardsErasureHandler', () {
    test(
      'erase clears LoyaltyCardStore (including FlutterSecureStorage) and HomeWidgetSyncService',
      () async {
        FlutterSecureStorage.setMockInitialValues({});
        const secureStorage = FlutterSecureStorage();
        final secureStore = LoyaltyCardStore(
          localStore,
          secureStorage: secureStorage,
          clock: fixedClock,
        );

        await secureStore.saveManualStaticCard(
          'uid-1',
          chainName: 'Rema 1000',
          ean13: '4006381333931',
        );
        await localStore
            .scopeForOwner('loyalty_cards', const OwnerId('uid-1'))
            .setString('cards', '[{"id":"legacy"}]');
        await secureStore.saveManualStaticCard(
          'uid-2',
          chainName: 'Coop',
          ean13: '7038010000010',
        );

        final handler = LoyaltyCardsErasureHandler(secureStore, syncService);
        await handler.erase(const OwnerId('uid-1'));

        expect(await secureStore.loadCards('uid-1'), isEmpty);
        expect(
          await secureStorage.readAll(),
          isNot(contains('loyalty_cards.uid-1.cards')),
        );
        expect(
          await localStore
              .scopeForOwner('loyalty_cards', const OwnerId('uid-1'))
              .getString('cards'),
          isNull,
        );
        expect(await secureStore.loadCards('uid-2'), hasLength(1));
        expect(bridge.clearCount, 1);
      },
    );

    test(
      'erase does not throw when HomeWidgetSyncService.clear fails',
      () async {
        await cardStore.saveManualStaticCard(
          'uid-1',
          chainName: 'Rema 1000',
          ean13: '4006381333931',
        );
        final throwingSync = _ThrowingClearHomeWidgetSyncService(
          logger,
          bridge: bridge,
        );
        final handler = LoyaltyCardsErasureHandler(cardStore, throwingSync);

        await expectLater(handler.erase(const OwnerId('uid-1')), completes);
        expect(await cardStore.loadCards('uid-1'), isEmpty);
      },
    );
  });
}
