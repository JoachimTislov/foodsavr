import 'package:flutter/foundation.dart';

enum Status {
  mobile_only,
  not_configured,
  connected,
  authorizing,

  /// The store rejected the grant; the user has to reconnect.
  reconnect_required,

  /// Connected, but the store could not be reached to renew access.
  unavailable,
}

/// Why a connection cannot be used right now.
enum ConnectionIssue { reconnectRequired, temporarilyUnavailable }

/// One source's state in the connection list.
class Connection {
  /// The id of the source adapter it belongs to.
  final String sourceId;
  final String? accessToken;
  final String? refreshToken;
  final String? idToken;
  final DateTime? accessTokenExpiration;
  final ConnectionIssue? issue;
  final bool? _connected;

  /// An OAuth source is connected when it holds both tokens; any other
  /// source states [connected].
  const Connection({
    required this.sourceId,
    this.accessToken,
    this.refreshToken,
    this.idToken,
    this.accessTokenExpiration,
    this.issue,
    bool? connected,
  }) : _connected = connected;

  bool get isAvailable => !kIsWeb;

  Status get status {
    if (kIsWeb) return Status.mobile_only;
    if (issue == ConnectionIssue.reconnectRequired) {
      return Status.reconnect_required;
    }
    if (isConnected) {
      return issue == ConnectionIssue.temporarilyUnavailable
          ? Status.unavailable
          : Status.connected;
    }
    return Status.not_configured;
  }

  bool get isConnected =>
      _connected ?? (accessToken != null && refreshToken != null);
}
