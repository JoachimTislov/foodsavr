/// One prefix-scoped local key-value store (D10, ADR 0013).
library;

import 'package:domain/storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:foodsavr/contracts/ids.dart';

export 'package:domain/storage.dart';

/// A [LocalKeyValueStore] backed by `SharedPreferences`, so dynamic domain and
/// owner keys work without updating a static allow-list.
class SharedPreferencesLocalKeyValueStore implements LocalKeyValueStore {
  SharedPreferencesLocalKeyValueStore(this._prefs);

  final SharedPreferencesAsync _prefs;

  @override
  Future<String?> getString(String key) => _prefs.getString(key);

  @override
  Future<void> setString(String key, String value) =>
      _prefs.setString(key, value);

  @override
  Future<bool?> getBool(String key) => _prefs.getBool(key);

  @override
  Future<void> setBool(String key, bool value) => _prefs.setBool(key, value);

  @override
  Future<int?> getInt(String key) => _prefs.getInt(key);

  @override
  Future<void> setInt(String key, int value) => _prefs.setInt(key, value);

  @override
  Future<void> remove(String key) => _prefs.remove(key);

  @override
  Future<Set<String>> keysWithPrefix(String prefix) async =>
      filterKeysByPrefix(prefix, await _prefs.getKeys());

  @override
  Future<void> clearPrefix(String prefix) async {
    final keys = await keysWithPrefix(prefix);
    await Future.wait([for (final key in keys) _prefs.remove(key)]);
  }

  @override
  Future<void> clearOwner(OwnerId ownerId) =>
      clearPrefix(ownerStoragePrefix(ownerId));

  @override
  Future<void> clearAll() => _prefs.clear();

  @override
  ScopedKeyValueStore scope(String prefix) => ScopedKeyValueStore(this, prefix);

  @override
  ScopedKeyValueStore scopeForOwner(String domain, OwnerId ownerId) =>
      ScopedKeyValueStore.forOwner(this, domain, ownerId);
}
