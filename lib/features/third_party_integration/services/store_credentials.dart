import 'dart:async';
import 'dart:convert';

import 'package:foodsavr/features/third_party_integration/models/provider_model.dart';
import 'package:foodsavr/features/third_party_integration/oauth_util.dart';
import 'package:foodsavr/services/secure_storage_service.dart';
import 'package:http/http.dart' as http;
import 'package:injectable/injectable.dart';
import 'package:logger/logger.dart';

/// The store rejected the grant (consent revoked or refresh token expired);
/// the user has to reconnect.
class StoreReconnectRequired implements Exception {
  const StoreReconnectRequired();
}

/// The store could not be reached or answered unexpectedly; the connection
/// is kept and the request can be retried later.
class StoreTemporarilyUnavailable implements Exception {
  const StoreTemporarilyUnavailable();
}

/// The FoodSavr account an operation started for is no longer signed in;
/// the operation's result is discarded and nothing more is stored.
class StoreAccountChanged implements Exception {
  const StoreAccountChanged();
}

/// Owns the store token lifecycle for the signed-in account: saving,
/// single-flight refresh, and revocation.
///
/// Every operation binds to the account signed in when it starts and stops
/// with [StoreAccountChanged] as soon as another account is signed in, so
/// one account's tokens are never stored under, or cleared from, another.
/// Commits (saving a grant, storing a refreshed token, marking a grant
/// rejected) and disconnects for one account and store run one at a time;
/// a disconnect or a new grant supersedes every commit that started before
/// it, so an in-flight refresh cannot restore a disconnected store.
@lazySingleton
class StoreCredentials {
  StoreCredentials(this._storage, this._client, this._logger);

  /// Access tokens expiring within this margin are refreshed before use.
  static const refreshMargin = Duration(minutes: 1);
  static const _timeout = Duration(seconds: 30);
  static const revokedReason = 'revoked';

  final SecureStorage _storage;
  final http.Client _client;
  final Logger _logger;
  final Map<(String, Provider, int), Future<(String, int)>> _refreshing = {};
  final Map<(String, Provider), Future<void>> _locks = {};
  final Map<(String, Provider), int> _generations = {};
  final Map<(String, Provider), int> _revisions = {};
  final Map<(String, Provider), int> _disconnecting = {};

  /// The signed-in FoodSavr account, to bind a multi-step operation to.
  String? get account => _storage.accountId;

  /// See [SecureStorage.accountGeneration].
  int get accountGeneration => _storage.accountGeneration;

  /// A usable access token for [provider], refreshed first when it expires
  /// within [refreshMargin]; null when the store is not connected.
  ///
  /// Throws [StoreReconnectRequired] or [StoreTemporarilyUnavailable] when a
  /// needed refresh fails, and [StoreAccountChanged] when the account
  /// changes meanwhile.
  Future<String?> accessToken(Provider provider) async {
    final owner = _storage.accountId;
    if (owner == null) return null;
    if (_isDisconnecting(owner, provider)) return null;
    // Captured before the expiry read. Revoke can finish while that read
    // waits, and the value it already observed must not refresh, or mark,
    // the disconnected store.
    final generation = _generation(owner, provider);
    final access = await _read(owner, provider, Key.access_token);
    if (access == null) return null;
    final expiresSoon = await _expiresSoon(owner, provider);
    // Revoke can finish while the expiry read waits; the old token must not
    // be returned for a disconnected store.
    if (_generation(owner, provider) != generation ||
        _isDisconnecting(owner, provider)) {
      throw const StoreTemporarilyUnavailable();
    }
    if (!expiresSoon) return access;
    return refresh(provider, rejected: access);
  }

