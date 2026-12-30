/// Pure-Dart loyalty code contracts shared across integrations and UI.
///
/// Represents chain-agnostic loyalty barcode/QR payloads, optional wallet pass
/// links, and the [LoyaltyCodeProvider] boundary (ADR 0013).
library;

import 'src/list_equality.dart';

/// Machine-readable symbology for a rendered loyalty code.
enum LoyaltyCodeFormat { ean13, code128, qr }

/// Operational mode of the returned loyalty code.
enum LoyaltyCodeMode { staticOffline, bonusId, payment, membership }

/// Mobile wallet platform for an optional pass link.
enum WalletPassPlatform { googleWallet, appleWallet }

/// Returns `true` when [uri] uses the `https` scheme and specifies a host.
bool isSafeExternalHttpsUri(Uri uri) =>
    uri.scheme.toLowerCase() == 'https' && uri.host.isNotEmpty;

/// An optional deep link to add or open a loyalty pass in a mobile wallet.
final class WalletPassLink {
  const WalletPassLink({required this.platform, required this.url, this.label});

  factory WalletPassLink.fromJson(Map<String, dynamic> json) {
    final platform = _parseWalletPlatform(json['platform']);
    final url = _requireNonEmptyString(json['url'], 'url').trim();
    final uri = Uri.tryParse(url);
    if (uri == null || !isSafeExternalHttpsUri(uri)) {
      throw const FormatException(
        'LoyaltyCode field "url" must be a valid https:// URL',
      );
    }
    final label = _optionalString(json['label'], 'label');
    return WalletPassLink(platform: platform, url: url, label: label);
  }

  /// Parses [json] or returns `null` when the link's URL is not a valid
  /// `https://` URI with a host.
  static WalletPassLink? tryFromJson(Map<String, dynamic> json) {
    try {
      return WalletPassLink.fromJson(json);
    } on FormatException {
      return null;
    }
  }

  final WalletPassPlatform platform;
  final String url;
  final String? label;

  Map<String, dynamic> toJson() => {
    'platform': platform.name,
    'url': url,
    if (label != null) 'label': label,
  };

  @override
  bool operator ==(Object other) =>
      other is WalletPassLink &&
      other.platform == platform &&
      other.url == url &&
      other.label == label;

  @override
  int get hashCode => Object.hash(runtimeType, platform, url, label);

  @override
  String toString() =>
      'WalletPassLink(platform: ${platform.name}, url: $url, label: $label)';
}

/// Chain-agnostic loyalty code payload delivered by a [LoyaltyCodeProvider].
final class LoyaltyCodePayload {
  const LoyaltyCodePayload({
    required this.sourceId,
    required this.chainName,
    required this.format,
    required this.value,
    required this.mode,
    this.expiresAt,
    this.ttlSeconds,
    this.refreshable = false,
    this.memberLabel,
    this.walletPasses = const [],
    this.fetchedAt,
  });

  /// Parses canonical camelCase JSON while accepting snake_case equivalents.
  factory LoyaltyCodePayload.fromJson(Map<String, dynamic> json) {
    final sourceId = _requireNonEmptyString(
      _pick(json, 'sourceId', 'source_id'),
      'sourceId',
    );
    final chainName = _requireNonEmptyString(
      _pick(json, 'chainName', 'chain_name'),
      'chainName',
    );
    final format = _parseFormat(json['format']);
    final value = _requireNonEmptyString(json['value'], 'value');
    final mode = _parseMode(json['mode']);
    final expiresAt = _optionalUtcDateTime(
      _pick(json, 'expiresAt', 'expires_at'),
      'expiresAt',
    );
    final ttlSeconds = _optionalNonNegativeInt(
      _pick(json, 'ttlSeconds', 'ttl_seconds'),
      'ttlSeconds',
    );
    final refreshable = _optionalBool(json['refreshable'], 'refreshable');
    final memberLabel = _optionalString(
      _pick(json, 'memberLabel', 'member_label'),
      'memberLabel',
    );
    final walletPasses = _parseWalletPasses(
      _pick(json, 'walletPasses', 'wallet_passes'),
    );
    final fetchedAt = _optionalUtcDateTime(
      _pick(json, 'fetchedAt', 'fetched_at'),
      'fetchedAt',
    );

    return LoyaltyCodePayload(
      sourceId: sourceId,
      chainName: chainName,
      format: format,
      value: value,
      mode: mode,
      expiresAt: expiresAt,
      ttlSeconds: ttlSeconds,
      refreshable: refreshable,
      memberLabel: memberLabel,
      walletPasses: walletPasses,
      fetchedAt: fetchedAt,
    );
  }

