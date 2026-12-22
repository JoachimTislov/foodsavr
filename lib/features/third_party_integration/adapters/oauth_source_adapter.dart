import 'package:foodsavr/features/third_party_integration/interfaces/i_oauth_service.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/source_adapter.dart';
import 'package:foodsavr/features/third_party_integration/models/connection_model.dart';
import 'package:foodsavr/features/third_party_integration/models/provider_model.dart';

/// A store connected through OAuth that delivers nothing yet. Subclasses
/// add capabilities and override [listTransactions].
///
/// Its stored grant and OAuth configuration are keyed by [provider]; the
/// rest of the app knows it by [id].
class OAuthSourceAdapter implements SourceAdapter {
  OAuthSourceAdapter(this.provider, this.oauth);

  final Provider provider;
  final IOAuthService oauth;

  @override
  String get id => provider.name;

  @override
  String get displayName => provider.toString();

  @override
  String get logoPath => provider.logoPath();

  @override
  Set<SourceCapability> get capabilities => const {};

  @override
  Future<Connection?> connection() => oauth.getConnection(provider);

  /// The OAuth authorization page loads in the shared WebView.
  @override
  bool get usesWebView => true;

  @override
  Future<void> connect() async {
    await oauth.authorize(provider);
    await oauth.fetchUserProfile(provider);
  }

  @override
  void cancelConnect() => oauth.cancelAuthorization(provider);

  @override
  Future<void> disconnect({String? account}) =>
      oauth.disconnect(provider, account: account);

  Future<void> clearLocalGrant({String? account}) =>
      oauth.clearLocalGrant(provider, account: account);

  @override
  Future<TransactionPage> listTransactions({String? since}) async =>
      throw SourceException(
        SourceErrorKind.unavailable,
        '$id has no purchase import yet',
      );
}
