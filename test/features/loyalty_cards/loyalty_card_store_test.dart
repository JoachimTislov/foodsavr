// ignore_for_file: depend_on_referenced_packages

import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/contracts/loyalty_code.dart';
import 'package:foodsavr/features/loyalty_cards/models/loyalty_card_entry.dart';
import 'package:foodsavr/features/loyalty_cards/services/loyalty_card_store.dart';
import 'package:foodsavr/platform/storage/local_key_value_store.dart';
import 'package:mocktail/mocktail.dart';

import 'support/leftover_manual_card.dart';

class _MockSecureStorage extends Mock implements FlutterSecureStorage {}

void main() {
  late InMemoryLocalKeyValueStore localStore;
  late LoyaltyCardStore cardStore;

  setUp(() {
    localStore = InMemoryLocalKeyValueStore();
    cardStore = LoyaltyCardStore(localStore);
  });

  const cachedRema = LoyaltyCodePayload(
    sourceId: 'rema',
    chainName: 'Rema 1000',
    format: LoyaltyCodeFormat.ean13,
    value: '7038010000010',
    mode: LoyaltyCodeMode.staticOffline,
  );

  group('LoyaltyCardStore', () {
    test(
      'erases leftover manuals on load, isolates cached cards per owner, and keeps the other source on clearSourceCache',
      () async {
        await seedLeftoverManualCards(localStore, 'owner-a', [
          leftoverManualCard(
            id: 'manual_rema',
            sourceId: 'rema',
            chainName: 'Rema 1000',
            ean13: '4006381333931',
          ),
        ]);
        await cardStore.cacheStaticCode(
          'owner-a',
          'rema',
          'Rema 1000',
          cachedRema,
        );
        await seedLeftoverManualCards(localStore, 'owner-b', [
          leftoverManualCard(
            id: 'manual_coop',
            sourceId: 'coop',
            chainName: 'Coop',
            ean13: '5901234123457',
          ),
        ]);
        await cardStore.cacheStaticCode(
          'owner-b',
          'coop',
          'Coop',
          const LoyaltyCodePayload(
            sourceId: 'coop',
            chainName: 'Coop',
            format: LoyaltyCodeFormat.ean13,
            value: '5901234123457',
            mode: LoyaltyCodeMode.staticOffline,
          ),
        );

        final ownerACards = await cardStore.loadCards('owner-a');
        final ownerBCards = await cardStore.loadCards('owner-b');
        expect(ownerACards, hasLength(1));
        expect(ownerACards.single.origin, LoyaltyCardOrigin.bffCachedStatic);
        expect(ownerBCards, hasLength(1));
        expect(ownerBCards.single.chainName, 'Coop');
        expect(
          await localStore
              .scopeForOwner('loyalty_cards', const OwnerId('owner-a'))
              .getString('cards'),
          isNot(contains('manualStatic')),
        );
        expect(
          await localStore
              .scopeForOwner('loyalty_cards', const OwnerId('owner-b'))
              .getString('cards'),
          isNot(contains('manualStatic')),
        );

        await cardStore.cacheStaticCode(
          'owner-a',
          'coop',
          'Coop',
          const LoyaltyCodePayload(
            sourceId: 'coop',
            chainName: 'Coop',
            format: LoyaltyCodeFormat.ean13,
            value: '7038010000010',
            mode: LoyaltyCodeMode.staticOffline,
          ),
        );
        await cardStore.clearSourceCache('owner-a', 'rema');
        final afterCacheClear = await cardStore.loadCards('owner-a');
        expect(afterCacheClear, hasLength(1));
        expect(afterCacheClear.single.sourceId, 'coop');

        await cardStore.clearAllForOwner('owner-a');
        expect(await cardStore.loadCards('owner-a'), isEmpty);
        expect(await cardStore.loadCards('owner-b'), hasLength(1));
      },
    );

    test(
      'uses secureStorage exclusively when provided, propagates write failures, and clears both stores',
      () async {
        final secureData = <String, String?>{};
        final secureStorage = _MockSecureStorage();
        when(() => secureStorage.read(key: any(named: 'key'))).thenAnswer(
          (invocation) async =>
              secureData[invocation.namedArguments[#key] as String],
        );
        when(
          () => secureStorage.write(
            key: any(named: 'key'),
            value: any(named: 'value'),
          ),
        ).thenAnswer((invocation) async {
          secureData[invocation.namedArguments[#key] as String] =
              invocation.namedArguments[#value] as String?;
        });
        when(() => secureStorage.delete(key: any(named: 'key'))).thenAnswer((
          invocation,
        ) async {
          secureData.remove(invocation.namedArguments[#key] as String);
        });

        final secureBackedStore = LoyaltyCardStore(
          localStore,
          secureStorage: secureStorage,
        );

        await secureBackedStore.cacheStaticCode(
          'owner-sec',
          'rema',
          'Rema 1000',
          cachedRema,
        );

        expect(secureData.values.single, contains('7038010000010'));
        expect(
          await localStore
              .scopeForOwner('loyalty_cards', const OwnerId('owner-sec'))
              .getString('cards'),
          isNull,
        );
        expect(await secureBackedStore.loadCards('owner-sec'), hasLength(1));

        when(
          () => secureStorage.write(
            key: any(named: 'key'),
            value: any(named: 'value'),
          ),
        ).thenThrow(Exception('keystore locked'));

        await expectLater(
          secureBackedStore.cacheStaticCode(
            'owner-sec',
            'coop',
            'Coop',
            const LoyaltyCodePayload(
              sourceId: 'coop',
              chainName: 'Coop',
              format: LoyaltyCodeFormat.ean13,
              value: '7038010000010',
              mode: LoyaltyCodeMode.staticOffline,
            ),
          ),
          throwsException,
        );
        expect(
          await localStore
              .scopeForOwner('loyalty_cards', const OwnerId('owner-sec'))
              .getString('cards'),
          isNull,
        );

        await localStore
            .scopeForOwner('loyalty_cards', const OwnerId('owner-sec'))
            .setString('cards', 'legacy');
        await secureBackedStore.clearAllForOwner('owner-sec');
        expect(secureData, isEmpty);
        expect(
          await localStore
              .scopeForOwner('loyalty_cards', const OwnerId('owner-sec'))
              .getString('cards'),
          isNull,
        );
      },
    );

    test('erases leftover manuals from secure storage on load', () async {
      final secureData = <String, String?>{};
      final secureStorage = _MockSecureStorage();
      when(() => secureStorage.read(key: any(named: 'key'))).thenAnswer(
        (invocation) async =>
            secureData[invocation.namedArguments[#key] as String],
      );
      when(
        () => secureStorage.write(
          key: any(named: 'key'),
          value: any(named: 'value'),
        ),
      ).thenAnswer((invocation) async {
        secureData[invocation.namedArguments[#key] as String] =
            invocation.namedArguments[#value] as String?;
      });

      final secureBackedStore = LoyaltyCardStore(
        localStore,
        secureStorage: secureStorage,
      );
      final leftover = leftoverManualCard(
        id: 'manual_1',
        sourceId: 'rema',
        chainName: 'Rema 1000',
        ean13: '4006381333931',
      );
      secureData['loyalty_cards.owner-sec.cards'] = jsonEncode([
        leftover.toJson(),
      ]);

      expect(await secureBackedStore.loadCards('owner-sec'), isEmpty);
      expect(
        secureData['loyalty_cards.owner-sec.cards'],
        isNot(contains('manualStatic')),
      );
    });
  });
}
