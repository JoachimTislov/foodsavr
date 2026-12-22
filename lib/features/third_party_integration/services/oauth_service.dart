import 'dart:async';
import 'dart:convert';

import 'package:foodsavr/features/third_party_integration/interfaces/i_oauth_service.dart';
import 'package:foodsavr/features/third_party_integration/models/connection_model.dart';
import 'package:foodsavr/features/third_party_integration/models/provider_model.dart';
import 'package:foodsavr/features/third_party_integration/oauth_util.dart';
import 'package:foodsavr/features/third_party_integration/services/store_credentials.dart';
import 'package:foodsavr/services/secure_storage_service.dart';
import 'package:http/http.dart';
import 'package:injectable/injectable.dart';
import 'package:logger/logger.dart';
import 'package:webview_flutter/webview_flutter.dart';

@LazySingleton(as: IOAuthService)
class OAuthService implements IOAuthService {
  final Logger _logger;
  final SecureStorage _secureStorage;
  ({
    Provider provider,
    OAuthUtil util,
    String account,
    int generation,
    Completer<void> result,
  })?
  _attempt;
  bool _exchanging = false;

  @override
  late final WebViewController webViewController =
      WebViewController.fromPlatformCreationParams(
          const PlatformWebViewControllerCreationParams(),
        )
        ..setJavaScriptMode(JavaScriptMode.unrestricted)
        ..setNavigationDelegate(
          NavigationDelegate(
            onWebResourceError: (error) {
              final result = _attempt?.result;
              if (error.isForMainFrame == true &&
                  !_exchanging &&
                  result != null &&
                  !result.isCompleted) {
                result.completeError(const OAuthAuthorizationException());
              }
            },
            onNavigationRequest: (request) async {
              final attempt = _attempt;
              final uri = Uri.tryParse(request.url);
              if (attempt == null) return NavigationDecision.prevent;
              if (uri == null || !attempt.util.matchesRedirect(uri)) {
                return NavigationDecision.navigate;
              }
              if (!request.isMainFrame ||
                  _exchanging ||
                  attempt.result.isCompleted) {
                return NavigationDecision.prevent;
              }

              _exchanging = true;
              try {
                final code = attempt.util.authorizationCode(uri);
                await _fetchToken(
                  attempt.provider,
                  attempt.util,
                  code,
                  attempt.account,
                  attempt.generation,
                );
                attempt.result.complete();
              } catch (_) {
                attempt.result.completeError(
                  const OAuthAuthorizationException(),
                );
              }
              return NavigationDecision.prevent;
            },
          ),
        );

  OAuthService(
    this._logger,
    this._secureStorage, {
    StoreCredentials? credentials,
  }) : _injectedCredentials = credentials;

  final StoreCredentials? _injectedCredentials;
  late final StoreCredentials _credentials =
      _injectedCredentials ??
      StoreCredentials(_secureStorage, Client(), _logger);

  /// Exchanges [code] and saves the grant for [account], the FoodSavr
  /// account that started the authorization.
  ///
  /// Throws [StoreAccountChanged] when that account is no longer signed in.
  Future<void> _fetchToken(
    Provider provider,
    OAuthUtil util,
    String code,
    String account,
    int generation,
  ) async {
    if (_credentials.account != account ||
        _credentials.accountGeneration != generation) {
      throw const StoreAccountChanged();
    }
    final response = await post(
      Uri.parse(util.env('TOKEN_URL')),
      body: util.tokenBody(code),
    );

    if (response.statusCode != 200) {
      throw const OAuthAuthorizationException();
    }

    final data = jsonDecode(response.body) as Map<String, dynamic>;
    final accessToken = data['access_token'];
    final refreshToken = data['refresh_token'];
    final idToken = data['id_token'];
    if (accessToken is! String ||
        accessToken.isEmpty ||
        refreshToken is! String ||
        refreshToken.isEmpty) {
      throw const OAuthAuthorizationException();
    }

    final DateTime? expiration;
    try {
      expiration = StoreCredentials.expiration(data['expires_in']);
    } on FormatException {
      throw const OAuthAuthorizationException();
    }
    await _credentials.save(
      provider,
      account: account,
      sessionGeneration: generation,
      accessToken: accessToken,
      refreshToken: refreshToken,
      idToken: idToken is String ? idToken : null,
      accessTokenExpiration: expiration,
    );
  }

