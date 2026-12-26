import 'package:foodsavr/contracts/integration_capabilities.dart';
import 'package:foodsavr/contracts/loyalty_code.dart';
import 'package:foodsavr/contracts/product_enrichment.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/source_adapter.dart';

/// Connection lifecycle state reported by the chain-agnostic integration BFF.
enum BffConnectionState { connected, needsReconnect, disconnected, unavailable }

/// Connection metadata for one [sourceId] reported by [IIntegrationBffClient].
final class BffConnectionStatus {
  const BffConnectionStatus({
    required this.sourceId,
    required this.state,
    this.capabilities = const {},
    this.updatedAt,
    this.memberLabel,
  });

  factory BffConnectionStatus.fromJson(Map<String, dynamic> json) {
    final rawSourceId = json.containsKey('sourceId')
        ? json['sourceId']
        : json['source_id'];
    if (rawSourceId is! String || rawSourceId.trim().isEmpty) {
      throw const FormatException(
        'BffConnectionStatus field "sourceId" must be a non-empty string',
      );
    }

    final state = _parseConnectionState(json['state']);
    final capabilities = _parseCapabilities(json['capabilities']);

    final rawUpdatedAt = json.containsKey('updatedAt')
        ? json['updatedAt']
        : json['updated_at'];
    DateTime? updatedAt;
    if (rawUpdatedAt != null) {
      if (rawUpdatedAt is! String || rawUpdatedAt.trim().isEmpty) {
        throw const FormatException(
          'BffConnectionStatus field "updatedAt" must be an ISO-8601 string',
        );
      }
      final parsed = DateTime.tryParse(rawUpdatedAt);
      if (parsed == null) {
        throw const FormatException(
          'BffConnectionStatus field "updatedAt" is not a valid timestamp',
        );
      }
      updatedAt = parsed.toUtc();
    }

    final rawMemberLabel = json.containsKey('memberLabel')
        ? json['memberLabel']
        : json['member_label'];
    if (rawMemberLabel != null && rawMemberLabel is! String) {
      throw const FormatException(
        'BffConnectionStatus field "memberLabel" must be a string',
      );
    }
    final memberLabel =
        rawMemberLabel is String && rawMemberLabel.trim().isNotEmpty
        ? rawMemberLabel
        : null;

    return BffConnectionStatus(
      sourceId: rawSourceId,
      state: state,
      capabilities: capabilities,
      updatedAt: updatedAt,
      memberLabel: memberLabel,
    );
  }

  final String sourceId;
  final BffConnectionState state;
  final Set<SourceCapability> capabilities;
  final DateTime? updatedAt;
  final String? memberLabel;

  Map<String, dynamic> toJson() => {
    'sourceId': sourceId,
    'state': state.name,
    'capabilities': [for (final capability in capabilities) capability.name],
    if (updatedAt != null) 'updatedAt': updatedAt!.toUtc().toIso8601String(),
    if (memberLabel != null) 'memberLabel': memberLabel,
  };

  @override
  bool operator ==(Object other) =>
      other is BffConnectionStatus &&
      other.sourceId == sourceId &&
      other.state == state &&
      other.capabilities.length == capabilities.length &&
      other.capabilities.containsAll(capabilities) &&
      other.updatedAt?.toUtc() == updatedAt?.toUtc() &&
      other.memberLabel == memberLabel;

  @override
  int get hashCode => Object.hash(
    runtimeType,
    sourceId,
    state,
    Object.hashAllUnordered(capabilities),
    updatedAt?.toUtc(),
    memberLabel,
  );

  @override
  String toString() =>
      'BffConnectionStatus(sourceId: $sourceId, state: ${state.name}, '
      'capabilities: $capabilities, '
      'updatedAt: ${updatedAt?.toUtc().toIso8601String()}, '
      'memberLabel: $memberLabel)';
}

/// Chain-agnostic REST client boundary for the optional store-integration BFF.
abstract interface class IIntegrationBffClient {
  bool get isConfigured;
  Uri? get baseUri;

  Future<LoyaltyCodePayload> fetchLoyaltyCode(
    String sourceId, {
    LoyaltyCodeMode? mode,
  });

  Future<TransactionPage> listTransactions(
    String sourceId, {
    String? since,
    bool forceRefresh = false,
  });

  Future<ProductEnrichmentHint?> lookupProductEnrichment(String gtin);

  Future<BffConnectionStatus> getConnectionStatus(String sourceId);

  Future<List<BffConnectionStatus>> listConnections();

  Future<CapabilitiesSnapshot> fetchCapabilities();

  Future<void> handoffTokens({
    required String sourceId,
    required String accessToken,
    required String refreshToken,
    String? idToken,
    DateTime? expiresAt,
    required String consentVersion,
  });

  Future<void> disconnect(String sourceId);
}

BffConnectionState _parseConnectionState(Object? raw) {
  if (raw is! String || raw.trim().isEmpty) {
    throw FormatException('Invalid BffConnectionState: $raw');
  }
  return switch (raw.trim().toLowerCase()) {
    'connected' => BffConnectionState.connected,
    'needsreconnect' ||
    'needs_reconnect' ||
    'needs-reconnect' => BffConnectionState.needsReconnect,
    'disconnected' => BffConnectionState.disconnected,
    'unavailable' => BffConnectionState.unavailable,
    _ => throw FormatException('Unknown BffConnectionState: $raw'),
  };
}

Set<SourceCapability> _parseCapabilities(Object? raw) {
  if (raw == null) return const {};
  if (raw is! List) {
    throw const FormatException(
      'BffConnectionStatus field "capabilities" must be a list',
    );
  }
  final parsed = <SourceCapability>{};
  for (final item in raw) {
    if (item is! String) {
      throw const FormatException(
        'BffConnectionStatus capability entry must be a string',
      );
    }
    final capability = switch (item.trim().toLowerCase()) {
      'purchasehistory' ||
      'purchase_history' ||
      'purchase-history' => SourceCapability.purchaseHistory,
      'productcatalog' ||
      'product_catalog' ||
      'product-catalog' => SourceCapability.productCatalog,
      'offers' => SourceCapability.offers,
      'loyaltycode' ||
      'loyalty_code' ||
      'loyalty-code' => SourceCapability.loyaltyCode,
      'productenrichment' ||
      'product_enrichment' ||
      'product-enrichment' => SourceCapability.productEnrichment,
      _ => null,
    };
    if (capability != null) {
      parsed.add(capability);
    }
  }
  return Set.unmodifiable(parsed);
}