  final String sourceId;
  final String chainName;
  final LoyaltyCodeFormat format;
  final String value;
  final LoyaltyCodeMode mode;

  /// UTC timestamp for rotating/expiring codes; null for static offline codes.
  final DateTime? expiresAt;

  /// Optional TTL hint in seconds.
  final int? ttlSeconds;
  final bool refreshable;
  final String? memberLabel;
  final List<WalletPassLink> walletPasses;
  final DateTime? fetchedAt;

  /// Whether the payload never expires and does not require refresh.
  bool get isStatic => expiresAt == null && !refreshable;

  /// Whether this payload is expired at [now].
  bool isExpiredAt(DateTime now) =>
      expiresAt != null && !expiresAt!.toUtc().isAfter(now.toUtc());

  /// Remaining lifetime at [now], `Duration.zero` if expired, or `null` when
  /// [expiresAt] is unset.
  Duration? remainingAt(DateTime now) {
    final expiry = expiresAt;
    if (expiry == null) return null;
    final remaining = expiry.toUtc().difference(now.toUtc());
    return remaining.isNegative ? Duration.zero : remaining;
  }

  Map<String, dynamic> toJson() => {
    'sourceId': sourceId,
    'chainName': chainName,
    'format': format.name,
    'value': value,
    'mode': mode.name,
    if (expiresAt != null) 'expiresAt': expiresAt!.toUtc().toIso8601String(),
    if (ttlSeconds != null) 'ttlSeconds': ttlSeconds,
    'refreshable': refreshable,
    if (memberLabel != null) 'memberLabel': memberLabel,
    'walletPasses': [for (final pass in walletPasses) pass.toJson()],
    if (fetchedAt != null) 'fetchedAt': fetchedAt!.toUtc().toIso8601String(),
  };

  @override
  bool operator ==(Object other) =>
      other is LoyaltyCodePayload &&
      other.sourceId == sourceId &&
      other.chainName == chainName &&
      other.format == format &&
      other.value == value &&
      other.mode == mode &&
      other.expiresAt?.toUtc() == expiresAt?.toUtc() &&
      other.ttlSeconds == ttlSeconds &&
      other.refreshable == refreshable &&
      other.memberLabel == memberLabel &&
      sameList(other.walletPasses, walletPasses) &&
      other.fetchedAt?.toUtc() == fetchedAt?.toUtc();

  @override
  int get hashCode => Object.hash(
    runtimeType,
    sourceId,
    chainName,
    format,
    value,
    mode,
    expiresAt?.toUtc(),
    ttlSeconds,
    refreshable,
    memberLabel,
    Object.hashAll(walletPasses),
    fetchedAt?.toUtc(),
  );

  @override
  String toString() =>
      'LoyaltyCodePayload(sourceId: $sourceId, chainName: $chainName, '
      'format: ${format.name}, mode: ${mode.name}, '
      'expiresAt: ${expiresAt?.toUtc().toIso8601String()}, '
      'refreshable: $refreshable, walletPasses: ${walletPasses.length})';
}

/// Pure-Dart boundary for fetching a loyalty code for a connected [sourceId].
abstract interface class LoyaltyCodeProvider {
  String get sourceId;
  Future<LoyaltyCodePayload> fetchLoyaltyCode({LoyaltyCodeMode? mode});
}

