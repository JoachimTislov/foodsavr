import 'package:foodsavr/features/third_party_integration/interfaces/i_oauth_service.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/source_adapter.dart';
import 'package:foodsavr/features/third_party_integration/models/provider_model.dart';
import 'package:injectable/injectable.dart';

import 'oauth_source_adapter.dart';

/// Trumf: connectable, but listing purchases reports `unavailable`; it is
/// researched only and has no client.
@named
@LazySingleton(as: SourceAdapter)
class TrumfAdapter extends OAuthSourceAdapter {
  TrumfAdapter(IOAuthService oauth) : super(Provider.trumf, oauth);
}
