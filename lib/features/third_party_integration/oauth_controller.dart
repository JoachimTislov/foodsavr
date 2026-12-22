import 'package:flutter/foundation.dart';
import 'package:foodsavr/features/third_party_integration/models/connection_model.dart';
import 'package:injectable/injectable.dart';
import 'package:logger/logger.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'interfaces/i_integration_bff_client.dart';
import 'interfaces/i_oauth_service.dart';
import 'interfaces/source_adapter.dart';
import 'oauth_util.dart';
import 'services/source_adapter_registry.dart';

/// The connection list's state. Sources are known by their adapter id.
@injectable
class OAuthController extends ChangeNotifier {
  OAuthController(
    this._oauthService,
    this._logger, {
    SourceAdapterRegistry? sources,
    IIntegrationBffClient? bffClient,
  }) : sources = sources ?? SourceAdapterRegistry.connectable(_oauthService),
       _bffClient = bffClient;

  final IOAuthService _oauthService;
  final Logger _logger;
  final IIntegrationBffClient? _bffClient;

  /// The registered sources; the list shows the offered ones in this order.
  final SourceAdapterRegistry sources;

  bool get isBffConfigured => _bffClient?.isConfigured ?? false;

  List<Connection> connections = [];

  /// The id of the source being connected or disconnected.
  String? activeSource;
  bool connectionFailed = false;

  WebViewController get webview => _oauthService.webViewController;

  /// Reads every source's connection for one account session. Read again
  /// when the account or its session changes during the read, a switch
  /// away and back included, so the list never mixes two sessions.
  Future<void> loadConnections() async {
    connectionFailed = false;
    while (true) {
      final account = _oauthService.signedInAccount;
      final session = _oauthService.signedInSession;
      final loaded = <Connection>[];
      for (final adapter in sources.adapters) {
        if (await adapter.connection() case final connection?) {
          loaded.add(connection);
        }
      }
      if (_oauthService.signedInAccount == account &&
          _oauthService.signedInSession == session) {
        connections = loaded;
        break;
      }
    }
    notifyListeners();
  }

  void cancelConnection() {
    final id = activeSource;
    if (id != null) sources.byId(id)?.cancelConnect();
  }

  /// The account a disconnect confirmation must capture before it opens.
  String? get signedInAccount => _oauthService.signedInAccount;

  /// Revokes and clears the grant of the source [id], then reloads the list.
  ///
  /// [account] is who confirmed. Passing it keeps a switch during the
  /// dialog from disconnecting the account that is signed in afterwards.
  Future<void> disconnect(String id, {String? account}) async {
    if (activeSource != null) return;

    activeSource = id;
    notifyListeners();
    try {
      await _adapter(id).disconnect(account: account);
    } catch (error, stack) {
      _logger.e(
        'Failed to disconnect grocery provider',
        error: error,
        stackTrace: stack,
      );
    } finally {
      activeSource = null;
      await loadConnections();
    }
  }

  /// Connects the source [id]; an unknown id fails the connection.
  Future<void> connect(String id) async {
    if (activeSource != null) return;

    activeSource = id;
    connectionFailed = false;
    notifyListeners();

    try {
      await _adapter(id).connect();
      await loadConnections();
    } on OAuthAuthorizationCancelled {
      return;
    } catch (_) {
      connectionFailed = true;
      _logger.e('Failed to connect grocery provider');
    } finally {
      activeSource = null;
      notifyListeners();
    }
  }

  SourceAdapter _adapter(String id) =>
      sources.byId(id) ?? (throw StateError('No source adapter for $id'));
}