Object? _pick(Map<String, dynamic> json, String camel, String snake) =>
    json.containsKey(camel) ? json[camel] : json[snake];

String _requireNonEmptyString(Object? raw, String field) {
  if (raw is! String || raw.trim().isEmpty) {
    throw FormatException(
      'LoyaltyCode field "$field" must be a non-empty string',
    );
  }
  return raw;
}

String? _optionalString(Object? raw, String field) {
  if (raw == null) return null;
  if (raw is! String) {
    throw FormatException('LoyaltyCode field "$field" must be a string');
  }
  return raw.trim().isEmpty ? null : raw;
}

bool _optionalBool(Object? raw, String field) {
  if (raw == null) return false;
  if (raw is! bool) {
    throw FormatException('LoyaltyCode field "$field" must be a boolean');
  }
  return raw;
}

int? _optionalNonNegativeInt(Object? raw, String field) {
  if (raw == null) return null;
  if (raw is! int || raw < 0) {
    throw FormatException(
      'LoyaltyCode field "$field" must be a non-negative integer',
    );
  }
  return raw;
}

DateTime? _optionalUtcDateTime(Object? raw, String field) {
  if (raw == null) return null;
  if (raw is! String || raw.trim().isEmpty) {
    throw FormatException(
      'LoyaltyCode field "$field" must be an ISO-8601 string',
    );
  }
  final parsed = DateTime.tryParse(raw);
  if (parsed == null) {
    throw FormatException(
      'LoyaltyCode field "$field" is not a valid ISO-8601 timestamp',
    );
  }
  return parsed.toUtc();
}

List<WalletPassLink> _parseWalletPasses(Object? raw) {
  if (raw == null) return const [];
  if (raw is! List) {
    throw const FormatException(
      'LoyaltyCode field "walletPasses" must be a list',
    );
  }
  final parsed = <WalletPassLink>[];
  for (final entry in raw) {
    if (entry is! Map<String, dynamic>) {
      throw const FormatException('WalletPassLink entry must be a JSON object');
    }
    final link = WalletPassLink.tryFromJson(entry);
    if (link != null) {
      parsed.add(link);
    }
  }
  return List.unmodifiable(parsed);
}

LoyaltyCodeFormat _parseFormat(Object? raw) {
  if (raw is! String || raw.trim().isEmpty) {
    throw FormatException('Invalid loyalty code format: $raw');
  }
  return switch (raw.trim().toLowerCase()) {
    'ean13' || 'ean_13' || 'ean-13' => LoyaltyCodeFormat.ean13,
    'code128' || 'code_128' || 'code-128' => LoyaltyCodeFormat.code128,
    'qr' || 'qrcode' || 'qr_code' => LoyaltyCodeFormat.qr,
    _ => throw FormatException('Unknown loyalty code format: $raw'),
  };
}

LoyaltyCodeMode _parseMode(Object? raw) {
  if (raw is! String || raw.trim().isEmpty) {
    throw FormatException('Invalid loyalty code mode: $raw');
  }
  return switch (raw.trim().toLowerCase()) {
    'staticoffline' ||
    'static_offline' ||
    'static-offline' => LoyaltyCodeMode.staticOffline,
    'bonusid' || 'bonus_id' || 'bonus-id' => LoyaltyCodeMode.bonusId,
    'payment' => LoyaltyCodeMode.payment,
    'membership' => LoyaltyCodeMode.membership,
    _ => throw FormatException('Unknown loyalty code mode: $raw'),
  };
}

WalletPassPlatform _parseWalletPlatform(Object? raw) {
  if (raw is! String || raw.trim().isEmpty) {
    throw FormatException('Invalid wallet pass platform: $raw');
  }
  return switch (raw.trim().toLowerCase()) {
    'googlewallet' ||
    'google_wallet' ||
    'google-wallet' => WalletPassPlatform.googleWallet,
    'applewallet' ||
    'apple_wallet' ||
    'apple-wallet' => WalletPassPlatform.appleWallet,
    _ => throw FormatException('Unknown wallet pass platform: $raw'),
  };
}
