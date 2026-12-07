import 'package:foodsavr/features/third_party_integration/adapters/oauth_source_adapter.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/i_oauth_service.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/source_adapter.dart';
import 'package:foodsavr/features/third_party_integration/models/provider_model.dart';

/// The registered purchase sources, in display order. The connection list
/// and the import iterate it.
///
/// DI builds it from every `SourceAdapter` registration
/// (`RegisterModule.sourceAdapters`), so a source plugs in by registering
/// its adapter; nothing here changes.
class SourceAdapterRegistry {
  SourceAdapterRegistry(Iterable<SourceAdapter> adapters)
    : adapters = List.unmodifiable(adapters) {
    final ids = <String>{};
    for (final adapter in this.adapters) {
      if (!ids.add(adapter.id)) {
        throw ArgumentError('Two adapters for ${adapter.id}');
      }
    }
  }

  /// [adapters] ordered by display name, since registration order is not
  /// stable.
  factory SourceAdapterRegistry.alphabetical(
    Iterable<SourceAdapter> adapters,
  ) => SourceAdapterRegistry(
    adapters.toList()..sort(
      (a, b) => switch (a.displayName.toLowerCase().compareTo(
        b.displayName.toLowerCase(),
      )) {
        0 => a.id.compareTo(b.id),
        final order => order,
      },
    ),
  );

  /// Every store connectable through [oauth], none of them importing.
  ///
  /// Kept for callers that build an `OAuthController` without DI.
  factory SourceAdapterRegistry.connectable(IOAuthService oauth) =>
      SourceAdapterRegistry([
        for (final provider in Provider.values)
          OAuthSourceAdapter(provider, oauth),
      ]);

  final List<SourceAdapter> adapters;

  /// The adapter with [id], or null when none is registered.
  SourceAdapter? byId(String id) {
    for (final adapter in adapters) {
      if (adapter.id == id) return adapter;
    }
    return null;
  }

  Iterable<SourceAdapter> withCapability(SourceCapability capability) =>
      adapters.where((adapter) => adapter.capabilities.contains(capability));
}
