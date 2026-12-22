/// Pure-Dart capability and quarantine snapshot contracts for store
/// integrations (ADR 0013).
///
/// Represents sanitized BFF `GET /v1/integrations/capabilities` responses with
/// per-store and per-capability availability states and reasons. Never holds
/// internal store URLs, OAuth client IDs, or credentials.
library;

/// Effective runtime availability of a store or one of its capabilities.
enum CapabilityAvailability { enabled, degraded, quarantined, disabled }

/// Sanitized reason describing why a capability has its current availability.
enum CapabilityReason {
  none,
  manualOverride,
  probeFailure,
  schemaChanged,
  authDrift,
  transientOutage,
  canaryAuthExpired,
}

/// Granular integration capability evaluated independently per store.
enum IntegrationCapabilityKey {
  receipts,
  loyaltyStatic,
  loyaltyRotatingQr,
  productEnrichment,
}

/// Availability state for either a whole store or a single capability.
final class CapabilityState {
  const CapabilityState({
    required this.availability,
    this.reason = CapabilityReason.none,
    this.updatedAt,
    this.retryAfter,
    this.consecutiveFailures = 0,
    this.consecutivePasses = 0,
    this.operatorAlertActive = false,
  }) : assert(consecutiveFailures >= 0),
       assert(consecutivePasses >= 0);

  /// Default healthy state.
  static const enabled = CapabilityState(
    availability: CapabilityAvailability.enabled,
  );

  /// Parses canonical camelCase JSON while accepting snake_case equivalents
  /// and ignoring unknown fields safely.
  factory CapabilityState.fromJson(Map<String, dynamic> json) {
    final availability = _parseAvailability(json['availability']);
    final reason = _parseReason(json['reason']);
    final updatedAt = _optionalUtcDateTime(
      _pick(json, 'updatedAt', 'updated_at'),
      'updatedAt',
    );
    final retryAfterSeconds = _optionalNonNegativeInt(
      _pick(json, 'retryAfterSeconds', 'retry_after_seconds') ??
          _pick(json, 'retryAfter', 'retry_after'),
      'retryAfterSeconds',
    );
    final consecutiveFailures =
        _optionalNonNegativeInt(
          _pick(json, 'consecutiveFailures', 'consecutive_failures'),
          'consecutiveFailures',
        ) ??
        0;
    final consecutivePasses =
        _optionalNonNegativeInt(
          _pick(json, 'consecutivePasses', 'consecutive_passes'),
          'consecutivePasses',
        ) ??
        0;
    final operatorAlertActive =
        _optionalBool(
          _pick(json, 'operatorAlertActive', 'operator_alert_active'),
          'operatorAlertActive',
        ) ??
        false;

    return CapabilityState(
      availability: availability,
      reason: reason,
      updatedAt: updatedAt,
      retryAfter: retryAfterSeconds == null
          ? null
          : Duration(seconds: retryAfterSeconds),
      consecutiveFailures: consecutiveFailures,
      consecutivePasses: consecutivePasses,
      operatorAlertActive: operatorAlertActive,
    );
  }

  final CapabilityAvailability availability;
  final CapabilityReason reason;
  final DateTime? updatedAt;
  final Duration? retryAfter;
  final int consecutiveFailures;
  final int consecutivePasses;
  final bool operatorAlertActive;

  bool get isUsable =>
      availability == CapabilityAvailability.enabled ||
      availability == CapabilityAvailability.degraded;

  bool get isQuarantinedOrDisabled =>
      availability == CapabilityAvailability.quarantined ||
      availability == CapabilityAvailability.disabled;

  bool get requiresOperatorIntervention =>
      reason == CapabilityReason.schemaChanged ||
      reason == CapabilityReason.authDrift ||
      reason == CapabilityReason.manualOverride;

  bool get isAutoRecoverable =>
      availability == CapabilityAvailability.quarantined &&
      reason == CapabilityReason.transientOutage;

