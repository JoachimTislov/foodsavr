import 'package:foodsavr/features/third_party_integration/adapters/coop_adapter.dart';
import 'package:foodsavr/features/third_party_integration/adapters/oauth_source_adapter.dart';
import 'package:foodsavr/features/third_party_integration/adapters/rema_adapter.dart';
import 'package:foodsavr/features/third_party_integration/adapters/trumf_adapter.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/i_oauth_service.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/source_adapter.dart';
import 'package:foodsavr/features/third_party_integration/models/provider_model.dart';
import 'package:injectable/injectable.dart';

/// The registered purchase sources, in display order. The connection list
/// and the import iterate it.
@lazySingleton
class SourceAdapterRegistry {
  SourceAdapterRegistry(Iterable<SourceAdapter> adapters)
    : adapters = List.unmodifiable(adapters) {
    final ids = <String>{};
    final providers = <Provider>{};
    for (final adapter in this.adapters) {
      if (!ids.add(adapter.id) || !providers.add(adapter.provider)) {
        throw ArgumentError('Two adapters for ${adapter.id}');
      }
    }
  }

  /// The adapters the app ships; add a source here.
  @factoryMethod
  factory SourceAdapterRegistry.registered(
    CoopAdapter coop,
    RemaAdapter rema,
    TrumfAdapter trumf,
  ) => SourceAdapterRegistry([coop, rema, trumf]);

  /// Every store connectable through [oauth], none of them importing.
  ///
  /// Kept for callers that build an `OAuthController` without DI.
  factory SourceAdapterRegistry.connectable(IOAuthService oauth) =>
      SourceAdapterRegistry([
        for (final provider in Provider.values)
          OAuthSourceAdapter(provider, oauth),
      ]);

  final List<SourceAdapter> adapters;

  /// The adapter for [provider], or null when none is registered.
  SourceAdapter? of(Provider provider) {
    for (final adapter in adapters) {
      if (adapter.provider == provider) return adapter;
    }
    return null;
  }

  Iterable<SourceAdapter> withCapability(SourceCapability capability) =>
      adapters.where((adapter) => adapter.capabilities.contains(capability));
}
