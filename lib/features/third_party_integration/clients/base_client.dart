import 'dart:async';
import 'dart:convert';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/source_adapter.dart';
import 'package:foodsavr/features/third_party_integration/models/provider_model.dart';
import 'package:foodsavr/features/third_party_integration/services/store_credentials.dart';
import 'package:http/http.dart' as http;
import 'package:http/retry.dart';
import 'package:logger/logger.dart';

base class Client {
  final Logger logger;
  final StoreCredentials credentials;
  final http.Client client;
  final String baseUrl;
  final Provider provider;
  final Map<String, String> requestHeaders;

  Client(
    this.logger,
    this.credentials,
    http.Client client, {
    required this.provider,
    this.requestHeaders = const {},
  }) : client = RetryClient(client),
       baseUrl = dotenv.get('${provider.name.toUpperCase()}_API_URL');

  void dispose() {
    client.close();
  }

  Future<http.Response> _get(Uri uri, String accessToken) => client.get(
    uri,
    headers: {...requestHeaders, 'Authorization': accessToken},
  );

  /// env is the key for value - endpoint
  ///
  /// Refreshes the access token once on HTTP 401 and retries. Throws
  /// [SourceException]: `notConnected` without a grant, `unauthorized` when
  /// the store still rejects it or rejected it earlier, `rateLimited` on
  /// 429, `unavailable` on other failures, and `schemaChanged` when the body
  /// is not JSON. Throws [StoreAccountChanged] when the FoodSavr account
  /// changes meanwhile, so the caller discards the whole result.
  Future<dynamic> fetch(String env, [String suffix = '']) async {
    final endpoint = dotenv.get(env);
    final uri = Uri.parse('$baseUrl$endpoint$suffix');
    final http.Response? response;
    try {
      // send records the reconnect reason before a second 401 throws.
      // Refreshing here left the connection looking usable after the import
      // failed.
      response = await credentials.send(provider, (token) => _get(uri, token));
    } on StoreReconnectRequired {
      throw const SourceException(SourceErrorKind.unauthorized);
    } on StoreTemporarilyUnavailable {
      throw const SourceException(SourceErrorKind.unavailable);
    } on http.ClientException catch (error) {
      throw SourceException(SourceErrorKind.unavailable, '$error');
    } on TimeoutException catch (error) {
      throw SourceException(SourceErrorKind.unavailable, '$error');
    }
    if (response == null) {
      // A rejected grant is cleared, so it reads as missing; the user still
      // has to reconnect rather than connect.
      throw SourceException(
        await credentials.reconnectRequired(provider)
            ? SourceErrorKind.unauthorized
            : SourceErrorKind.notConnected,
      );
    }
    final status = response.statusCode;
    final kind = switch (status) {
      >= 200 && < 300 => null,
      // send turns a persistent 401 into StoreReconnectRequired; a 401 here
      // is not one the grant can fix by itself either.
      401 => SourceErrorKind.unauthorized,
      429 => SourceErrorKind.rateLimited,
      _ => SourceErrorKind.unavailable,
    };
    if (kind != null) {
      throw SourceException(kind, '${provider.name} $endpoint: $status');
    }
    try {
      return jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException catch (error) {
      throw SourceException(SourceErrorKind.schemaChanged, '$error');
    }
  }
}
