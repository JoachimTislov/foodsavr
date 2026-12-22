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

/// High-level lifecycle state of a store integration connection.
enum ConnectionLifecycleState {
  connectedLocal,
  connectedServer,
  needsReconnect,
  disconnected,
  unavailable,
}

/// Where a store connection's credentials are held.
enum CredentialCustody { none, localDevice, serverBff }

/// One source's state in the connection list.
class Connection {
  /// The id of the source adapter it belongs to.
  final String sourceId;
  final String? accessToken;
  final String? refreshToken;
  final String? idToken;
  final DateTime? accessTokenExpiration;
  final ConnectionIssue? issue;
  final CredentialCustody? _custody;
  final bool? isWebOverride;
  final DateTime? lastSyncedAt;
  final String? bffStatusMessage;
  final bool hasBffStatus;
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
    CredentialCustody? custody,
    this.isWebOverride,
    this.lastSyncedAt,
    this.bffStatusMessage,
    this.hasBffStatus = false,
    bool? connected,
  }) : _custody = custody,
       _connected = connected;

  CredentialCustody get custody =>
      _custody ??
      (isConnected ? CredentialCustody.localDevice : CredentialCustody.none);

  bool get _isWeb => isWebOverride ?? kIsWeb;

  bool get _hasServerStatus =>
      hasBffStatus ||
      custody == CredentialCustody.serverBff ||
      lastSyncedAt != null ||
      bffStatusMessage != null;

  bool get isAvailable => !_isWeb || _hasServerStatus;

  ConnectionLifecycleState get lifecycleState {
    if (issue == ConnectionIssue.reconnectRequired) {
      return ConnectionLifecycleState.needsReconnect;
    }
    if (issue == ConnectionIssue.temporarilyUnavailable) {
      return ConnectionLifecycleState.unavailable;
    }
    if (isConnected) {
      return custody == CredentialCustody.serverBff
          ? ConnectionLifecycleState.connectedServer
          : ConnectionLifecycleState.connectedLocal;
    }
    return ConnectionLifecycleState.disconnected;
  }

  Status get status {
    if (_isWeb && !_hasServerStatus) return Status.mobile_only;
    if (issue == ConnectionIssue.reconnectRequired) {
      return Status.reconnect_required;
    }
    if (issue == ConnectionIssue.temporarilyUnavailable) {
      return Status.unavailable;
    }
    if (isConnected) {
      return Status.connected;
    }
    return Status.not_configured;
  }

  bool get isConnected =>
      _connected ?? (accessToken != null && refreshToken != null);
}
