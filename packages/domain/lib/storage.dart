/// One prefix-scoped local key-value store (D10, ADR 0013).
///
/// Domains cache derived or owner-scoped state here under their own prefix,
/// so a domain never reads another domain's keys.
///
/// Owner-scoped keys use `owner:{ownerId}:{domain}:{key}`, so
/// [LocalKeyValueStore.clearOwner] erases every domain's cached state for one
/// owner and no other owner's, however their IDs share a prefix (`u1` never
/// clears `u10`).
library;

import 'package:contracts/ids.dart';

/// A string-keyed local store with typed accessors and prefix operations.
abstract interface class LocalKeyValueStore {
  Future<String?> getString(String key);
  Future<void> setString(String key, String value);
  Future<bool?> getBool(String key);
  Future<void> setBool(String key, bool value);
  Future<int?> getInt(String key);
  Future<void> setInt(String key, int value);
  Future<void> remove(String key);

  /// Every key that starts with [prefix], including [prefix] itself.
  Future<Set<String>> keysWithPrefix(String prefix);

  /// Removes every key that starts with [prefix].
  Future<void> clearPrefix(String prefix);

  /// Removes every key of every domain for [ownerId], and only theirs.
  Future<void> clearOwner(OwnerId ownerId);

  /// Removes every key in the store.
  Future<void> clearAll();

  /// A view whose keys are prefixed with `'{prefix}:'`.
  ScopedKeyValueStore scope(String prefix);

  /// A view for one [domain]'s keys of [ownerId], prefixed with
  /// `'owner:{ownerId}:{domain}'`.
  ScopedKeyValueStore scopeForOwner(String domain, OwnerId ownerId);
}

/// A namespaced view of a [LocalKeyValueStore]: every key it touches is
/// prefixed, and [clear] erases exactly that prefix.
class ScopedKeyValueStore {
  ScopedKeyValueStore(this._store, this.prefix) {
    _validatePrefix(prefix);
  }

  /// Creates an owner-scoped view prefixed with `'owner:{ownerId}:{domain}'`.
  factory ScopedKeyValueStore.forOwner(
    LocalKeyValueStore store,
    String domain,
    OwnerId ownerId,
  ) => ScopedKeyValueStore(store, ownerDomainScope(domain, ownerId));

  final LocalKeyValueStore _store;

  /// The validated scope prefix, without its trailing colon.
  final String prefix;

  static void _validatePrefix(String prefix) {
    if (prefix.isEmpty || prefix.contains(RegExp(r'\s'))) {
      throw ArgumentError.value(
        prefix,
        'prefix',
        'A key-value scope prefix must be non-empty and contain no whitespace',
      );
    }
  }

  String get _scoped => '$prefix:';

  Future<String?> getString(String key) => _store.getString('$_scoped$key');
  Future<void> setString(String key, String value) =>
      _store.setString('$_scoped$key', value);
  Future<bool?> getBool(String key) => _store.getBool('$_scoped$key');
  Future<void> setBool(String key, bool value) =>
      _store.setBool('$_scoped$key', value);
  Future<int?> getInt(String key) => _store.getInt('$_scoped$key');
  Future<void> setInt(String key, int value) =>
      _store.setInt('$_scoped$key', value);
  Future<void> remove(String key) => _store.remove('$_scoped$key');

  /// Erases every key of this scope.
  Future<void> clear() => _store.clearPrefix(_scoped);
}

/// The keys of [all] that start with [prefix], including [prefix] itself.
Set<String> filterKeysByPrefix(String prefix, Set<String> all) => {
  for (final key in all)
    if (key.startsWith(prefix)) key,
};

/// Percent-encodes [ownerId] so a colon inside an owner ID (such as `u1:x`)
/// can never collide with the `:` namespace delimiter of another owner (`u1`).
String ownerStoragePrefix(OwnerId ownerId) =>
    'owner:${Uri.encodeComponent(ownerId.value)}:';

/// The validated scope prefix for one [domain] of [ownerId].
String ownerDomainScope(String domain, OwnerId ownerId) =>
    'owner:${Uri.encodeComponent(ownerId.value)}:$domain';

/// A pure in-memory [LocalKeyValueStore] for tests and offline runtimes.
class InMemoryLocalKeyValueStore implements LocalKeyValueStore {
  InMemoryLocalKeyValueStore({Map<String, Object>? initial}) {
    if (initial != null) {
      _values.addAll(initial);
    }
  }

  final Map<String, Object> _values = {};

  /// Returns an unmodifiable snapshot of the stored entries for serialization.
  Map<String, Object> snapshot() => Map.unmodifiable(_values);

  @override
  Future<String?> getString(String key) async => _values[key] as String?;

  @override
  Future<void> setString(String key, String value) async {
    _values[key] = value;
  }

  @override
  Future<bool?> getBool(String key) async => _values[key] as bool?;

  @override
  Future<void> setBool(String key, bool value) async {
    _values[key] = value;
  }

  @override
  Future<int?> getInt(String key) async => _values[key] as int?;

  @override
  Future<void> setInt(String key, int value) async {
    _values[key] = value;
  }

  @override
  Future<void> remove(String key) async {
    _values.remove(key);
  }

  @override
  Future<Set<String>> keysWithPrefix(String prefix) async =>
      filterKeysByPrefix(prefix, _values.keys.toSet());

  @override
  Future<void> clearPrefix(String prefix) async {
    _values.removeWhere((key, _) => key.startsWith(prefix));
  }

  @override
  Future<void> clearOwner(OwnerId ownerId) =>
      clearPrefix(ownerStoragePrefix(ownerId));

  @override
  Future<void> clearAll() async {
    _values.clear();
  }

  @override
  ScopedKeyValueStore scope(String prefix) => ScopedKeyValueStore(this, prefix);

  @override
  ScopedKeyValueStore scopeForOwner(String domain, OwnerId ownerId) =>
      ScopedKeyValueStore.forOwner(this, domain, ownerId);
}
