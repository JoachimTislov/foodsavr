// ignore_for_file: depend_on_referenced_packages

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/contracts/loyalty_code.dart';
import 'package:foodsavr/features/loyalty_cards/models/loyalty_card_entry.dart';
import 'package:foodsavr/features/loyalty_cards/services/loyalty_card_store.dart';
import 'package:foodsavr/platform/storage/local_key_value_store.dart';
import 'package:mocktail/mocktail.dart';

class _MockSecureStorage extends Mock implements FlutterSecureStorage {}

void main() {
  late InMemoryLocalKeyValueStore localStore;
  late LoyaltyCardStore cardStore;

  setUp(() {
    localStore = InMemoryLocalKeyValueStore();
    cardStore = LoyaltyCardStore(localStore);
  });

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

        await secureBackedStore.saveManualStaticCard(
          'owner-sec',
          chainName: 'Rema 1000',
          ean13: '4006381333931',
          sourceId: 'rema',
        );

        // Authoritative secure storage holds the card; localStore was not written.
        expect(secureData.values.single, contains('4006381333931'));
        expect(
          await localStore
              .scopeForOwner('loyalty_cards', const OwnerId('owner-sec'))
              .getString('cards'),
          isNull,
        );
        expect(await secureBackedStore.loadCards('owner-sec'), hasLength(1));

        // Simulate secure storage write failure -> propagates, no fallback write to localStore.
        when(
          () => secureStorage.write(
            key: any(named: 'key'),
            value: any(named: 'value'),
          ),
        ).thenThrow(Exception('keystore locked'));

        await expectLater(
          secureBackedStore.saveManualStaticCard(
            'owner-sec',
            chainName: 'Coop',
            ean13: '7038010000010',
            sourceId: 'coop',
          ),
          throwsException,
        );
        expect(
          await localStore
              .scopeForOwner('loyalty_cards', const OwnerId('owner-sec'))
              .getString('cards'),
          isNull,
        );

        // Seed a legacy localStore entry to verify clearAllForOwner clears both stores.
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
  });
}
