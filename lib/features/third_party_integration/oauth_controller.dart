import 'package:flutter/foundation.dart';
import 'package:foodsavr/features/third_party_integration/models/connection_model.dart';
import 'package:foodsavr/features/third_party_integration/models/provider_model.dart';
import 'package:injectable/injectable.dart';
import 'package:logger/logger.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'interfaces/i_oauth_service.dart';
import 'interfaces/source_adapter.dart';
import 'oauth_util.dart';
import 'services/source_adapter_registry.dart';

@injectable
class OAuthController extends ChangeNotifier {
  OAuthController(
    this._oauthService,
    this._logger, {
    SourceAdapterRegistry? sources,
  }) : sources = sources ?? SourceAdapterRegistry.connectable(_oauthService);

  final IOAuthService _oauthService;
  final Logger _logger;

  /// The registered sources; the list shows the connected ones in this
  /// order.
  final SourceAdapterRegistry sources;

  List<Connection> connections = [];
  Provider? activeProvider;
  bool connectionFailed = false;

  WebViewController get webview => _oauthService.webViewController;

  Future<void> loadConnections() async {
    connectionFailed = false;
    final byProvider = {
      for (final connection in await _oauthService.getConnections())
        connection.provider: connection,
    };
    connections = [
      for (final adapter in sources.adapters) ?byProvider[adapter.provider],
    ];
    notifyListeners();
  }

  void cancelConnection() {
    final provider = activeProvider;
    if (provider != null) _oauthService.cancelAuthorization(provider);
  }

  /// The account a disconnect confirmation must capture before it opens.
  String? get signedInAccount => _oauthService.signedInAccount;

  /// Revokes and clears [provider]'s tokens, then reloads the list.
  ///
  /// [account] is who confirmed. Passing it keeps a switch during the
  /// dialog from disconnecting the account that is signed in afterwards.
  Future<void> disconnect(Provider provider, {String? account}) async {
    if (activeProvider != null) return;

    activeProvider = provider;
    notifyListeners();
    try {
      await _adapter(provider).disconnect(account: account);
    } catch (error, stack) {
      _logger.e(
        'Failed to disconnect grocery provider',
        error: error,
        stackTrace: stack,
      );
    } finally {
      activeProvider = null;
      await loadConnections();
    }
  }

  Future<void> connect(Provider provider) async {
    if (activeProvider != null) return;

    activeProvider = provider;
    connectionFailed = false;
    notifyListeners();

    try {
      await _adapter(provider).connect();
      await loadConnections();
    } on OAuthAuthorizationCancelled {
      return;
    } catch (_) {
      connectionFailed = true;
      _logger.e('Failed to connect grocery provider');
    } finally {
      activeProvider = null;
      notifyListeners();
    }
  }

  SourceAdapter _adapter(Provider provider) =>
      sources.of(provider) ??
      (throw StateError('No source adapter for ${provider.name}'));
}
