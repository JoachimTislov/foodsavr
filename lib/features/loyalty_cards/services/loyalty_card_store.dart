import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/contracts/loyalty_code.dart';
import 'package:foodsavr/features/loyalty_cards/models/loyalty_card_entry.dart';
import 'package:foodsavr/features/loyalty_cards/utils/ean13_encoder.dart';
import 'package:foodsavr/platform/storage/local_key_value_store.dart';
import 'package:injectable/injectable.dart';

/// Persists per-owner local static loyalty cards and cached static BFF codes.
///
/// Primary owner-scoped persistence uses [LocalKeyValueStore] so offline web/PWA
/// and GDPR `AccountErasureRunner.clearOwner` both work without a static key
/// allow-list. On mobile platforms (`!kIsWeb`), payloads are also mirrored to
/// [FlutterSecureStorage] when available, silently falling back to
/// [LocalKeyValueStore] if secure storage is unavailable (such as in tests).
@LazySingleton()
class LoyaltyCardStore {
  LoyaltyCardStore(
    this._localStore, {
    FlutterSecureStorage? secureStorage,
    @ignoreParam Clock? clock,
  }) : _secureStorage = secureStorage,
       _clock = clock ?? const Clock();

  static const _domain = 'loyalty_cards';
  static const _cardsKey = 'cards';
  static const _securePrefix = 'loyalty_cards.';

  final LocalKeyValueStore _localStore;
  final FlutterSecureStorage? _secureStorage;
  final Clock _clock;

  Future<void>? _pending;
  int _sequence = 0;

  Future<T> _serialized<T>(Future<T> Function() action) {
    final previous = _pending;
    final next = previous == null
        ? Future<T>.sync(action)
        : previous.then((_) => action());
    late final Future<void> tail;
    tail = next.then(
      (_) {
        if (identical(_pending, tail)) _pending = null;
      },
      onError: (_, _) {
        if (identical(_pending, tail)) _pending = null;
      },
    );
    _pending = tail;
    return next;
  }

  /// Loads all stored loyalty cards for [ownerId].
  Future<List<LoyaltyCardEntry>> loadCards(String ownerId) =>
      _serialized(() => _readCards(ownerId));

  /// Creates or updates a local-only static EAN-13 loyalty card for [ownerId].
  Future<LoyaltyCardEntry> saveManualStaticCard(
    String ownerId, {
    String? id,
    required String chainName,
    required String ean13,
    String? sourceId,
  }) {
    final trimmedOwner = _requireOwnerId(ownerId);
    final trimmedChain = chainName.trim();
    if (trimmedChain.isEmpty) {
      throw ArgumentError.value(
        chainName,
        'chainName',
        'Chain name must not be empty',
      );
    }
    final normalizedDigits = ean13.trim();
    if (!isValidEan13(normalizedDigits)) {
      throw ArgumentError.value(
        ean13,
        'ean13',
        'Barcode must be a valid 13-digit EAN-13',
      );
    }

    return _serialized(() async {
      final cards = await _readCards(trimmedOwner);
      final now = _clock.now().toUtc();
      final cardId = (id != null && id.trim().isNotEmpty)
          ? id.trim()
          : 'manual_${now.microsecondsSinceEpoch}_${_sequence++}';
      final resolvedSourceId = (sourceId != null && sourceId.trim().isNotEmpty)
          ? sourceId.trim()
          : 'manual:$cardId';

      final entry = LoyaltyCardEntry(
        id: cardId,
        sourceId: resolvedSourceId,
        chainName: trimmedChain,
        origin: LoyaltyCardOrigin.manualStatic,
        staticPayload: LoyaltyCodePayload(
          sourceId: resolvedSourceId,
          chainName: trimmedChain,
          format: LoyaltyCodeFormat.ean13,
          value: normalizedDigits,
          mode: LoyaltyCodeMode.staticOffline,
          refreshable: false,
          fetchedAt: now,
        ),
        supportsRotatingQr: false,
        supportedModes: const [LoyaltyCodeMode.staticOffline],
        updatedAt: now,
      );

      final index = cards.indexWhere((card) => card.id == cardId);
      final updated = [...cards];
      if (index >= 0) {
        updated[index] = entry;
      } else {
        updated.add(entry);
      }
      await _writeCards(trimmedOwner, updated);
      return entry;
    });
  }

