import 'package:foodsavr/features/third_party_integration/interfaces/i_oauth_service.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/source_adapter.dart';
import 'package:foodsavr/features/third_party_integration/models/provider_model.dart';
import 'package:injectable/injectable.dart';

import 'oauth_source_adapter.dart';

/// Coop Medlem: connectable, but listing purchases reports `unavailable`
/// until its client lands (#194).
@named
@LazySingleton(as: SourceAdapter)
class CoopAdapter extends OAuthSourceAdapter {
  CoopAdapter(IOAuthService oauth) : super(Provider.coop, oauth);
}
