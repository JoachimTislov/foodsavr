import 'package:foodsavr/contracts/loyalty_code.dart';

/// Where a [LoyaltyCardEntry] originated.
enum LoyaltyCardOrigin { manualStatic, bffCachedStatic, bffConnected }

/// Stored or connected loyalty card entry shown in the checkout card view.
final class LoyaltyCardEntry {
  const LoyaltyCardEntry({
    required this.id,
    required this.sourceId,
    required this.chainName,
    required this.origin,
    this.staticPayload,
    this.supportsRotatingQr = false,
    this.supportedModes = const [],
    required this.updatedAt,
  });

  factory LoyaltyCardEntry.fromJson(Map<String, dynamic> json) {
    final id = _requireString(json['id'], 'id');
    final sourceId = _requireString(json['sourceId'], 'sourceId');
    final chainName = _requireString(json['chainName'], 'chainName');
    final origin = _parseOrigin(json['origin']);

    final rawPayload = json['staticPayload'];
    final LoyaltyCodePayload? staticPayload;
    if (rawPayload == null) {
      staticPayload = null;
    } else if (rawPayload is Map<String, dynamic>) {
      staticPayload = LoyaltyCodePayload.fromJson(rawPayload);
    } else {
      throw const FormatException(
        'LoyaltyCardEntry field "staticPayload" must be a JSON object',
      );
    }

    final supportsRotatingQr = json['supportsRotatingQr'] as bool? ?? false;

    final rawModes = json['supportedModes'];
    final supportedModes = <LoyaltyCodeMode>[];
    if (rawModes is List) {
      for (final rawMode in rawModes) {
        if (rawMode is! String) continue;
        final parsed = _tryParseMode(rawMode);
        if (parsed != null) supportedModes.add(parsed);
      }
    }

    final rawUpdatedAt = _requireString(json['updatedAt'], 'updatedAt');
    final updatedAt = DateTime.tryParse(rawUpdatedAt)?.toUtc();
    if (updatedAt == null) {
      throw const FormatException(
        'LoyaltyCardEntry field "updatedAt" is not a valid ISO-8601 timestamp',
      );
    }

    return LoyaltyCardEntry(
      id: id,
      sourceId: sourceId,
      chainName: chainName,
      origin: origin,
      staticPayload: staticPayload,
      supportsRotatingQr: supportsRotatingQr,
      supportedModes: List.unmodifiable(supportedModes),
      updatedAt: updatedAt,
    );
  }

  final String id;
  final String sourceId;
  final String chainName;
  final LoyaltyCardOrigin origin;
  final LoyaltyCodePayload? staticPayload;
  final bool supportsRotatingQr;
  final List<LoyaltyCodeMode> supportedModes;
  final DateTime updatedAt;

  bool get isManualStatic => origin == LoyaltyCardOrigin.manualStatic;
  bool get hasStaticCode => staticPayload != null;
  bool get isBffBacked => origin != LoyaltyCardOrigin.manualStatic;

  LoyaltyCardEntry copyWith({
    String? id,
    String? sourceId,
    String? chainName,
    LoyaltyCardOrigin? origin,
    LoyaltyCodePayload? staticPayload,
    bool clearStaticPayload = false,
    bool? supportsRotatingQr,
    List<LoyaltyCodeMode>? supportedModes,
    DateTime? updatedAt,
  }) => LoyaltyCardEntry(
    id: id ?? this.id,
    sourceId: sourceId ?? this.sourceId,
    chainName: chainName ?? this.chainName,
    origin: origin ?? this.origin,
    staticPayload: clearStaticPayload
        ? null
        : (staticPayload ?? this.staticPayload),
    supportsRotatingQr: supportsRotatingQr ?? this.supportsRotatingQr,
    supportedModes: supportedModes ?? this.supportedModes,
    updatedAt: updatedAt ?? this.updatedAt,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'sourceId': sourceId,
    'chainName': chainName,
    'origin': origin.name,
    if (staticPayload != null) 'staticPayload': staticPayload!.toJson(),
    'supportsRotatingQr': supportsRotatingQr,
    'supportedModes': [for (final mode in supportedModes) mode.name],
    'updatedAt': updatedAt.toUtc().toIso8601String(),
  };

  @override
  bool operator ==(Object other) =>
      other is LoyaltyCardEntry &&
      other.id == id &&
      other.sourceId == sourceId &&
      other.chainName == chainName &&
      other.origin == origin &&
      other.staticPayload == staticPayload &&
      other.supportsRotatingQr == supportsRotatingQr &&
      _sameModes(other.supportedModes, supportedModes) &&
      other.updatedAt.toUtc() == updatedAt.toUtc();

  @override
  int get hashCode => Object.hash(
    runtimeType,
    id,
    sourceId,
    chainName,
    origin,
    staticPayload,
    supportsRotatingQr,
    Object.hashAll(supportedModes),
    updatedAt.toUtc(),
  );

  @override
  String toString() =>
      'LoyaltyCardEntry(id: $id, sourceId: $sourceId, chainName: $chainName, '
      'origin: ${origin.name}, supportsRotatingQr: $supportsRotatingQr, '
      'hasStatic: $hasStaticCode)';
}

String _requireString(Object? raw, String field) {
  if (raw is! String || raw.trim().isEmpty) {
    throw FormatException(
      'LoyaltyCardEntry field "$field" must be a non-empty string',
    );
  }
  return raw;
}

LoyaltyCardOrigin _parseOrigin(Object? raw) {
  if (raw is! String) {
    throw FormatException('Invalid LoyaltyCardOrigin: $raw');
  }
  return LoyaltyCardOrigin.values.firstWhere(
    (value) => value.name == raw,
    orElse: () => throw FormatException('Unknown LoyaltyCardOrigin: $raw'),
  );
}

LoyaltyCodeMode? _tryParseMode(String raw) {
  for (final mode in LoyaltyCodeMode.values) {
    if (mode.name == raw) return mode;
  }
  return null;
}

bool _sameModes(List<LoyaltyCodeMode> a, List<LoyaltyCodeMode> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
