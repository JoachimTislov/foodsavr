import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io' show IOException;

import 'package:clock/clock.dart';
import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:firebase_core/firebase_core.dart';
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
/// and never accesses `FirebaseAuth.instance` or `FirebaseAppCheck.instance`
/// directly during construction.
@LazySingleton(as: IIntegrationBffClient)
class IntegrationBffClient
    implements IIntegrationBffClient, ProductEnrichmentProvider {
  IntegrationBffClient(
    this._authService,
    this._httpClient,
    this._logger, {
    @ignoreParam Future<String?> Function()? getIdToken,
    @ignoreParam Future<String?> Function()? appCheckTokenProvider,
    @ignoreParam String? Function()? resolveBaseUrl,
    @ignoreParam Clock? clock,
    @ignoreParam this.timeout = const Duration(seconds: 15),
  }) : _getIdTokenOverride = getIdToken,
       _appCheckTokenProvider = appCheckTokenProvider,
       _resolveBaseUrlOverride = resolveBaseUrl,
       _clock = clock ?? const Clock();

  static const _loopbackHosts = {'localhost', '127.0.0.1', '10.0.2.2'};

  static const capabilitiesDefaultTtl = Duration(hours: 24);
  static const connectionsDefaultTtl = Duration(minutes: 5);
  static const statusDefaultTtl = Duration(minutes: 5);
  static const transactionsDefaultTtl = Duration(minutes: 15);
  static const enrichmentHitDefaultTtl = Duration(hours: 24);
  static const enrichmentMissDefaultTtl = Duration(hours: 6);
  static const enrichmentCacheMaxEntries = 500;
  static const defaultRetryAfter = Duration(seconds: 60);

  final IAuthService _authService;
  final http.Client _httpClient;
  final Logger _logger;
  final Future<String?> Function()? _getIdTokenOverride;
  final Future<String?> Function()? _appCheckTokenProvider;
  final String? Function()? _resolveBaseUrlOverride;
  final Clock _clock;
  final Duration timeout;

  String? _lastBaseUrl;
  String? _lastUserScope;

  _CachedValue<CapabilitiesSnapshot>? _capabilitiesCache;
  _CachedValue<List<BffConnectionStatus>>? _connectionsCache;
  final Map<String, _CachedValue<BffConnectionStatus>> _statusCache = {};
  final Map<String, _CachedValue<TransactionPage>> _transactionsCache = {};
  final LinkedHashMap<String, _CachedValue<ProductEnrichmentHint?>>
  _enrichmentCache = LinkedHashMap();
  final Map<String, DateTime> _rateLimitUntil = {};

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
      'integrations',
      sourceId,
      'loyalty-code',
    ], queryParameters: mode == null ? null : {'mode': mode.name});
    _syncCacheScopes(uri);
    final bucket = 'loyalty:$sourceId';
    _throwIfRateLimited(bucket);

    final token = await _requireIdToken();
    final appCheckToken = await _resolveAppCheckToken();
    final response = await _send(
      () => _httpClient.get(
        uri,
        headers: _headers(token, appCheckToken: appCheckToken),
      ),
    );
    _throwIfError(response, bucket: bucket, isLoyaltyOrTransactions: true);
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
    bool forceRefresh = false,
  }) async {
    final uri = _requireEndpoint(
      ['integrations', sourceId, 'transactions'],
      queryParameters: (since == null || since.isEmpty)
          ? null
          : {'since': since},
    );
    _syncCacheScopes(uri);

    final cacheKey = _transactionsCacheKey(sourceId, since);
    final now = _clock.now().toUtc();
    final cached = _transactionsCache[cacheKey];
    if (!forceRefresh && cached != null && now.isBefore(cached.expiresAt)) {
      return cached.value;
    }

    final bucket = 'transactions:$sourceId';
    _throwIfRateLimited(bucket);

    final token = await _requireIdToken();
    final appCheckToken = await _resolveAppCheckToken();
    final response = await _send(
      () => _httpClient.get(
        uri,
        headers: _headers(
          token,
          appCheckToken: appCheckToken,
          ifNoneMatch: cached?.etag,
        ),
      ),
    );

    if (response.statusCode == 304) {
      if (cached == null) {
        throw const SourceException(
          SourceErrorKind.schemaChanged,
          'Unexpected 304 Not Modified response',
        );
      }
      final ttl = _resolveTtl(response, defaultTtl: transactionsDefaultTtl);
      final updated = _CachedValue(
        value: cached.value,
        expiresAt: _clock.now().toUtc().add(ttl),
        etag: _extractEtag(response) ?? cached.etag,
      );
      if (!_hasNoStore(response)) {
        _transactionsCache[cacheKey] = updated;
      }
      return cached.value;
    }

    _throwIfError(response, bucket: bucket, isLoyaltyOrTransactions: true);
    final json = _decodeJsonMap(response);
    final TransactionPage page;
    try {
      page = _parseTransactionPage(json);
    } on FormatException catch (error) {
      throw SourceException(SourceErrorKind.schemaChanged, error.message);
    } on TypeError catch (error) {
      throw SourceException(SourceErrorKind.schemaChanged, '$error');
    }

    if (!_hasNoStore(response)) {
      final ttl = _resolveTtl(response, defaultTtl: transactionsDefaultTtl);
      _transactionsCache[cacheKey] = _CachedValue(
        value: page,
        expiresAt: _clock.now().toUtc().add(ttl),
        etag: _extractEtag(response),
      );
    }
    return page;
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
    _syncCacheScopes(base);

    final now = _clock.now().toUtc();
    final cached = _enrichmentCache[trimmed];
    if (cached != null) {
      _touchEnrichmentCache(trimmed, cached);
      if (now.isBefore(cached.expiresAt)) {
        return cached.value;
      }
    }

    const bucket = 'enrichment';
    final limitedUntil = _rateLimitUntil[bucket];
    if (limitedUntil != null && now.isBefore(limitedUntil)) {
      _logger.w(
        'Product enrichment skipped during BFF rate-limit cooldown '
        '(${limitedUntil.difference(now).inSeconds}s remaining)',
      );
      return null;
    }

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

    final appCheckToken = await _resolveAppCheckToken();
    final uri = _buildUri(base, ['enrichment', 'products', trimmed]);
    final http.Response response;
    try {
      response = await _httpClient
          .get(
            uri,
            headers: _headers(
              token,
              appCheckToken: appCheckToken,
              ifNoneMatch: cached?.etag,
            ),
          )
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

    if (response.statusCode == 304 && cached != null) {
      final defaultTtl = cached.value == null
          ? enrichmentMissDefaultTtl
          : enrichmentHitDefaultTtl;
      final ttl = _resolveTtl(response, defaultTtl: defaultTtl);
      final refreshed = _CachedValue<ProductEnrichmentHint?>(
        value: cached.value,
        expiresAt: _clock.now().toUtc().add(ttl),
        etag: _extractEtag(response) ?? cached.etag,
      );
      if (!_hasNoStore(response)) {
        _putEnrichmentCache(trimmed, refreshed);
      }
      return cached.value;
    }

    if (response.statusCode == 429) {
      final retryAfter = _recordRateLimit(bucket, response);
      _logger.w(
        'Product enrichment rate limited by BFF '
        '(retryAfter=${retryAfter.inSeconds}s)',
      );
      return null;
    }

    if (response.statusCode == 404) {
      if (!_hasNoStore(response)) {
        final ttl = _resolveTtl(response, defaultTtl: enrichmentMissDefaultTtl);
        _putEnrichmentCache(
          trimmed,
          _CachedValue<ProductEnrichmentHint?>(
            value: null,
            expiresAt: _clock.now().toUtc().add(ttl),
            etag: _extractEtag(response),
          ),
        );
      }
      return null;
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      _logger.w(
        'Product enrichment lookup returned HTTP ${response.statusCode}',
      );
      return null;
    }

    try {
      final json = _decodeJsonMap(response);
      final hint = ProductEnrichmentHint.fromJson(json);
      if (!_hasNoStore(response)) {
        final ttl = _resolveTtl(response, defaultTtl: enrichmentHitDefaultTtl);
        _putEnrichmentCache(
          trimmed,
          _CachedValue<ProductEnrichmentHint?>(
            value: hint,
            expiresAt: _clock.now().toUtc().add(ttl),
            etag: _extractEtag(response),
          ),
        );
      }
      return hint;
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
    _syncCacheScopes(base);

    final now = _clock.now().toUtc();
    final cached = _statusCache[sourceId];
    if (cached != null && now.isBefore(cached.expiresAt)) {
      return cached.value;
    }

    final bucket = 'status:$sourceId';
    _throwIfRateLimited(bucket);

    final token = await _requireIdToken();
    final appCheckToken = await _resolveAppCheckToken();
    final uri = _buildUri(base, ['integrations', sourceId, 'status']);
    final response = await _send(
      () => _httpClient.get(
        uri,
        headers: _headers(
          token,
          appCheckToken: appCheckToken,
          ifNoneMatch: cached?.etag,
        ),
      ),
    );

    if (response.statusCode == 304) {
      if (cached == null) {
        throw const SourceException(
          SourceErrorKind.schemaChanged,
          'Unexpected 304 Not Modified response',
        );
      }
      final ttl = _resolveTtl(response, defaultTtl: statusDefaultTtl);
      final updated = _CachedValue(
        value: cached.value,
        expiresAt: _clock.now().toUtc().add(ttl),
        etag: _extractEtag(response) ?? cached.etag,
      );
      if (!_hasNoStore(response)) {
        _statusCache[sourceId] = updated;
      }
      return cached.value;
    }

    _throwIfError(response, bucket: bucket);
    final json = _decodeJsonMap(response);
    final BffConnectionStatus status;
    try {
      status = BffConnectionStatus.fromJson(json);
    } on FormatException catch (error) {
      throw SourceException(SourceErrorKind.schemaChanged, error.message);
    } on TypeError catch (error) {
      throw SourceException(SourceErrorKind.schemaChanged, '$error');
    }

    if (!_hasNoStore(response)) {
      final ttl = _resolveTtl(response, defaultTtl: statusDefaultTtl);
      _statusCache[sourceId] = _CachedValue(
        value: status,
        expiresAt: _clock.now().toUtc().add(ttl),
        etag: _extractEtag(response),
      );
    }
    return status;
  }

  @override
  Future<List<BffConnectionStatus>> listConnections() async {
    final base = baseUri;
    if (base == null) return const [];
    _syncCacheScopes(base);

    final now = _clock.now().toUtc();
    final cached = _connectionsCache;
    if (cached != null && now.isBefore(cached.expiresAt)) {
      return cached.value;
    }

    const bucket = 'connections';
    _throwIfRateLimited(bucket);

    final token = await _requireIdToken();
    final appCheckToken = await _resolveAppCheckToken();
    final uri = _buildUri(base, ['integrations', 'connections']);
    final response = await _send(
      () => _httpClient.get(
        uri,
        headers: _headers(
          token,
          appCheckToken: appCheckToken,
          ifNoneMatch: cached?.etag,
        ),
      ),
    );

    if (response.statusCode == 304) {
      if (cached == null) {
        throw const SourceException(
          SourceErrorKind.schemaChanged,
          'Unexpected 304 Not Modified response',
        );
      }
      final ttl = _resolveTtl(response, defaultTtl: connectionsDefaultTtl);
      final updated = _CachedValue(
        value: cached.value,
        expiresAt: _clock.now().toUtc().add(ttl),
        etag: _extractEtag(response) ?? cached.etag,
      );
      if (!_hasNoStore(response)) {
        _connectionsCache = updated;
      }
      return cached.value;
    }

    _throwIfError(response, bucket: bucket);
    final decoded = _decodeJson(response);
    final List<BffConnectionStatus> list;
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
      list = List.unmodifiable([
        for (final item in rawList)
          if (item is Map<String, dynamic>)
            BffConnectionStatus.fromJson(item)
          else
            throw const FormatException(
              'Connection entry must be a JSON object',
            ),
      ]);
    } on FormatException catch (error) {
      throw SourceException(SourceErrorKind.schemaChanged, error.message);
    } on TypeError catch (error) {
      throw SourceException(SourceErrorKind.schemaChanged, '$error');
    }

    if (!_hasNoStore(response)) {
      final ttl = _resolveTtl(response, defaultTtl: connectionsDefaultTtl);
      _connectionsCache = _CachedValue(
        value: list,
        expiresAt: _clock.now().toUtc().add(ttl),
        etag: _extractEtag(response),
      );
    }
    return list;
  }

  @override
  Future<CapabilitiesSnapshot> fetchCapabilities() async {
    final base = baseUri;
    if (base == null) {
      return CapabilitiesSnapshot.empty(_clock.now().toUtc());
    }
    _syncCacheScopes(base);

    final now = _clock.now().toUtc();
    final cached = _capabilitiesCache;
    if (cached != null && now.isBefore(cached.expiresAt)) {
      return cached.value;
    }

    const bucket = 'capabilities';
    _throwIfRateLimited(bucket);

    final token = await _requireIdToken();
    final appCheckToken = await _resolveAppCheckToken();
    final uri = _buildUri(base, ['integrations', 'capabilities']);
    final response = await _send(
      () => _httpClient.get(
        uri,
        headers: _headers(
          token,
          appCheckToken: appCheckToken,
          ifNoneMatch: cached?.etag,
        ),
      ),
    );

    if (response.statusCode == 304) {
      if (cached == null) {
        throw const SourceException(
          SourceErrorKind.schemaChanged,
          'Unexpected 304 Not Modified response',
        );
      }
      final ttl = _resolveTtl(response, defaultTtl: capabilitiesDefaultTtl);
      final updated = _CachedValue(
        value: cached.value,
        expiresAt: _clock.now().toUtc().add(ttl),
        etag: _extractEtag(response) ?? cached.etag,
      );
      if (!_hasNoStore(response)) {
        _capabilitiesCache = updated;
      }
      return cached.value;
    }

    _throwIfError(response, bucket: bucket);
    final json = _decodeJsonMap(response);
    final CapabilitiesSnapshot snapshot;
    try {
      snapshot = CapabilitiesSnapshot.fromJson(json);
    } on FormatException catch (error) {
      throw SourceException(SourceErrorKind.schemaChanged, error.message);
    } on TypeError catch (error) {
      throw SourceException(SourceErrorKind.schemaChanged, '$error');
    }

    if (!_hasNoStore(response)) {
      final ttl = _resolveTtl(response, defaultTtl: capabilitiesDefaultTtl);
      _capabilitiesCache = _CachedValue(
        value: snapshot,
        expiresAt: _clock.now().toUtc().add(ttl),
        etag: _extractEtag(response),
      );
    }
    return snapshot;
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
    final uri = _requireEndpoint(['integrations', sourceId, 'tokens']);
    _syncCacheScopes(uri);
    final bucket = 'tokens:$sourceId';
    _throwIfRateLimited(bucket);

    final firebaseToken = await _requireIdToken();
    final appCheckToken = await _resolveAppCheckToken();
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
        headers: _headers(
          firebaseToken,
          appCheckToken: appCheckToken,
          jsonBody: true,
        ),
        body: body,
      ),
    );
    _throwIfError(response, bucket: bucket);
    _invalidateSourceConnectionCaches(sourceId);
  }

  @override
  Future<void> disconnect(String sourceId) async {
    final uri = _requireEndpoint(['integrations', sourceId, 'tokens']);
    _syncCacheScopes(uri);
    final bucket = 'tokens:$sourceId';
    _throwIfRateLimited(bucket);

    final firebaseToken = await _requireIdToken();
    final appCheckToken = await _resolveAppCheckToken();
    final response = await _send(
      () => _httpClient.delete(
        uri,
        headers: _headers(firebaseToken, appCheckToken: appCheckToken),
      ),
    );
    _throwIfError(response, bucket: bucket);
    _invalidateSourceConnectionCaches(sourceId, clearTransactions: true);
  }

  void _invalidateSourceConnectionCaches(
    String sourceId, {
    bool clearTransactions = false,
  }) {
    _connectionsCache = null;
    _statusCache.remove(sourceId);
    if (clearTransactions) {
      final prefix = '$sourceId|';
      _transactionsCache.removeWhere((key, _) => key.startsWith(prefix));
    }
  }

  void _syncCacheScopes(Uri uri) {
    final baseKey = uri.origin;
    final userKey = _currentUserScope();
    if (_lastBaseUrl != baseKey) {
      _lastBaseUrl = baseKey;
      _lastUserScope = userKey;
      _capabilitiesCache = null;
      _connectionsCache = null;
      _statusCache.clear();
      _transactionsCache.clear();
      _enrichmentCache.clear();
      _rateLimitUntil.clear();
      return;
    }
    if (_lastUserScope != userKey) {
      _lastUserScope = userKey;
      _connectionsCache = null;
      _statusCache.clear();
      _transactionsCache.clear();
      _rateLimitUntil.removeWhere(
        (key, _) => key != 'capabilities' && key != 'enrichment',
      );
    }
  }

  String _currentUserScope() =>
      _authService.currentUser?.uid ?? _authService.getUserId() ?? '';

  static String _transactionsCacheKey(String sourceId, String? since) =>
      '$sourceId|${since ?? ''}';

  void _touchEnrichmentCache(
    String key,
    _CachedValue<ProductEnrichmentHint?> entry,
  ) {
    _enrichmentCache.remove(key);
    _enrichmentCache[key] = entry;
  }

  void _putEnrichmentCache(
    String key,
    _CachedValue<ProductEnrichmentHint?> entry,
  ) {
    _enrichmentCache.remove(key);
    _enrichmentCache[key] = entry;
    while (_enrichmentCache.length > enrichmentCacheMaxEntries) {
      _enrichmentCache.remove(_enrichmentCache.keys.first);
    }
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

  Future<String?> _resolveAppCheckToken() async {
    final String? raw;
    try {
      if (_appCheckTokenProvider != null) {
        raw = await _appCheckTokenProvider();
      } else {
        if (Firebase.apps.isEmpty) return null;
        raw = await FirebaseAppCheck.instance.getToken();
      }
    } catch (error, stack) {
      _logger.w(
        'Firebase App Check token unavailable',
        error: error,
        stackTrace: stack,
      );
      return null;
    }
    if (raw == null) return null;
    final trimmed = raw.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  Map<String, String> _headers(
    String token, {
    String? appCheckToken,
    bool jsonBody = false,
    String? ifNoneMatch,
  }) => {
    'Authorization': 'Bearer $token',
    if (appCheckToken != null && appCheckToken.isNotEmpty)
      'X-Firebase-AppCheck': appCheckToken,
    'Accept': 'application/json',
    if (jsonBody) 'Content-Type': 'application/json',
    if (ifNoneMatch != null && ifNoneMatch.isNotEmpty)
      'If-None-Match': ifNoneMatch,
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

  void _throwIfRateLimited(String bucket) {
    final until = _rateLimitUntil[bucket];
    if (until == null) return;
    final now = _clock.now().toUtc();
    if (now.isBefore(until)) {
      final remaining = until.difference(now);
      throw SourceException(
        SourceErrorKind.rateLimited,
        'BFF rate-limited; retry after ${remaining.inSeconds}s',
        remaining,
      );
    }
    _rateLimitUntil.remove(bucket);
  }

  Duration _recordRateLimit(String bucket, http.Response response) {
    final now = _clock.now().toUtc();
    final parsed = _parseRetryAfter(_header(response, 'retry-after'), now);
    final effective = parsed ?? defaultRetryAfter;
    if (effective > Duration.zero) {
      _rateLimitUntil[bucket] = now.add(effective);
    } else {
      _rateLimitUntil.remove(bucket);
    }
    return effective;
  }

  void _throwIfError(
    http.Response response, {
    required String bucket,
    bool isLoyaltyOrTransactions = false,
  }) {
    final status = response.statusCode;
    if (status >= 200 && status < 300) return;

    if (status == 429) {
      final retryAfter = _recordRateLimit(bucket, response);
      throw SourceException(
        SourceErrorKind.rateLimited,
        'BFF request failed with HTTP 429',
        retryAfter,
      );
    }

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
      _ => SourceErrorKind.unavailable,
    };
    throw SourceException(kind, 'BFF request failed with HTTP $status');
  }

  static String? _header(http.Response response, String name) {
    final direct = response.headers[name];
    if (direct != null) return direct;
    final lower = name.toLowerCase();
    for (final entry in response.headers.entries) {
      if (entry.key.toLowerCase() == lower) {
        return entry.value;
      }
    }
    return null;
  }

  static String? _extractEtag(http.Response response) {
    final raw = _header(response, 'etag')?.trim();
    return (raw == null || raw.isEmpty) ? null : raw;
  }

  static bool _hasNoStore(http.Response response) {
    final cc = _header(response, 'cache-control')?.toLowerCase();
    if (cc == null || cc.isEmpty) return false;
    return RegExp(r'(?:^|,)\s*no-store\s*(?:,|$)').hasMatch(cc);
  }

  static Duration _resolveTtl(
    http.Response response, {
    required Duration defaultTtl,
  }) {
    final cc = _header(response, 'cache-control');
    if (cc == null || cc.trim().isEmpty) return defaultTtl;
    final match = RegExp(
      r'(?:^|,)\s*max-age\s*=\s*(\d+)',
      caseSensitive: false,
    ).firstMatch(cc);
    if (match == null) return defaultTtl;
    final seconds = int.tryParse(match.group(1)!);
    if (seconds == null) return defaultTtl;
    return seconds <= 0 ? Duration.zero : Duration(seconds: seconds);
  }

  static Duration? _parseRetryAfter(String? raw, DateTime now) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;

    final seconds = int.tryParse(trimmed);
    if (seconds != null) {
      return seconds <= 0 ? Duration.zero : Duration(seconds: seconds);
    }

    final parsedDate = _parseImfFixDate(trimmed);
    if (parsedDate == null) return null;
    final diff = parsedDate.difference(now.toUtc());
    return diff.isNegative ? Duration.zero : diff;
  }

  static final _imfFixDatePattern = RegExp(
    r'^(?:Mon|Tue|Wed|Thu|Fri|Sat|Sun),\s+'
    r'(\d{1,2})\s+'
    r'(Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)\s+'
    r'(\d{4})\s+'
    r'(\d{2}):(\d{2}):(\d{2})\s+GMT$',
    caseSensitive: false,
  );

  static const _months = {
    'jan': 1,
    'feb': 2,
    'mar': 3,
    'apr': 4,
    'may': 5,
    'jun': 6,
    'jul': 7,
    'aug': 8,
    'sep': 9,
    'oct': 10,
    'nov': 11,
    'dec': 12,
  };

  static DateTime? _parseImfFixDate(String value) {
    final match = _imfFixDatePattern.firstMatch(value);
    if (match == null) return null;
    final day = int.tryParse(match.group(1)!);
    final month = _months[match.group(2)!.toLowerCase()];
    final year = int.tryParse(match.group(3)!);
    final hour = int.tryParse(match.group(4)!);
    final minute = int.tryParse(match.group(5)!);
    final second = int.tryParse(match.group(6)!);
    if (day == null ||
        month == null ||
        year == null ||
        hour == null ||
        minute == null ||
        second == null) {
      return null;
    }
    if (day < 1 || day > 31 || hour > 23 || minute > 59 || second > 59) {
      return null;
    }
    final dt = DateTime.utc(year, month, day, hour, minute, second);
    if (dt.year != year || dt.month != month || dt.day != day) {
      return null;
    }
    return dt;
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

final class _CachedValue<T> {
  const _CachedValue({required this.value, required this.expiresAt, this.etag});

  final T value;
  final DateTime expiresAt;
  final String? etag;
}
