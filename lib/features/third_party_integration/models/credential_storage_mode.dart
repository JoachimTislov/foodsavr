/// Current version of the proxy transparency disclosure that a user must
/// accept before enabling server-backed integration token storage.
const currentProxyConsentVersion = '2026-12-22.1';

/// Where a signed-in account's grocery store OAuth credentials are kept.
enum CredentialStorageMode {
  /// Tokens stay in the phone's Keychain/Keystore and are never sent to a BFF.
  deviceOnly,

  /// Tokens are handed off over TLS to the configured integration BFF so
  /// Web/PWA and other devices can read loyalty codes and receipts.
  serverBff,
}

/// Recorded acceptance of the proxy transparency notice for one BFF host.
final class ProxyConsentRecord {
  const ProxyConsentRecord({
    required this.version,
    required this.acceptedAt,
    required this.bffHost,
  });

  factory ProxyConsentRecord.fromJson(Map<String, dynamic> json) {
    final version = json['version'];
    if (version is! String || version.trim().isEmpty) {
      throw const FormatException(
        'ProxyConsentRecord field "version" must be a non-empty string',
      );
    }

    final rawAcceptedAt = json['acceptedAt'];
    if (rawAcceptedAt is! String || rawAcceptedAt.trim().isEmpty) {
      throw const FormatException(
        'ProxyConsentRecord field "acceptedAt" must be an ISO-8601 string',
      );
    }
    final parsedAcceptedAt = DateTime.tryParse(rawAcceptedAt);
    if (parsedAcceptedAt == null) {
      throw const FormatException(
        'ProxyConsentRecord field "acceptedAt" is not a valid timestamp',
      );
    }

    final bffHost = json['bffHost'];
    if (bffHost is! String || bffHost.trim().isEmpty) {
      throw const FormatException(
        'ProxyConsentRecord field "bffHost" must be a non-empty string',
      );
    }

    return ProxyConsentRecord(
      version: version.trim(),
      acceptedAt: parsedAcceptedAt.toUtc(),
      bffHost: bffHost.trim().toLowerCase(),
    );
  }

  final String version;
  final DateTime acceptedAt;
  final String bffHost;

  Map<String, dynamic> toJson() => {
    'version': version,
    'acceptedAt': acceptedAt.toUtc().toIso8601String(),
    'bffHost': bffHost,
  };

  @override
  bool operator ==(Object other) =>
      other is ProxyConsentRecord &&
      other.version == version &&
      other.acceptedAt.toUtc() == acceptedAt.toUtc() &&
      other.bffHost.toLowerCase() == bffHost.toLowerCase();

  @override
  int get hashCode => Object.hash(
    runtimeType,
    version,
    acceptedAt.toUtc(),
    bffHost.toLowerCase(),
  );

  @override
  String toString() =>
      'ProxyConsentRecord(version: $version, '
      'acceptedAt: ${acceptedAt.toUtc().toIso8601String()}, '
      'bffHost: $bffHost)';
}
