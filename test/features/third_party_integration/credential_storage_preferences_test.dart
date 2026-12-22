import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/features/third_party_integration/models/credential_storage_mode.dart';
import 'package:foodsavr/features/third_party_integration/services/credential_storage_preferences.dart';
import 'package:foodsavr/platform/storage/local_key_value_store.dart';

void main() {
  late InMemoryLocalKeyValueStore store;
  late CredentialStoragePreferences prefs;
  final fixedNow = DateTime.utc(2026, 12, 22, 10, 30);

  setUp(() {
    store = InMemoryLocalKeyValueStore();
    prefs = CredentialStoragePreferences(store, clock: Clock.fixed(fixedNow));
  });

  test('defaults storage mode to deviceOnly per account', () async {
    expect(
      await prefs.getStorageMode('user-a'),
      CredentialStorageMode.deviceOnly,
    );
  });

  test(
    'persists storage mode and isolates accounts including prefix IDs',
    () async {
      await prefs.setStorageMode('u1', CredentialStorageMode.serverBff);
      await prefs.setStorageMode('u10', CredentialStorageMode.deviceOnly);

      expect(await prefs.getStorageMode('u1'), CredentialStorageMode.serverBff);
      expect(
        await prefs.getStorageMode('u10'),
        CredentialStorageMode.deviceOnly,
      );
      expect(
        await prefs.getStorageMode('u2'),
        CredentialStorageMode.deviceOnly,
      );

      await store.clearOwner(const OwnerId('u1'));

      expect(
        await prefs.getStorageMode('u1'),
        CredentialStorageMode.deviceOnly,
      );
      expect(
        await prefs.getStorageMode('u10'),
        CredentialStorageMode.deviceOnly,
      );
    },
  );

  test(
    'records, validates, and clears proxy consent by version and host',
    () async {
      expect(await prefs.getConsentRecord('user-a'), isNull);
      expect(
        prefs.hasValidConsent(null, bffHost: 'bff.foodsavr.example'),
        isFalse,
      );

      await prefs.recordConsent('user-a', bffHost: 'BFF.FoodSavr.Example');
      final record = await prefs.getConsentRecord('user-a');
      expect(record, isNotNull);
      expect(record!.version, currentProxyConsentVersion);
      expect(record.acceptedAt, fixedNow);
      expect(record.bffHost, 'bff.foodsavr.example');

      expect(
        prefs.hasValidConsent(record, bffHost: 'bff.foodsavr.example'),
        isTrue,
      );
      expect(
        prefs.hasValidConsent(record, bffHost: 'other.foodsavr.example'),
        isFalse,
      );
      expect(
        prefs.hasValidConsent(
          record,
          bffHost: 'bff.foodsavr.example',
          requiredVersion: '2099-01-01.1',
        ),
        isFalse,
      );

      // Per-account isolation: user-b has no consent.
      expect(await prefs.getConsentRecord('user-b'), isNull);

      await prefs.clearConsent('user-a');
      expect(await prefs.getConsentRecord('user-a'), isNull);
    },
  );

  test('GDPR clearOwner erases both storage mode and consent record', () async {
    await prefs.setStorageMode('u1', CredentialStorageMode.serverBff);
    await prefs.recordConsent('u1', bffHost: 'bff.example');
    await prefs.setStorageMode('u10', CredentialStorageMode.serverBff);
    await prefs.recordConsent('u10', bffHost: 'bff.example');

    await store.clearOwner(const OwnerId('u1'));

    expect(await prefs.getStorageMode('u1'), CredentialStorageMode.deviceOnly);
    expect(await prefs.getConsentRecord('u1'), isNull);
    expect(await prefs.getStorageMode('u10'), CredentialStorageMode.serverBff);
    expect(await prefs.getConsentRecord('u10'), isNotNull);
  });

  test('ProxyConsentRecord serializes to and from JSON cleanly', () {
    final record = ProxyConsentRecord(
      version: currentProxyConsentVersion,
      acceptedAt: fixedNow,
      bffHost: 'bff.example',
    );
    final decoded = ProxyConsentRecord.fromJson(record.toJson());
    expect(decoded, record);
    expect(decoded.hashCode, record.hashCode);
  });
}
