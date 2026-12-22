import 'dart:convert';

import 'package:foodsavr/contracts/loyalty_code.dart';
import 'package:foodsavr/features/loyalty_cards/models/loyalty_card_entry.dart';
import 'package:foodsavr/features/loyalty_cards/utils/ean13_encoder.dart';

/// Sanitized, non-sensitive loyalty card snapshot persisted for OS home-screen
/// widgets (Android `AppWidget` and iOS `WidgetKit`).
///
/// Only non-sensitive display metadata and validated static EAN-13 digits are
/// stored. OAuth tokens and short-TTL rotating QR payloads are never persisted.
final class HomeWidgetCardSnapshot {
  const HomeWidgetCardSnapshot({
    required this.cardId,
    this.sourceId,
    required this.chainName,
    this.staticEan13,
    required this.isRotatingQr,
    required this.deepLinkUri,
    required this.updatedAt,
  });

  factory HomeWidgetCardSnapshot.fromJson(Map<String, dynamic> json) {
    final cardId = _requireNonEmptyString(json['cardId'], 'cardId');
    final rawSourceId = json['sourceId'];
    final sourceId = rawSourceId is String && rawSourceId.trim().isNotEmpty
        ? rawSourceId.trim()
        : null;
    final chainName = _requireNonEmptyString(json['chainName'], 'chainName');
    final rawStaticEan13 = json['staticEan13'];
    final staticEan13 =
        rawStaticEan13 is String && isValidEan13(rawStaticEan13.trim())
        ? rawStaticEan13.trim()
        : null;
    final isRotatingQr = json['isRotatingQr'] as bool? ?? false;
    final rawDeepLink = json['deepLinkUri'];
    final deepLinkUri = rawDeepLink is String && rawDeepLink.trim().isNotEmpty
        ? rawDeepLink.trim()
        : buildDeepLinkUri(cardId: cardId, sourceId: sourceId);
    final updatedAt = _parseUtcDateTime(json['updatedAt'], 'updatedAt');

    return HomeWidgetCardSnapshot(
      cardId: cardId,
      sourceId: sourceId,
      chainName: chainName,
      staticEan13: staticEan13,
      isRotatingQr: isRotatingQr,
      deepLinkUri: deepLinkUri,
      updatedAt: updatedAt,
    );
  }

  /// Creates a sanitized widget snapshot from a [LoyaltyCardEntry].
  factory HomeWidgetCardSnapshot.fromLoyaltyCard(LoyaltyCardEntry card) {
    final trimmedSource = card.sourceId.trim();
    final publicSourceId =
        trimmedSource.isEmpty || trimmedSource.startsWith('manual:')
        ? null
        : trimmedSource;
    final payload = card.staticPayload;
    final candidateDigits = payload?.value.trim();
    final staticEan13 =
        payload != null &&
            payload.format == LoyaltyCodeFormat.ean13 &&
            payload.isStatic &&
            candidateDigits != null &&
            isValidEan13(candidateDigits)
        ? candidateDigits
        : null;

    return HomeWidgetCardSnapshot(
      cardId: card.id,
      sourceId: publicSourceId,
      chainName: card.chainName,
      staticEan13: staticEan13,
      isRotatingQr: card.supportsRotatingQr,
      deepLinkUri: buildDeepLinkUri(
        cardId: card.id,
        sourceId: card.isManualStatic ? null : publicSourceId,
      ),
      updatedAt: card.updatedAt.toUtc(),
    );
  }

  final String cardId;
  final String? sourceId;
  final String chainName;

  /// Validated 13-digit static EAN-13 barcode, or `null` when unavailable.
  ///
  /// Never holds rotating QR tokens or non-EAN-13 secrets.
  final String? staticEan13;
  final bool isRotatingQr;
  final String deepLinkUri;
  final DateTime updatedAt;