  CapabilityState copyWith({
    CapabilityAvailability? availability,
    CapabilityReason? reason,
    DateTime? updatedAt,
    Duration? retryAfter,
    bool clearUpdatedAt = false,
    bool clearRetryAfter = false,
    int? consecutiveFailures,
    int? consecutivePasses,
    bool? operatorAlertActive,
  }) => CapabilityState(
    availability: availability ?? this.availability,
    reason: reason ?? this.reason,
    updatedAt: clearUpdatedAt ? null : (updatedAt ?? this.updatedAt),
    retryAfter: clearRetryAfter ? null : (retryAfter ?? this.retryAfter),
    consecutiveFailures: consecutiveFailures ?? this.consecutiveFailures,
    consecutivePasses: consecutivePasses ?? this.consecutivePasses,
    operatorAlertActive: operatorAlertActive ?? this.operatorAlertActive,
  );

  Map<String, dynamic> toJson() => {
    'availability': availability.name,
    'reason': reason.name,
    if (updatedAt != null) 'updatedAt': updatedAt!.toUtc().toIso8601String(),
    if (retryAfter != null) 'retryAfterSeconds': retryAfter!.inSeconds,
    'consecutiveFailures': consecutiveFailures,
    'consecutivePasses': consecutivePasses,
    'operatorAlertActive': operatorAlertActive,
  };

  @override
  bool operator ==(Object other) =>
      other is CapabilityState &&
      other.availability == availability &&
      other.reason == reason &&
      other.updatedAt?.toUtc() == updatedAt?.toUtc() &&
      other.retryAfter == retryAfter &&
      other.consecutiveFailures == consecutiveFailures &&
      other.consecutivePasses == consecutivePasses &&
      other.operatorAlertActive == operatorAlertActive;

  @override
  int get hashCode => Object.hash(
    runtimeType,
    availability,
    reason,
    updatedAt?.toUtc(),
    retryAfter,
    consecutiveFailures,
    consecutivePasses,
    operatorAlertActive,
  );

  @override
  String toString() =>
      'CapabilityState(availability: ${availability.name}, '
      'reason: ${reason.name}, '
      'updatedAt: ${updatedAt?.toUtc().toIso8601String()}, '
      'retryAfter: $retryAfter, '
      'consecutiveFailures: $consecutiveFailures, '
      'consecutivePasses: $consecutivePasses, '
      'operatorAlertActive: $operatorAlertActive)';
}

/// Per-store overall availability and granular capability states.
final class StoreCapabilities {
  const StoreCapabilities({
    required this.sourceId,
    this.storeState = CapabilityState.enabled,
    this.capabilities = const {},
  });

  factory StoreCapabilities.fromJson(
    Map<String, dynamic> json, {
    String? fallbackSourceId,
  }) {
    final rawSourceId =
        _pick(json, 'sourceId', 'source_id') ?? fallbackSourceId;
    if (rawSourceId is! String || rawSourceId.trim().isEmpty) {
      throw const FormatException(
        'StoreCapabilities field "sourceId" must be a non-empty string',
      );
    }

    final rawStoreState = _pick(json, 'storeState', 'store_state');
    final CapabilityState storeState;
    if (rawStoreState == null) {
      storeState = CapabilityState.enabled;
    } else if (rawStoreState is Map<String, dynamic>) {
      storeState = CapabilityState.fromJson(rawStoreState);
    } else {
      throw const FormatException(
        'StoreCapabilities field "storeState" must be a JSON object',
      );
    }

    final rawCapabilities = json['capabilities'];
    final parsedCapabilities = <IntegrationCapabilityKey, CapabilityState>{};
    if (rawCapabilities != null) {
      if (rawCapabilities is! Map) {
        throw const FormatException(
          'StoreCapabilities field "capabilities" must be a JSON object',
        );
      }
      for (final entry in rawCapabilities.entries) {
        final rawKey = entry.key;
        if (rawKey is! String) continue;
        final key = _tryParseCapabilityKey(rawKey);
        if (key == null) continue;
        final value = entry.value;
        if (value is! Map<String, dynamic>) {
          throw FormatException(
            'Capability entry "$rawKey" must be a JSON object',
          );
        }
        parsedCapabilities[key] = CapabilityState.fromJson(value);
      }
    }

    return StoreCapabilities(
      sourceId: rawSourceId.trim(),
      storeState: storeState,
      capabilities: Map.unmodifiable(parsedCapabilities),
    );
  }

  final String sourceId;
  final CapabilityState storeState;
  final Map<IntegrationCapabilityKey, CapabilityState> capabilities;