  @override
  Future<void> authorize(Provider provider) async {
    if (_attempt != null) throw const OAuthAuthorizationException();
    final account = _credentials.account;
    if (account == null) throw const OAuthAuthorizationException();
    final generation = _credentials.accountGeneration;

    final util = OAuthUtil(provider);
    final uri = util.authUri();
    final result = Completer<void>();
    _attempt = (
      provider: provider,
      util: util,
      account: account,
      generation: generation,
      result: result,
    );

    try {
      unawaited(
        webViewController.loadRequest(uri).catchError((Object _) {
          if (!result.isCompleted && !_exchanging) {
            result.completeError(const OAuthAuthorizationException());
          }
        }),
      );
      await result.future;
    } finally {
      _attempt = null;
      _exchanging = false;
    }
  }

  @override
  void cancelAuthorization(Provider provider) {
    final attempt = _attempt;
    if (attempt != null &&
        attempt.provider == provider &&
        !_exchanging &&
        !attempt.result.isCompleted) {
      attempt.result.completeError(const OAuthAuthorizationCancelled());
    }
  }

  /// [provider]'s connection for one account. Read again when the account
  /// changes during the read, so it never mixes two accounts.
  @override
  Future<Connection?> getConnection(Provider provider) async {
    if (WebViewPlatform.instance == null || !provider.isSupported()) {
      return null;
    }
    while (true) {
      final generation = _credentials.accountGeneration;
      final account = _credentials.account;
      final connection = await _connection(provider);
      // Generation moves when the auth event arrives, including a switch
      // away and back. currentUser can move before that event.
      if (_credentials.accountGeneration == generation &&
          _credentials.account == account) {
        return connection;
      }
    }
  }

  Future<Connection> _connection(Provider provider) async {
    final issue = await _issue(provider);
    return Connection(
      sourceId: provider.name,
      accessToken: await _secureStorage.read(provider, Key.access_token),
      refreshToken: await _secureStorage.read(provider, Key.refresh_token),
      idToken: await _secureStorage.read(provider, Key.id_token),
      accessTokenExpiration: await expiresAt(provider),
      issue: issue,
    );
  }

  /// Renews an expiring token so the list reflects whether the connection
  /// still works.
  Future<ConnectionIssue?> _issue(Provider provider) async {
    try {
      await _credentials.accessToken(provider);
    } on StoreAccountChanged {
      // getConnection reads it again for the new account.
      return null;
    } on StoreReconnectRequired {
      return ConnectionIssue.reconnectRequired;
    } on StoreTemporarilyUnavailable {
      return ConnectionIssue.temporarilyUnavailable;
    } catch (error, stack) {
      _logger.w(
        'Could not renew store access: ${provider.name}',
        error: error,
        stackTrace: stack,
      );
      return ConnectionIssue.temporarilyUnavailable;
    }
    return await _credentials.reconnectRequired(provider)
        ? ConnectionIssue.reconnectRequired
        : null;
  }

  @override
  String? get signedInAccount => _credentials.account;

  @override
  Object? get signedInSession =>
      (_credentials.account, _credentials.accountGeneration);

  @override
  Future<void> disconnect(Provider provider, {String? account}) =>
      _credentials.revoke(provider, account: account);

  @override
  Future<void> clearLocalGrant(Provider provider, {String? account}) =>
      _credentials.clearLocalGrant(provider, account: account);

  Future<DateTime?> expiresAt(Provider provider) async {
    final expiresAt = await _secureStorage.read(provider, Key.expires_at);
    return expiresAt == null ? null : DateTime.tryParse(expiresAt);
  }

  Future<void> saveUserProfile(
    Provider provider,
    Map<String, dynamic> profile,
  ) async {
    await _secureStorage.write(provider, Key.user_profile, jsonEncode(profile));
  }

  @override
  Future<Map<String, dynamic>?> fetchUserProfile(Provider provider) async {
    final rawProfile = await _secureStorage.read(provider, Key.user_profile);
    if (rawProfile == null || rawProfile.isEmpty) {
      return null;
    }
    return jsonDecode(rawProfile) as Map<String, dynamic>;
  }
}