  /// Caches a static loyalty [payload] fetched from the BFF for offline use.
  Future<LoyaltyCardEntry> cacheStaticCode(
    String ownerId,
    String sourceId,
    String chainName,
    LoyaltyCodePayload payload,
  ) {
    final trimmedOwner = _requireOwnerId(ownerId);
    final trimmedSource = sourceId.trim();
    if (trimmedSource.isEmpty) {
      throw ArgumentError.value(
        sourceId,
        'sourceId',
        'Source ID must not be empty',
      );
    }
    final trimmedChain = chainName.trim().isEmpty
        ? payload.chainName
        : chainName.trim();

    return _serialized(() async {
      final cards = await _readCards(trimmedOwner);
      final now = _clock.now().toUtc();
      final cacheId = _bffStaticCardId(trimmedSource);
      final entry = LoyaltyCardEntry(
        id: cacheId,
        sourceId: trimmedSource,
        chainName: trimmedChain,
        origin: LoyaltyCardOrigin.bffCachedStatic,
        staticPayload: payload,
        supportsRotatingQr: false,
        supportedModes: [payload.mode],
        updatedAt: now,
      );

      final index = cards.indexWhere((card) => card.id == cacheId);
      final updated = [...cards];
      if (index >= 0) {
        updated[index] = entry;
      } else {
        updated.add(entry);
      }
      await _writeCards(trimmedOwner, updated);
      return entry;
    });
  }

  /// Deletes the stored card with [cardId] for [ownerId].
  Future<void> deleteCard(String ownerId, String cardId) {
    final trimmedOwner = _requireOwnerId(ownerId);
    return _serialized(() async {
      final cards = await _readCards(trimmedOwner);
      final updated = cards.where((card) => card.id != cardId).toList();
      if (updated.length == cards.length) return;
      await _writeCards(trimmedOwner, updated);
    });
  }

  /// Removes cached BFF static codes for [sourceId] while preserving manual cards.
  Future<void> clearSourceCache(String ownerId, String sourceId) {
    final trimmedOwner = _requireOwnerId(ownerId);
    return _serialized(() async {
      final cards = await _readCards(trimmedOwner);
      final updated = cards
          .where(
            (card) =>
                !(card.origin == LoyaltyCardOrigin.bffCachedStatic &&
                    card.sourceId == sourceId),
          )
          .toList();
      if (updated.length == cards.length) return;
      await _writeCards(trimmedOwner, updated);
    });
  }

  /// Removes all stored loyalty cards and cached payloads for [ownerId].
  Future<void> clearAllForOwner(String ownerId) {
    final trimmedOwner = _requireOwnerId(ownerId);
    return _serialized(() async {
      await _localStore.scopeForOwner(_domain, OwnerId(trimmedOwner)).clear();
      await _deleteSecure(trimmedOwner);
    });
  }

  static String _bffStaticCardId(String sourceId) => 'bff_static:$sourceId';

  static String _requireOwnerId(String ownerId) {
    final trimmed = ownerId.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError.value(
        ownerId,
        'ownerId',
        'Owner ID must not be empty',
      );
    }
    return trimmed;
  }

  String _secureKey(String ownerId) =>
      '$_securePrefix${Uri.encodeComponent(ownerId)}.$_cardsKey';

  Future<List<LoyaltyCardEntry>> _readCards(String ownerId) async {
    final trimmedOwner = ownerId.trim();
    if (trimmedOwner.isEmpty) return const [];

    String? raw;
    if (!kIsWeb && _secureStorage != null) {
      try {
        raw = await _secureStorage.read(key: _secureKey(trimmedOwner));
      } catch (_) {
        raw = null;
      }
    }
    raw ??= await _localStore
        .scopeForOwner(_domain, OwnerId(trimmedOwner))
        .getString(_cardsKey);

    if (raw == null || raw.trim().isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      final entries = <LoyaltyCardEntry>[];
      for (final item in decoded) {
        if (item is Map<String, dynamic>) {
          try {
            entries.add(LoyaltyCardEntry.fromJson(item));
          } on FormatException {
            // Skip malformed individual records so valid cards still load.
          }
        }
      }
      return List.unmodifiable(entries);
    } catch (_) {
      return const [];
    }
  }

  Future<void> _writeCards(String ownerId, List<LoyaltyCardEntry> cards) async {
    final encoded = jsonEncode([for (final card in cards) card.toJson()]);
    await _localStore
        .scopeForOwner(_domain, OwnerId(ownerId))
        .setString(_cardsKey, encoded);

    if (!kIsWeb && _secureStorage != null) {
      try {
        await _secureStorage.write(key: _secureKey(ownerId), value: encoded);
      } catch (_) {
        // Fallback to LocalKeyValueStore silently when secure storage is
        // unavailable (e.g. unit/widget tests without platform channels).
      }
    }
  }

  Future<void> _deleteSecure(String ownerId) async {
    if (!kIsWeb && _secureStorage != null) {
      try {
        await _secureStorage.delete(key: _secureKey(ownerId));
      } catch (_) {
        // Ignore unavailable secure storage in tests.
      }
    }
  }
}