  /// Sends [request] with a usable access token for [provider]; null when
  /// the store is not connected.
  ///
  /// On HTTP 401 the token is refreshed once and the request is resent. A
  /// second 401 means the store rejects the grant: the connection is marked
  /// for reconnect and [StoreReconnectRequired] is thrown.
  Future<http.Response?> send(
    Provider provider,
    Future<http.Response> Function(String accessToken) request,
  ) async {
    final owner = _storage.accountId;
    if (owner == null) return null;
    // Captured before the token read. Revoke supersedes the grant while
    // that read waits, and a later 401 must not mark the disconnected store.
    final generation = _generation(owner, provider);
    // Captured so a response from an earlier FoodSavr session, after a
    // sign-out and sign-in as the same account, is never used.
    final session = _storage.accountGeneration;
    final token = await accessToken(provider);
    if (token == null) return null;
    _ensureGrant(owner, provider, generation, session);
    final response = await request(token);
    _ensureSession(owner, session);
    if (response.statusCode != 401) return response;
    // Revoke or a new grant supersedes this request. Refreshing it would
    // mark the replacement, or a store the user just disconnected, for
    // reconnect.
    _ensureGrant(owner, provider, generation, session);

    final (refreshed, revision) = await _refreshFlight(owner, provider, token);
    // Revoke may start while the refresh commits; do not send its token.
    _ensureGrant(owner, provider, generation, session);
    final retried = await request(refreshed);
    _ensureSession(owner, session);
    if (retried.statusCode != 401) return retried;
    _logger.w('Store rejected the refreshed token: ${provider.name}');
    await _rejectGrant(
      owner,
      provider,
      refreshed,
      generation,
      revision,
      session,
    );
    throw const StoreReconnectRequired();
  }

  /// Marks [rejected] as a rejected grant, unless a newer grant replaced it
  /// meanwhile. [generation] is the grant that started the retry: a
  /// replacement can reuse the access-token string, and the generation read
  /// after the retry would then clear that replacement. [revision] is the
  /// refresh that supplied [rejected]: a newer refresh can store the same
  /// access-token string with a rotated refresh token, and must be kept.
  /// [session] is the FoodSavr session that sent the request.
  Future<void> _rejectGrant(
    String owner,
    Provider provider,
    String rejected,
    int generation,
    int revision,
    int session,
  ) {
    return _locked(owner, provider, () async {
      _ensureGrant(owner, provider, generation, session);
      if (_revision(owner, provider) != revision) {
        throw const StoreTemporarilyUnavailable();
      }
      if (await _read(owner, provider, Key.access_token) != rejected) {
        throw const StoreTemporarilyUnavailable();
      }
      _ensureSession(owner, session);
      if (_revision(owner, provider) != revision) {
        throw const StoreTemporarilyUnavailable();
      }
      // A save started during the read advances the generation and queues
      // its commit behind this lock. Marking reconnect now would discard it.
      _ensureCurrent(owner, provider, generation);
      await _markReconnect(owner, provider);
    });
  }

  /// Refreshes the access token after [rejected] failed (expired or HTTP 401).
  ///
  /// Concurrent callers for the same account and store share one request.
  /// When another caller already replaced [rejected], the stored token is
  /// returned without a new request.
  Future<String> refresh(Provider provider, {required String rejected}) {
    final owner = _storage.accountId;
    if (owner == null) return Future.error(const StoreAccountChanged());
    return _refreshFlight(
      owner,
      provider,
      rejected,
    ).then((result) => result.$1);
  }

  /// The refreshed token and the revision that stored it.
  Future<(String, int)> _refreshFlight(
    String owner,
    Provider provider,
    String rejected,
  ) {
    final flight = (owner, provider, _generation(owner, provider));
    return _refreshing[flight] ??= _refresh(owner, provider, rejected)
        .whenComplete(
          // A block body: returning the removed future would await itself.
          () {
            _refreshing.remove(flight);
          },
        );
  }

  Future<bool> _expiresSoon(String owner, Provider provider) async {
    final raw = await _read(owner, provider, Key.expires_at);
    final expiresAt = DateTime.tryParse(raw ?? '');
    if (expiresAt == null) return false;
    return !expiresAt.isAfter(DateTime.now().toUtc().add(refreshMargin));
  }