  static String buildDeepLinkUri({required String cardId, String? sourceId}) {
    final trimmedSource = sourceId?.trim();
    if (trimmedSource != null &&
        trimmedSource.isNotEmpty &&
        !trimmedSource.startsWith('manual:')) {
      return Uri(
        scheme: 'foodsavr',
        host: 'cards',
        queryParameters: {'source': trimmedSource},
      ).toString();
    }
    return Uri(
      scheme: 'foodsavr',
      host: 'cards',
      queryParameters: {'card': cardId},
    ).toString();
  }

  HomeWidgetCardSnapshot sanitized() {
    final candidate = staticEan13?.trim();
    final cleanEan13 = candidate != null && isValidEan13(candidate)
        ? candidate
        : null;
    if (cleanEan13 == staticEan13) return this;
    return HomeWidgetCardSnapshot(
      cardId: cardId,
      sourceId: sourceId,
      chainName: chainName,
      staticEan13: cleanEan13,
      isRotatingQr: isRotatingQr,
      deepLinkUri: deepLinkUri,
      updatedAt: updatedAt,
    );
  }

  Map<String, dynamic> toJson() => {
    'cardId': cardId,
    if (sourceId != null) 'sourceId': sourceId,
    'chainName': chainName,
    if (staticEan13 != null && isValidEan13(staticEan13!))
      'staticEan13': staticEan13,
    'isRotatingQr': isRotatingQr,
    'deepLinkUri': deepLinkUri,
    'updatedAt': updatedAt.toUtc().toIso8601String(),
  };

  @override
  bool operator ==(Object other) =>
      other is HomeWidgetCardSnapshot &&
      other.cardId == cardId &&
      other.sourceId == sourceId &&
      other.chainName == chainName &&
      other.staticEan13 == staticEan13 &&
      other.isRotatingQr == isRotatingQr &&
      other.deepLinkUri == deepLinkUri &&
      other.updatedAt.toUtc() == updatedAt.toUtc();

  @override
  int get hashCode => Object.hash(
    runtimeType,
    cardId,
    sourceId,
    chainName,
    staticEan13,
    isRotatingQr,
    deepLinkUri,
    updatedAt.toUtc(),
  );

  @override
  String toString() =>
      'HomeWidgetCardSnapshot(cardId: $cardId, sourceId: $sourceId, '
      'chainName: $chainName, hasStaticEan13: ${staticEan13 != null}, '
      'isRotatingQr: $isRotatingQr, deepLinkUri: $deepLinkUri)';
}

/// Cross-platform JSON payload shared between Flutter, Android `AppWidget`, and
/// iOS `WidgetKit` via `group.com.foodsavr.app` / `SharedPreferences`.
final class HomeWidgetPayload {
  const HomeWidgetPayload({
    this.schemaVersion = currentSchemaVersion,
    this.activeCardId,
    required this.cards,
    required this.updatedAt,
  });

  factory HomeWidgetPayload.fromCards(
    List<LoyaltyCardEntry> entries, {
    String? activeCardId,
    required DateTime updatedAt,
  }) {
    final snapshots = List<HomeWidgetCardSnapshot>.unmodifiable([
      for (final entry in entries)
        HomeWidgetCardSnapshot.fromLoyaltyCard(entry),
    ]);
    final resolvedActiveId =
        activeCardId != null && snapshots.any((c) => c.cardId == activeCardId)
        ? activeCardId
        : (snapshots.isNotEmpty ? snapshots.first.cardId : null);

    return HomeWidgetPayload(
      schemaVersion: currentSchemaVersion,
      activeCardId: resolvedActiveId,
      cards: snapshots,
      updatedAt: updatedAt.toUtc(),
    );
  }

