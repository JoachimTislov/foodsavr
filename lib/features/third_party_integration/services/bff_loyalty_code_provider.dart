import 'package:foodsavr/contracts/loyalty_code.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/i_integration_bff_client.dart';

/// [LoyaltyCodeProvider] backed by [IIntegrationBffClient] for one [sourceId].
class BffLoyaltyCodeProvider implements LoyaltyCodeProvider {
  const BffLoyaltyCodeProvider(this._bffClient, this.sourceId);

  final IIntegrationBffClient _bffClient;

  @override
  final String sourceId;

  @override
  Future<LoyaltyCodePayload> fetchLoyaltyCode({LoyaltyCodeMode? mode}) =>
      _bffClient.fetchLoyaltyCode(sourceId, mode: mode);
}