  Future<(String, int)> _refresh(
    String owner,
    Provider provider,
    String rejected,
  ) async {
    final generation = _generation(owner, provider);
    final session = _storage.accountGeneration;
    final revision = _revision(owner, provider);
    final current = await _read(owner, provider, Key.access_token);
    if (current != null &&
        current != rejected &&
        !await _expiresSoon(owner, provider)) {
      return (current, revision);
    }
    final refreshToken = await _read(owner, provider, Key.refresh_token);
    if (refreshToken == null) {
      await _locked(owner, provider, () async {
        _ensureCurrent(owner, provider, generation);
        await _markReconnect(owner, provider);
      });
      throw const StoreReconnectRequired();
    }

    final util = OAuthUtil(provider);
    final http.Response response;
    try {
      response = await _client
          .post(
            Uri.parse(util.env('TOKEN_URL')),
            body: {
              ...util.baseParams,
              'grant_type': 'refresh_token',
              'refresh_token': refreshToken,
            },
          )
          .timeout(_timeout);
    } on Exception catch (error) {
      _logger.w(
        'Store token refresh unreachable: ${provider.name}',
        error: error,
      );
      throw const StoreTemporarilyUnavailable();
    }

    final data = _decode(response.body);
    return _locked(owner, provider, () async {
      // Discard the result if the account changed, or the store was
      // disconnected or reconnected, while the request was in flight.
      _ensureCurrent(owner, provider, generation);
      if (await _read(owner, provider, Key.refresh_token) != refreshToken) {
        throw const StoreReconnectRequired();
      }

      if (response.statusCode == 400 || response.statusCode == 401) {
        if (data?['error'] == 'invalid_grant') {
          _logger.w('Store refresh token rejected: ${provider.name}');
          _ensureCurrent(owner, provider, generation);
          await _markReconnect(owner, provider);
          throw const StoreReconnectRequired();
        }
        // Not a rejected grant (for example invalid_client or
        // invalid_request): keep the connection and retry later.
        _logger.w(
          'Store token refresh refused: ${provider.name} '
          '${response.statusCode} ${data?['error']}',
        );
        throw const StoreTemporarilyUnavailable();
      }
      final access = data?['access_token'];
      if (response.statusCode != 200 || access is! String || access.isEmpty) {
        _logger.w(
          'Store token refresh failed: ${provider.name} ${response.statusCode}',
        );
        throw const StoreTemporarilyUnavailable();
      }
      final rotated = data?['refresh_token'];
      final idToken = data?['id_token'];
      await _commit(
        owner,
        provider,
        generation,
        session,
        accessToken: access,
        refreshToken: rotated is String && rotated.isNotEmpty
            ? rotated
            : refreshToken,
        idToken: idToken is String
            ? idToken
            : await _read(owner, provider, Key.id_token),
        accessTokenExpiration: expiration(data?['expires_in']),
      );
      return (access, _bumpRevision(owner, provider));
    });
  }

  Map<String, dynamic>? _decode(String body) {
    try {
      final data = jsonDecode(body);
      return data is Map<String, dynamic> ? data : null;
    } on FormatException {
      return null;
    }
  }

  /// The expiry for an `expires_in` value in seconds, or null when absent.
  ///
  /// Throws [FormatException] for a negative or non-numeric value.
  static DateTime? expiration(Object? expiresIn) {
    if (expiresIn == null) return null;
    final seconds = int.tryParse(expiresIn.toString());
    if (seconds == null || seconds < 0) {
      throw const FormatException('Invalid expires_in');
    }
    return DateTime.now().toUtc().add(Duration(seconds: seconds));
  }

  /// Saves a new grant for [account] (default: the signed-in account),
  /// superseding any refresh still in flight for the store.
  ///
  /// Throws [StoreAccountChanged], storing nothing more, when [account] is
  /// not or no longer the signed-in account, and [StoreReconnectRequired]
  /// when a disconnect starts before the save finished.
  Future<void> save(
    Provider provider, {
    String? account,
    int? sessionGeneration,
    required String accessToken,
    required String refreshToken,
    String? idToken,
    DateTime? accessTokenExpiration,
  }) {
    final owner = account ?? _storage.accountId;
    final session = sessionGeneration ?? _storage.accountGeneration;
    if (owner == null ||
        _storage.accountId != owner ||
        _storage.accountGeneration != session) {
      return Future.error(const StoreAccountChanged());
    }
    final generation = _supersede(owner, provider);
    return _locked(
      owner,
      provider,
      () => _commit(
        owner,
        provider,
        generation,
        session,
        accessToken: accessToken,
        refreshToken: refreshToken,
        idToken: idToken,
        accessTokenExpiration: accessTokenExpiration,
      ),
    );
  }

