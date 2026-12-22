import 'package:foodsavr/features/third_party_integration/models/connection_model.dart';
import 'package:foodsavr/features/third_party_integration/models/provider_model.dart';
import 'package:webview_flutter/webview_flutter.dart';

abstract class IOAuthService {
  Future<void> authorize(Provider provider);
  void cancelAuthorization(Provider provider);

  /// [provider]'s connection for the signed-in account, or null when it is
  /// not offered on this platform or in this environment.
  Future<Connection?> getConnection(Provider provider);

  /// The account a disconnect confirmation must bind to, or null.
  String? get signedInAccount;

  /// Equal for two reads only while the same account stays signed in
  /// without a session change in between, a switch away and back included.
  /// Null when the implementation does not track sessions.
  Object? get signedInSession;

  /// Revokes the grant at the store when possible and clears its tokens.
  ///
  /// [account] is the one that opened the confirmation. When it is no longer
  /// signed in, the disconnect does nothing.
  Future<void> disconnect(Provider provider, {String? account});

  /// Clears locally stored tokens for [provider] without revoking the grant
  /// at the store's OAuth revocation endpoint.
  Future<void> clearLocalGrant(Provider provider, {String? account});

  Future<Map<String, dynamic>?> fetchUserProfile(Provider provider);
  WebViewController get webViewController;
}