  /// Effective state for [capability], respecting precedence: a store-wide
  /// manual override that disables or quarantines the store overrides any
  /// per-capability state; otherwise per-capability state applies and falls back
  /// to [storeState].
  CapabilityState stateFor(IntegrationCapabilityKey capability) {
    if (storeState.reason == CapabilityReason.manualOverride &&
        storeState.isQuarantinedOrDisabled) {
      return storeState;
    }
    return capabilities[capability] ?? storeState;
  }

  Map<String, dynamic> toJson() => {
    'sourceId': sourceId,
    'storeState': storeState.toJson(),
    'capabilities': {
      for (final entry in capabilities.entries)
        entry.key.name: entry.value.toJson(),
    },
  };

  @override
  bool operator ==(Object other) =>
      other is StoreCapabilities &&
      other.sourceId == sourceId &&
      other.storeState == storeState &&
      _sameMap(other.capabilities, capabilities);

  @override
  int get hashCode => Object.hash(
    runtimeType,
    sourceId,
    storeState,
    Object.hashAllUnordered([
      for (final entry in capabilities.entries)
        Object.hash(entry.key, entry.value),
    ]),
  );

  @override
  String toString() =>
      'StoreCapabilities(sourceId: $sourceId, storeState: $storeState, '
      'capabilities: $capabilities)';
}

/// Snapshot of store and capability availability returned by the integration BFF.
final class CapabilitiesSnapshot {
  const CapabilitiesSnapshot({required this.fetchedAt, this.stores = const {}});

  factory CapabilitiesSnapshot.fromJson(
    Map<String, dynamic> json, {
    DateTime? fallbackFetchedAt,
  }) {
    if (!json.containsKey('stores')) {
      throw const FormatException(
        'CapabilitiesSnapshot missing required "stores" field',
      );
    }

    final rawTimestamp =
        _pick(json, 'fetchedAt', 'fetched_at') ??
        _pick(json, 'updatedAt', 'updated_at');
    final fetchedAt =
        _optionalUtcDateTime(rawTimestamp, 'fetchedAt') ??
        (fallbackFetchedAt?.toUtc() ?? DateTime.now().toUtc());

    final rawStores = json['stores'];
    final parsedStores = <String, StoreCapabilities>{};
    if (rawStores is Map) {
      for (final entry in rawStores.entries) {
        final rawKey = entry.key;
        final value = entry.value;
        if (rawKey is! String || rawKey.trim().isEmpty) {
          throw const FormatException(
            'CapabilitiesSnapshot store key must be a non-empty string',
          );
        }
        if (value is! Map<String, dynamic>) {
          throw FormatException(
            'CapabilitiesSnapshot store "$rawKey" must be a JSON object',
          );
        }
        final store = StoreCapabilities.fromJson(
          value,
          fallbackSourceId: rawKey.trim(),
        );
        parsedStores[store.sourceId] = store;
      }
    } else if (rawStores is List) {
      for (final item in rawStores) {
        if (item is! Map<String, dynamic>) {
          throw const FormatException(
            'CapabilitiesSnapshot store entry must be a JSON object',
          );
        }
        final store = StoreCapabilities.fromJson(item);
        parsedStores[store.sourceId] = store;
      }
    } else {
      throw const FormatException(
        'CapabilitiesSnapshot field "stores" must be a map or list',
      );
    }

    return CapabilitiesSnapshot(
      fetchedAt: fetchedAt,
      stores: Map.unmodifiable(parsedStores),
    );
  }

  final DateTime fetchedAt;
  final Map<String, StoreCapabilities> stores;

  static CapabilitiesSnapshot empty(DateTime at) =>
      CapabilitiesSnapshot(fetchedAt: at.toUtc());

  StoreCapabilities? forStore(String sourceId) => stores[sourceId];

  Map<String, dynamic> toJson() => {
    'fetchedAt': fetchedAt.toUtc().toIso8601String(),
    'stores': {
      for (final entry in stores.entries) entry.key: entry.value.toJson(),
    },
  };

  @override
  bool operator ==(Object other) =>
      other is CapabilitiesSnapshot &&
      other.fetchedAt.toUtc() == fetchedAt.toUtc() &&
      _sameMap(other.stores, stores);