  /// Writes a grant field by field, checking before each write that the
  /// operation is still current. The refresh token is written first so a
  /// rotated one is kept even if the commit stops part way.
  Future<void> _commit(
    String owner,
    Provider provider,
    int generation,
    int session, {
    required String accessToken,
    required String refreshToken,
    String? idToken,
    DateTime? accessTokenExpiration,
  }) async {
    for (final (key, value) in [
      (Key.refresh_token, refreshToken),
      (Key.id_token, idToken),
      (Key.reconnect_reason, null),
      (Key.access_token, accessToken),
      (Key.expires_at, accessTokenExpiration?.toIso8601String()),
    ]) {
      _ensureCurrent(owner, provider, generation);
      if (_storage.accountGeneration != session) {
        throw const StoreAccountChanged();
      }
      await _write(owner, provider, key, value, session: session);
    }
  }

  Future<bool> reconnectRequired(Provider provider) async =>
      await _storage.read(provider, Key.reconnect_reason) != null;

  /// Clears [provider]'s credentials and records the rejected grant. Runs
  /// inside the commit lock.
  Future<void> _markReconnect(String owner, Provider provider) async {
    final session = _storage.accountGeneration;
    _supersede(owner, provider);
    _ensureOwner(owner);
    await _storage.clear(provider, account: owner);
    await _write(
      owner,
      provider,
      Key.reconnect_reason,
      revokedReason,
      session: session,
    );
  }

  /// Revokes the grant at the store when it publishes a revocation endpoint
  /// (`<PROVIDER>_REVOCATION_URL`, RFC 7009), then clears the credentials of
  /// the account that asked. Revocation is best effort; those credentials
  /// are always cleared. [account] is who opened the confirmation. When that
  /// account is no longer signed in, this returns without revoking, so a
  /// switch during the dialog cannot disconnect whoever is signed in now.
  /// A switch after revocation starts clears only the account that started it.
  Future<void> revoke(Provider provider, {String? account}) {
    final owner = account ?? _storage.accountId;
    // [account] is who opened the confirmation. A switch while that dialog
    // was open must not revoke or clear the account that is signed in now.
    if (owner == null || _storage.accountId != owner) return Future.value();
    _supersede(owner, provider);
    final lock = (owner, provider);
    // Token reads see no connection from now on, so no request starts with
    // credentials that are being disconnected.
    _disconnecting[lock] = (_disconnecting[lock] ?? 0) + 1;
    return _locked(owner, provider, () async {
      try {
        final refreshToken = await _read(owner, provider, Key.refresh_token);
        final (token, hint) = refreshToken != null
            ? (refreshToken, 'refresh_token')
            : (await _read(owner, provider, Key.access_token), 'access_token');
        final util = OAuthUtil(provider);
        final endpoint = util.maybeEnv('REVOCATION_URL');
        if (token != null && endpoint != null && endpoint.isNotEmpty) {
          final response = await _client
              .post(
                Uri.parse(endpoint),
                body: {
                  'client_id': util.env('CLIENT_ID'),
                  'token': token,
                  'token_type_hint': hint,
                },
              )
              .timeout(_timeout);
          if (response.statusCode != 200) {
            _logger.w(
              'Store revocation failed: '
              '${provider.name} ${response.statusCode}',
            );
          }
        }
      } catch (error) {
        _logger.w('Store revocation failed: ${provider.name}', error: error);
      } finally {
        await _storage.clear(provider, account: owner);
      }
    }).whenComplete(() {
      final pending = (_disconnecting[lock] ?? 1) - 1;
      if (pending > 0) {
        _disconnecting[lock] = pending;
      } else {
        _disconnecting.remove(lock);
      }
    });
  }