  factory HomeWidgetPayload.fromJson(Map<String, dynamic> json) {
    final schemaVersion = json['schemaVersion'] as int? ?? currentSchemaVersion;
    final rawActive = json['activeCardId'];
    final activeCardId = rawActive is String && rawActive.trim().isNotEmpty
        ? rawActive.trim()
        : null;
    final rawCards = json['cards'];
    if (rawCards is! List) {
      throw const FormatException(
        'HomeWidgetPayload field "cards" must be a JSON array',
      );
    }
    final cards = <HomeWidgetCardSnapshot>[];
    for (final item in rawCards) {
      if (item is Map<String, dynamic>) {
        cards.add(HomeWidgetCardSnapshot.fromJson(item));
      } else if (item is Map) {
        cards.add(
          HomeWidgetCardSnapshot.fromJson(Map<String, dynamic>.from(item)),
        );
      }
    }
    final updatedAt = _parseUtcDateTime(json['updatedAt'], 'updatedAt');

    return HomeWidgetPayload(
      schemaVersion: schemaVersion,
      activeCardId: activeCardId,
      cards: List<HomeWidgetCardSnapshot>.unmodifiable(cards),
      updatedAt: updatedAt,
    );
  }

  factory HomeWidgetPayload.fromJsonString(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) {
      throw const FormatException('HomeWidgetPayload JSON must be an object');
    }
    return HomeWidgetPayload.fromJson(Map<String, dynamic>.from(decoded));
  }

  static const int currentSchemaVersion = 1;
  static const String methodChannelName = 'com.foodsavr.app/loyalty_widget';
  static const String androidPrefsName = 'foodsavr_loyalty_widget_prefs';
  static const String iosAppGroupId = 'group.com.foodsavr.app';
  static const String payloadStorageKey = 'loyalty_widget_payload_v1';

  final int schemaVersion;
  final String? activeCardId;
  final List<HomeWidgetCardSnapshot> cards;
  final DateTime updatedAt;

  HomeWidgetPayload sanitized() => HomeWidgetPayload(
    schemaVersion: schemaVersion,
    activeCardId: activeCardId,
    cards: List<HomeWidgetCardSnapshot>.unmodifiable([
      for (final card in cards) card.sanitized(),
    ]),
    updatedAt: updatedAt.toUtc(),
  );

  Map<String, dynamic> toJson() => {
    'schemaVersion': schemaVersion,
    if (activeCardId != null) 'activeCardId': activeCardId,
    'cards': [for (final card in cards) card.toJson()],
    'updatedAt': updatedAt.toUtc().toIso8601String(),
  };

  String toJsonString() => jsonEncode(sanitized().toJson());

  @override
  bool operator ==(Object other) =>
      other is HomeWidgetPayload &&
      other.schemaVersion == schemaVersion &&
      other.activeCardId == activeCardId &&
      _sameCards(other.cards, cards) &&
      other.updatedAt.toUtc() == updatedAt.toUtc();

  @override
  int get hashCode => Object.hash(
    runtimeType,
    schemaVersion,
    activeCardId,
    Object.hashAll(cards),
    updatedAt.toUtc(),
  );

  @override
  String toString() =>
      'HomeWidgetPayload(schemaVersion: $schemaVersion, '
      'activeCardId: $activeCardId, cards: ${cards.length}, '
      'updatedAt: ${updatedAt.toUtc().toIso8601String()})';
}

String _requireNonEmptyString(Object? raw, String field) {
  if (raw is! String || raw.trim().isEmpty) {
    throw FormatException(
      'HomeWidgetPayload field "$field" must be a non-empty string',
    );
  }
  return raw.trim();
}

DateTime _parseUtcDateTime(Object? raw, String field) {
  if (raw is! String || raw.trim().isEmpty) {
    throw FormatException(
      'HomeWidgetPayload field "$field" must be an ISO-8601 string',
    );
  }
  final parsed = DateTime.tryParse(raw.trim())?.toUtc();
  if (parsed == null) {
    throw FormatException(
      'HomeWidgetPayload field "$field" is not a valid ISO-8601 timestamp',
    );
  }
  return parsed;
}

bool _sameCards(
  List<HomeWidgetCardSnapshot> a,
  List<HomeWidgetCardSnapshot> b,
) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