  @override
  int get hashCode => Object.hash(
    runtimeType,
    fetchedAt.toUtc(),
    Object.hashAllUnordered([
      for (final entry in stores.entries) Object.hash(entry.key, entry.value),
    ]),
  );

  @override
  String toString() =>
      'CapabilitiesSnapshot(fetchedAt: ${fetchedAt.toUtc().toIso8601String()}, '
      'stores: ${stores.keys.toList()})';
}

Object? _pick(Map<String, dynamic> json, String camel, String snake) =>
    json.containsKey(camel) ? json[camel] : json[snake];

bool _sameMap<K, V>(Map<K, V> a, Map<K, V> b) {
  if (a.length != b.length) return false;
  for (final entry in a.entries) {
    if (!b.containsKey(entry.key) || b[entry.key] != entry.value) {
      return false;
    }
  }
  return true;
}

int? _optionalNonNegativeInt(Object? raw, String field) {
  if (raw == null) return null;
  if (raw is! int || raw < 0) {
    throw FormatException(
      'Capabilities field "$field" must be a non-negative integer',
    );
  }
  return raw;
}

bool? _optionalBool(Object? raw, String field) {
  if (raw == null) return null;
  if (raw is! bool) {
    throw FormatException('Capabilities field "$field" must be a boolean');
  }
  return raw;
}

DateTime? _optionalUtcDateTime(Object? raw, String field) {
  if (raw == null) return null;
  if (raw is! String || raw.trim().isEmpty) {
    throw FormatException(
      'Capabilities field "$field" must be an ISO-8601 string',
    );
  }
  final parsed = DateTime.tryParse(raw);
  if (parsed == null) {
    throw FormatException(
      'Capabilities field "$field" is not a valid ISO-8601 timestamp',
    );
  }
  return parsed.toUtc();
}

CapabilityAvailability _parseAvailability(Object? raw) {
  if (raw is! String || raw.trim().isEmpty) {
    throw FormatException('Invalid CapabilityAvailability: $raw');
  }
  return switch (raw.trim().toLowerCase()) {
    'enabled' => CapabilityAvailability.enabled,
    'degraded' => CapabilityAvailability.degraded,
    'quarantined' => CapabilityAvailability.quarantined,
    'disabled' => CapabilityAvailability.disabled,
    _ => throw FormatException('Unknown CapabilityAvailability: $raw'),
  };
}

CapabilityReason _parseReason(Object? raw) {
  if (raw == null) return CapabilityReason.none;
  if (raw is! String || raw.trim().isEmpty) {
    throw FormatException('Invalid CapabilityReason: $raw');
  }
  return switch (raw.trim().toLowerCase()) {
    'none' => CapabilityReason.none,
    'manualoverride' ||
    'manual_override' ||
    'manual-override' => CapabilityReason.manualOverride,
    'probefailure' ||
    'probe_failure' ||
    'probe-failure' => CapabilityReason.probeFailure,
    'schemachanged' ||
    'schema_changed' ||
    'schema-changed' => CapabilityReason.schemaChanged,
    'authdrift' || 'auth_drift' || 'auth-drift' => CapabilityReason.authDrift,
    'transientoutage' ||
    'transient_outage' ||
    'transient-outage' => CapabilityReason.transientOutage,
    'canaryauthexpired' ||
    'canary_auth_expired' ||
    'canary-auth-expired' => CapabilityReason.canaryAuthExpired,
    _ => throw FormatException('Unknown CapabilityReason: $raw'),
  };
}

IntegrationCapabilityKey? _tryParseCapabilityKey(String raw) =>
    switch (raw.trim().toLowerCase()) {
      'receipts' => IntegrationCapabilityKey.receipts,
      'loyaltystatic' ||
      'loyalty_static' ||
      'loyalty-static' => IntegrationCapabilityKey.loyaltyStatic,
      'loyaltyrotatingqr' ||
      'loyalty_rotating_qr' ||
      'loyalty-rotating-qr' => IntegrationCapabilityKey.loyaltyRotatingQr,
      'productenrichment' ||
      'product_enrichment' ||
      'product-enrichment' => IntegrationCapabilityKey.productEnrichment,
      _ => null,
    };