  /// Clears locally stored credentials for [provider] and [account] without
  /// revoking the grant at the store's OAuth revocation endpoint.
  ///
  /// Used after handing tokens off to the BFF so the handed-off refresh token
  /// stays valid on the server while no longer stored on this device.
  Future<void> clearLocalGrant(Provider provider, {String? account}) {
    final owner = account ?? _storage.accountId;
    if (owner == null || _storage.accountId != owner) return Future.value();
    _supersede(owner, provider);
    final lock = (owner, provider);
    _disconnecting[lock] = (_disconnecting[lock] ?? 0) + 1;
    return _locked(owner, provider, () async {
      await _storage.clear(provider, account: owner);
    }).whenComplete(() {
      final pending = (_disconnecting[lock] ?? 1) - 1;
      if (pending > 0) {
        _disconnecting[lock] = pending;
      } else {
        _disconnecting.remove(lock);
      }
    });
  }

  int _generation(String owner, Provider provider) =>
      _generations[(owner, provider)] ?? 0;

  /// Starts a new generation, so every commit that started earlier stops.
  int _supersede(String owner, Provider provider) =>
      _generations[(owner, provider)] = _generation(owner, provider) + 1;

  int _revision(String owner, Provider provider) =>
      _revisions[(owner, provider)] ?? 0;

  /// Records a successful refresh, even one that reuses the token string.
  int _bumpRevision(String owner, Provider provider) =>
      _revisions[(owner, provider)] = _revision(owner, provider) + 1;

  bool _isDisconnecting(String owner, Provider provider) =>
      _disconnecting.containsKey((owner, provider));

  void _ensureSession(String owner, int session) {
    _ensureOwner(owner);
    if (_storage.accountGeneration != session) {
      throw const StoreAccountChanged();
    }
  }

  /// The grant [generation] for [session] is still the current one.
  void _ensureGrant(
    String owner,
    Provider provider,
    int generation,
    int session,
  ) {
    _ensureSession(owner, session);
    if (_generation(owner, provider) != generation ||
        _isDisconnecting(owner, provider)) {
      throw const StoreTemporarilyUnavailable();
    }
  }

  void _ensureOwner(String owner) {
    if (_storage.accountId != owner) throw const StoreAccountChanged();
  }

  void _ensureCurrent(String owner, Provider provider, int generation) {
    _ensureOwner(owner);
    if (_generation(owner, provider) != generation) {
      throw const StoreReconnectRequired();
    }
  }

  /// Reads [key] for [owner]; the account is checked on both sides of the
  /// read so a value read after a switch is never used.
  Future<String?> _read(String owner, Provider provider, Key key) async {
    _ensureOwner(owner);
    final value = await _storage.read(provider, key, account: owner);
    _ensureOwner(owner);
    return value;
  }

  /// Writes [key] for [owner], checked on both sides like [_read].
  ///
  /// [SecureStorage.write] waits for account cleanup before it stores the
  /// value. The key is [owner]'s, and [session] is that account's session
  /// when the commit started. A switch, including a sign-out and sign-in as
  /// the same account, stores nothing.
  Future<void> _write(
    String owner,
    Provider provider,
    Key key,
    String? value, {
    required int session,
  }) async {
    _ensureOwner(owner);
    if (_storage.accountGeneration != session) {
      throw const StoreAccountChanged();
    }
    try {
      await _storage.write(
        provider,
        key,
        value,
        account: owner,
        generation: session,
      );
    } on AccountSessionChanged {
      throw const StoreAccountChanged();
    }
    _ensureSession(owner, session);
  }

  /// Runs [action] after every earlier locked action for [owner]'s
  /// [provider] has finished.
  Future<T> _locked<T>(
    String owner,
    Provider provider,
    Future<T> Function() action,
  ) {
    final lock = (owner, provider);
    final result = (_locks[lock] ?? Future<void>.value()).then((_) => action());
    final Future<void> done = result.then<void>((_) {}, onError: (_) {});
    _locks[lock] = done;
    unawaited(
      done.then((_) {
        if (identical(_locks[lock], done)) _locks.remove(lock);
      }),
    );
    return result;
  }
}
