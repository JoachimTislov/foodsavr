import 'dart:async';
import 'dart:convert';
import 'dart:io' show IOException;

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:foodsavr/contracts/integration_capabilities.dart';
import 'package:foodsavr/contracts/loyalty_code.dart';
import 'package:foodsavr/contracts/product_enrichment.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/i_integration_bff_client.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/source_adapter.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/utils/config.dart';
import 'package:http/http.dart' as http;
import 'package:injectable/injectable.dart';
import 'package:logger/logger.dart';

/// Chain-agnostic REST client for the optional store-integration BFF.
///
/// Leaves BFF-backed actions cleanly disabled when no base URL is configured
/// and never accesses `FirebaseAuth.instance` directly during construction.
@LazySingleton(as: IIntegrationBffClient)
class IntegrationBffClient
    implements IIntegrationBffClient, ProductEnrichmentProvider {
  IntegrationBffClient(
    this._authService,
    this._httpClient,
    this._logger, {
    @ignoreParam Future<String?> Function()? getIdToken,
    @ignoreParam String? Function()? resolveBaseUrl,
    @ignoreParam this.timeout = const Duration(seconds: 15),
  }) : _getIdTokenOverride = getIdToken,
       _resolveBaseUrlOverride = resolveBaseUrl;

  static const _loopbackHosts = {'localhost', '127.0.0.1', '10.0.2.2'};

  final IAuthService _authService;
  final http.Client _httpClient;
  final Logger _logger;
  final Future<String?> Function()? _getIdTokenOverride;
  final String? Function()? _resolveBaseUrlOverride;
  final Duration timeout;

  @override
  String get id => 'integration_bff';

  @override
  bool get isConfigured => baseUri != null;

  @override
  Uri? get baseUri {
    final raw = _resolveRawBaseUrl();
    if (raw == null) return null;
    final parsed = Uri.tryParse(raw);
    if (parsed == null || !parsed.hasAuthority || parsed.host.isEmpty) {
      return null;
    }

    final scheme = parsed.scheme.toLowerCase();
    final isHttps = scheme == 'https';
    final isAllowedLocalHttp =
        scheme == 'http' &&
        _loopbackHosts.contains(parsed.host.toLowerCase()) &&
        (Config.isDevelopment || _resolveBaseUrlOverride != null);
    if (!isHttps && !isAllowedLocalHttp) {
      return null;
    }

    return Uri(
      scheme: scheme,
      userInfo: parsed.userInfo,
      host: parsed.host,
      port: parsed.hasPort ? parsed.port : null,
      pathSegments: parsed.pathSegments.where((segment) => segment.isNotEmpty),
    );
  }

  String? _resolveRawBaseUrl() {
    if (_resolveBaseUrlOverride != null) {
      final override = _resolveBaseUrlOverride()?.trim();
      return (override == null || override.isEmpty) ? null : override;
    }
    final fromConfig = Config.integrationBffUrl.trim();
    if (fromConfig.isNotEmpty) return fromConfig;
    try {
      if (!dotenv.isInitialized) return null;
      final fromEnv = dotenv.maybeGet('INTEGRATION_BFF_URL')?.trim();
      return (fromEnv == null || fromEnv.isEmpty) ? null : fromEnv;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<LoyaltyCodePayload> fetchLoyaltyCode(
    String sourceId, {
    LoyaltyCodeMode? mode,
  }) async {
    final uri = _requireEndpoint([
      'v1',
      'integrations',
      sourceId,
      'loyalty-code',
    ], queryParameters: mode == null ? null : {'mode': mode.name});
    final token = await _requireIdToken();
    final response = await _send(
      () => _httpClient.get(uri, headers: _headers(token)),
    );
    _throwIfError(response, isLoyaltyOrTransactions: true);
    final json = _decodeJsonMap(response);
    try {
      return LoyaltyCodePayload.fromJson(json);
    } on FormatException catch (error) {
      throw SourceException(SourceErrorKind.schemaChanged, error.message);
    } on TypeError catch (error) {
      throw SourceException(SourceErrorKind.schemaChanged, '$error');
    }
  }

  @override
  Future<TransactionPage> listTransactions(
    String sourceId, {
    String? since,
  }) async {
    final uri = _requireEndpoint(
      ['v1', 'integrations', sourceId, 'transactions'],
      queryParameters: (since == null || since.isEmpty)
          ? null
          : {'since': since},
    );
    final token = await _requireIdToken();
    final response = await _send(
      () => _httpClient.get(uri, headers: _headers(token)),
    );
    _throwIfError(response, isLoyaltyOrTransactions: true);
    final json = _decodeJsonMap(response);
    try {
      return _parseTransactionPage(json);
    } on FormatException catch (error) {
      throw SourceException(SourceErrorKind.schemaChanged, error.message);
    } on TypeError catch (error) {
      throw SourceException(SourceErrorKind.schemaChanged, '$error');
    }
  }

  @override
  Future<ProductEnrichmentHint?> lookupGtin(String gtin) =>
      lookupProductEnrichment(gtin);

  @override
  Future<ProductEnrichmentHint?> lookupProductEnrichment(String gtin) async {
    final trimmed = gtin.trim();
    if (trimmed.isEmpty) return null;

    final base = baseUri;
    if (base == null) return null;

    final String? token;
    try {
      token = await _resolveIdToken();
    } catch (error, stack) {
      _logger.w(
        'Product enrichment auth token unavailable',
        error: error,
        stackTrace: stack,
      );
      return null;
    }
    if (token == null) return null;

    final uri = _buildUri(base, ['v1', 'enrichment', 'products', trimmed]);
    final http.Response response;
    try {
      response = await _httpClient
          .get(uri, headers: _headers(token))
          .timeout(timeout);
    } on TimeoutException catch (error, stack) {
      _logger.w(
        'Product enrichment lookup timed out',
        error: error,
        stackTrace: stack,
      );
      return null;
    } on http.ClientException catch (error, stack) {
      _logger.w(
        'Product enrichment lookup failed',
        error: error,
        stackTrace: stack,
      );
      return null;
    } on IOException catch (error, stack) {
      _logger.w(
        'Product enrichment I/O error',
        error: error,
        stackTrace: stack,
      );
      return null;
    }

    if (response.statusCode == 404) return null;
    if (response.statusCode < 200 || response.statusCode >= 300) {
      _logger.w(
        'Product enrichment lookup returned HTTP ${response.statusCode}',
      );
      return null;
    }

    try {
      final json = _decodeJsonMap(response);
      return ProductEnrichmentHint.fromJson(json);
    } on SourceException catch (error, stack) {
      _logger.w(
        'Product enrichment returned invalid schema',
        error: error,
        stackTrace: stack,
      );
      return null;
    } on FormatException catch (error, stack) {
      _logger.w(
        'Product enrichment failed to parse',
        error: error,
        stackTrace: stack,
      );
      return null;
    } on TypeError catch (error, stack) {
      _logger.w(
        'Product enrichment had unexpected field types',
        error: error,
        stackTrace: stack,
      );
      return null;
    }
  }

  @override
  Future<BffConnectionStatus> getConnectionStatus(String sourceId) async {
    final base = baseUri;
    if (base == null) {
      return BffConnectionStatus(
        sourceId: sourceId,
        state: BffConnectionState.unavailable,
      );
    }
    final token = await _requireIdToken();
    final uri = _buildUri(base, ['v1', 'integrations', sourceId, 'status']);
    final response = await _send(
      () => _httpClient.get(uri, headers: _headers(token)),
    );
    _throwIfError(response);
    final json = _decodeJsonMap(response);
    try {
      return BffConnectionStatus.fromJson(json);
    } on FormatException catch (error) {
      throw SourceException(SourceErrorKind.schemaChanged, error.message);
    } on TypeError catch (error) {
      throw SourceException(SourceErrorKind.schemaChanged, '$error');
    }
  }

  @override
  Future<List<BffConnectionStatus>> listConnections() async {
    final base = baseUri;
    if (base == null) return const [];

    final token = await _requireIdToken();
    final uri = _buildUri(base, ['v1', 'integrations', 'connections']);
    final response = await _send(
      () => _httpClient.get(uri, headers: _headers(token)),
    );
    _throwIfError(response);
    final decoded = _decodeJson(response);
    try {
      final List<dynamic> rawList;
      if (decoded is List<dynamic>) {
        rawList = decoded;
      } else if (decoded is Map<String, dynamic> &&
          decoded['connections'] is List<dynamic>) {
        rawList = decoded['connections'] as List<dynamic>;
      } else {
        throw const FormatException(
          'Expected a JSON list or {"connections": [...]}',
        );
      }
      return [
        for (final item in rawList)
          if (item is Map<String, dynamic>)
            BffConnectionStatus.fromJson(item)
          else
            throw const FormatException(
              'Connection entry must be a JSON object',
            ),
      ];
    } on FormatException catch (error) {
      throw SourceException(SourceErrorKind.schemaChanged, error.message);
    } on TypeError catch (error) {
      throw SourceException(SourceErrorKind.schemaChanged, '$error');
    }
  }

  @override
  Future<CapabilitiesSnapshot> fetchCapabilities() async {
    final base = baseUri;
    if (base == null) {
      return CapabilitiesSnapshot.empty(DateTime.now().toUtc());
    }

    final token = await _requireIdToken();
    final uri = _buildUri(base, ['v1', 'integrations', 'capabilities']);
    final response = await _send(
      () => _httpClient.get(uri, headers: _headers(token)),
    );
    _throwIfError(response);
    final json = _decodeJsonMap(response);
    try {
      return CapabilitiesSnapshot.fromJson(json);
    } on FormatException catch (error) {
      throw SourceException(SourceErrorKind.schemaChanged, error.message);
    } on TypeError catch (error) {
      throw SourceException(SourceErrorKind.schemaChanged, '$error');
    }
  }

  @override
  Future<void> handoffTokens({
    required String sourceId,
    required String accessToken,
    required String refreshToken,
    String? idToken,
    DateTime? expiresAt,
    required String consentVersion,
  }) async {
    final uri = _requireEndpoint(['v1', 'integrations', sourceId, 'tokens']);
    final firebaseToken = await _requireIdToken();
    final body = jsonEncode({
      'accessToken': accessToken,
      'refreshToken': refreshToken,
      'idToken': ?idToken,
      if (expiresAt != null) 'expiresAt': expiresAt.toUtc().toIso8601String(),
      'consentVersion': consentVersion,
    });
    final response = await _send(
      () => _httpClient.post(
        uri,
        headers: _headers(firebaseToken, jsonBody: true),
        body: body,
      ),
    );
    _throwIfError(response);
  }

  @override
  Future<void> disconnect(String sourceId) async {
    final uri = _requireEndpoint(['v1', 'integrations', sourceId, 'tokens']);
    final firebaseToken = await _requireIdToken();
    final response = await _send(
      () => _httpClient.delete(uri, headers: _headers(firebaseToken)),
    );
    _throwIfError(response);
  }

  Uri _requireEndpoint(
    List<String> segments, {
    Map<String, String>? queryParameters,
  }) {
    final base = baseUri;
    if (base == null) {
      throw const SourceException(
        SourceErrorKind.unavailable,
        'Integration BFF is not configured',
      );
    }
    return _buildUri(base, segments, queryParameters: queryParameters);
  }

  Uri _buildUri(
    Uri base,
    List<String> segments, {
    Map<String, String>? queryParameters,
  }) => base.replace(
    pathSegments: [
      ...base.pathSegments.where((segment) => segment.isNotEmpty),
      ...segments,
    ],
    queryParameters: (queryParameters == null || queryParameters.isEmpty)
        ? null
        : queryParameters,
  );

  Future<String> _requireIdToken() async {
    final token = await _resolveIdToken();
    if (token == null) {
      throw const SourceException(
        SourceErrorKind.notConnected,
        'Sign in required',
      );
    }
    return token;
  }

  Future<String?> _resolveIdToken() async {
    if (_getIdTokenOverride != null) {
      final token = await _getIdTokenOverride();
      return (token == null || token.trim().isEmpty) ? null : token;
    }
    final user = _authService.currentUser;
    if (user == null) return null;
    final token = await user.getIdToken();
    return (token == null || token.trim().isEmpty) ? null : token;
  }

  Map<String, String> _headers(String token, {bool jsonBody = false}) => {
    'Authorization': 'Bearer $token',
    'Accept': 'application/json',
    if (jsonBody) 'Content-Type': 'application/json',
  };

  Future<http.Response> _send(Future<http.Response> Function() request) async {
    try {
      return await request().timeout(timeout);
    } on TimeoutException catch (error) {
      throw SourceException(SourceErrorKind.unavailable, '$error');
    } on http.ClientException catch (error) {
      throw SourceException(SourceErrorKind.unavailable, '$error');
    } on IOException catch (error) {
      throw SourceException(SourceErrorKind.unavailable, '$error');
    }
  }

  void _throwIfError(
    http.Response response, {
    bool isLoyaltyOrTransactions = false,
  }) {
    final status = response.statusCode;
    if (status >= 200 && status < 300) return;

    final errorCode = _extractErrorCode(response);
    final kind = switch (status) {
      401 => SourceErrorKind.unauthorized,
      403 => switch (errorCode) {
        'not_connected' => SourceErrorKind.notConnected,
        'reconnect_required' ||
        'token_expired' ||
        'unauthorized' => SourceErrorKind.unauthorized,
        _ => SourceErrorKind.unauthorized,
      },
      404 =>
        (errorCode == 'not_connected' || isLoyaltyOrTransactions)
            ? SourceErrorKind.notConnected
            : SourceErrorKind.unavailable,
      412 => SourceErrorKind.notConnected,
      429 => SourceErrorKind.rateLimited,
      _ => SourceErrorKind.unavailable,
    };
    throw SourceException(kind, 'BFF request failed with HTTP $status');
  }

  String? _extractErrorCode(http.Response response) {
    if (response.bodyBytes.isEmpty) return null;
    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is Map<String, dynamic>) {
        final raw = decoded['code'] ?? decoded['error'];
        if (raw is String && raw.trim().isNotEmpty) {
          return raw.trim().toLowerCase();
        }
      }
    } catch (_) {
      // Non-JSON error bodies still map cleanly by HTTP status code.
    }
    return null;
  }

  dynamic _decodeJson(http.Response response) {
    try {
      return jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException catch (error) {
      throw SourceException(SourceErrorKind.schemaChanged, error.message);
    }
  }

  Map<String, dynamic> _decodeJsonMap(http.Response response) {
    final decoded = _decodeJson(response);
    if (decoded is! Map<String, dynamic>) {
      throw const SourceException(
        SourceErrorKind.schemaChanged,
        'Expected a JSON object',
      );
    }
    return decoded;
  }

  TransactionPage _parseTransactionPage(Map<String, dynamic> json) {
    final rawTransactions = json['transactions'];
    if (rawTransactions is! List) {
      throw const FormatException('Missing or invalid "transactions" list');
    }

    final rawCursor = json.containsKey('cursor')
        ? json['cursor']
        : (json.containsKey('nextCursor')
              ? json['nextCursor']
              : json['next_cursor']);
    if (rawCursor != null && rawCursor is! String) {
      throw const FormatException('TransactionPage "cursor" must be a string');
    }
    final cursor = rawCursor is String && rawCursor.trim().isNotEmpty
        ? rawCursor
        : null;

    final transactions = <RawTransaction>[
      for (final rawTx in rawTransactions)
        if (rawTx is Map<String, dynamic>)
          _parseTransaction(rawTx)
        else
          throw const FormatException(
            'Transaction entry must be a JSON object',
          ),
    ];
    return TransactionPage(transactions, cursor: cursor);
  }

  RawTransaction _parseTransaction(Map<String, dynamic> json) {
    final externalId = _requireNonEmptyField(
      json['externalId'] ?? json['external_id'] ?? json['id'],
      'externalId',
    );
    final chain = _requireNonEmptyField(
      json['chain'] ?? json['chainName'] ?? json['chain_name'],
      'chain',
    );

    final rawLines = json['lines'];
    if (rawLines != null && rawLines is! List) {
      throw const FormatException('Transaction "lines" must be a list');
    }
    final lines = <RawTransactionLine>[
      if (rawLines is List)
        for (final rawLine in rawLines)
          if (rawLine is Map<String, dynamic>)
            _parseTransactionLine(rawLine)
          else
            throw const FormatException(
              'Transaction line must be a JSON object',
            ),
    ];

    return RawTransaction(externalId: externalId, chain: chain, lines: lines);
  }

  RawTransactionLine _parseTransactionLine(Map<String, dynamic> json) {
    final externalId = _requireNonEmptyField(
      json['externalId'] ??
          json['external_id'] ??
          json['productCode'] ??
          json['product_code'] ??
          json['id'],
      'line.externalId',
    );
    final name = _requireNonEmptyField(json['name'], 'line.name');

    final rawQuantity = json['quantity'];
    final int quantity;
    if (rawQuantity == null) {
      quantity = 1;
    } else if (rawQuantity is int) {
      quantity = rawQuantity;
    } else if (rawQuantity is num &&
        !rawQuantity.isNaN &&
        !rawQuantity.isInfinite &&
        rawQuantity == rawQuantity.truncate()) {
      quantity = rawQuantity.toInt();
    } else {
      throw const FormatException('Transaction line "quantity" must be an int');
    }

    final rawBarcode = json['barcode'] ?? json['gtin'];
    if (rawBarcode != null && rawBarcode is! String) {
      throw const FormatException(
        'Transaction line "barcode" must be a string',
      );
    }
    final barcode = rawBarcode is String && rawBarcode.trim().isNotEmpty
        ? rawBarcode
        : null;

    return RawTransactionLine(
      externalId: externalId,
      name: name,
      quantity: quantity,
      barcode: barcode,
    );
  }

  String _requireNonEmptyField(Object? raw, String field) {
    if (raw is! String || raw.trim().isEmpty) {
      throw FormatException('Missing or invalid "$field"');
    }
    return raw;
  }
}
