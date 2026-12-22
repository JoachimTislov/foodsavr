import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/features/third_party_integration/models/credential_storage_mode.dart';
import 'package:foodsavr/platform/storage/local_key_value_store.dart';
import 'package:injectable/injectable.dart';

/// Persists per-account credential storage mode (`deviceOnly` vs `serverBff`)
/// and proxy transparency consent records in [LocalKeyValueStore].
///
/// Keys are scoped under `integration_credentials` per [OwnerId] so accounts
/// never share preferences and [AccountErasureRunner] erases them via
/// [LocalKeyValueStore.clearOwner].
@LazySingleton()
class CredentialStoragePreferences {
  CredentialStoragePreferences(
    this._store, {
    @ignoreParam Clock clock = const Clock(),
  }) : _clock = clock;

  static const domain = 'integration_credentials';
  static const _storageModeKey = 'storage_mode';
  static const _consentRecordKey = 'proxy_consent';

  final LocalKeyValueStore _store;
  final Clock _clock;

  ScopedKeyValueStore _scope(String ownerId) {
    final trimmed = ownerId.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError.value(ownerId, 'ownerId', 'must not be empty');
    }
    return _store.scopeForOwner(domain, OwnerId(trimmed));
  }

  /// Returns the selected storage mode for [ownerId], defaulting to
  /// [CredentialStorageMode.deviceOnly].
  Future<CredentialStorageMode> getStorageMode(String ownerId) async {
    final raw = await _scope(ownerId).getString(_storageModeKey);
    if (raw == CredentialStorageMode.serverBff.name) {
      return CredentialStorageMode.serverBff;
    }
    return CredentialStorageMode.deviceOnly;
  }

  /// Saves the selected storage [mode] for [ownerId].
  Future<void> setStorageMode(String ownerId, CredentialStorageMode mode) =>
      _scope(ownerId).setString(_storageModeKey, mode.name);

  /// Returns the stored [ProxyConsentRecord] for [ownerId], or `null` if none
  /// is recorded or the stored payload is invalid.
  Future<ProxyConsentRecord?> getConsentRecord(String ownerId) async {
    final raw = await _scope(ownerId).getString(_consentRecordKey);
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      return ProxyConsentRecord.fromJson(decoded);
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }

  /// Records acceptance of the proxy transparency notice for [ownerId] and
  /// [bffHost].
  Future<void> recordConsent(
    String ownerId, {
    required String bffHost,
    DateTime? acceptedAt,
    String version = currentProxyConsentVersion,
  }) async {
    final normalizedHost = bffHost.trim().toLowerCase();
    if (normalizedHost.isEmpty) {
      throw ArgumentError.value(bffHost, 'bffHost', 'must not be empty');
    }
    final normalizedVersion = version.trim();
    if (normalizedVersion.isEmpty) {
      throw ArgumentError.value(version, 'version', 'must not be empty');
    }
    final record = ProxyConsentRecord(
      version: normalizedVersion,
      acceptedAt: (acceptedAt ?? _clock.now()).toUtc(),
      bffHost: normalizedHost,
    );
    await _scope(
      ownerId,
    ).setString(_consentRecordKey, jsonEncode(record.toJson()));
  }

  /// Removes any stored proxy consent record for [ownerId].
  Future<void> clearConsent(String ownerId) =>
      _scope(ownerId).remove(_consentRecordKey);

  /// Returns `true` only when [record] exists and matches both
  /// [requiredVersion] and [bffHost].
  bool hasValidConsent(
    ProxyConsentRecord? record, {
    required String bffHost,
    String requiredVersion = currentProxyConsentVersion,
  }) => validateConsent(
    record,
    bffHost: bffHost,
    requiredVersion: requiredVersion,
  );

  /// Pure consent validation helper usable even when preferences are absent.
  static bool validateConsent(
    ProxyConsentRecord? record, {
    required String bffHost,
    String requiredVersion = currentProxyConsentVersion,
  }) {
    if (record == null) return false;
    final normalizedHost = bffHost.trim().toLowerCase();
    if (normalizedHost.isEmpty) return false;
    return record.version == requiredVersion &&
        record.bffHost.trim().toLowerCase() == normalizedHost;
  }
}
