import 'package:foodsavr/contracts/integration_capabilities.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/i_integration_bff_client.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/i_oauth_service.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/source_adapter.dart';
import 'package:foodsavr/features/third_party_integration/models/provider_model.dart';
import 'package:foodsavr/features/third_party_integration/services/integration_availability_evaluator.dart';
import 'package:foodsavr/features/third_party_integration/services/store_credentials.dart';
import 'package:injectable/injectable.dart';

import 'oauth_source_adapter.dart';

/// Trumf purchase history and loyalty integration, strictly backed by the
/// chain-agnostic [IIntegrationBffClient].
@named
@LazySingleton(as: SourceAdapter)
class TrumfAdapter extends OAuthSourceAdapter {
  TrumfAdapter(
    IOAuthService oauth,
    this._bffClient, {
    StoreCredentials? credentials,
    IntegrationAvailabilityEvaluator? availabilityEvaluator,
    @ignoreParam CapabilitiesSnapshot? Function()? capabilitiesSnapshot,
    @ignoreParam CapabilitiesSnapshot? capabilities,
    @ignoreParam bool Function()? isRemoteConfigModuleEnabled,
  }) : _credentials = credentials,
       _availabilityEvaluator =
           availabilityEvaluator ?? const IntegrationAvailabilityEvaluator(),
       _capabilitiesSnapshot =
           capabilitiesSnapshot ??
           (capabilities == null ? null : () => capabilities),
       _isRemoteConfigModuleEnabled = isRemoteConfigModuleEnabled,
       super(Provider.trumf, oauth);

  final IIntegrationBffClient _bffClient;
  final StoreCredentials? _credentials;
  final IntegrationAvailabilityEvaluator _availabilityEvaluator;
  final CapabilitiesSnapshot? Function()? _capabilitiesSnapshot;
  final bool Function()? _isRemoteConfigModuleEnabled;

  @override
  Set<SourceCapability> get capabilities => const {
    SourceCapability.purchaseHistory,
    SourceCapability.loyaltyCode,
  };

  /// Lists Trumf receipts through the BFF, following incremental [since]
  /// cursors and guarding against unconfigured BFFs, quarantined capabilities,
  /// and mid-flight account/session changes.
  @override
  Future<TransactionPage> listTransactions({String? since}) async {
    if (!_bffClient.isConfigured) {
      throw const SourceException(
        SourceErrorKind.notConnected,
        'Integration BFF is not configured',
      );
    }

    final snapshot = _capabilitiesSnapshot?.call();
    final remoteEnabled = _isRemoteConfigModuleEnabled?.call() ?? true;
    if (snapshot != null || !remoteEnabled) {
      final decision = _availabilityEvaluator.evaluate(
        sourceId: id,
        capability: IntegrationCapabilityKey.receipts,
        snapshot: snapshot,
        isRemoteConfigModuleEnabled: remoteEnabled,
      );
      if (decision.pauseAutoRetries) {
        throw const SourceException(
          SourceErrorKind.unavailable,
          'Trumf receipts capability is temporarily unavailable',
        );
      }
    }

    final account = oauth.signedInAccount;
    final session = oauth.signedInSession;
    final credAccount = _credentials?.account;
    final credGeneration = _credentials?.accountGeneration;

    bool sessionChanged() =>
        oauth.signedInAccount != account ||
        oauth.signedInSession != session ||
        (_credentials != null &&
            (_credentials.account != credAccount ||
                _credentials.accountGeneration != credGeneration));

    if (sessionChanged()) throw const StoreAccountChanged();
    try {
      final page = await _bffClient.listTransactions(id, since: since);
      if (sessionChanged()) throw const StoreAccountChanged();
      return page;
    } on SourceException {
      if (sessionChanged()) throw const StoreAccountChanged();
      rethrow;
    }
  }
}
