/// The catalogue domain's public boundary (ADR 0013, #766).
///
/// The catalogue owns the personal product registry at
/// `owners/{ownerId}/catalogue` and the global product registry, plus the
/// pluggable regional lookup providers such as Open Food Facts. It never
/// owns stock or expiry: those belong to the inventory domain.
///
/// Storage is the `src/` adapter's private concern: a backend swap changes
/// neither a contract here nor a caller.
library;

import '../../contracts/ids.dart';
import '../../contracts/product_snapshot.dart';

/// One product of the registries, personal or global.
///
/// The fields are bounded by the `owners/{ownerId}/catalogue` document
/// shape in `firestore.rules`; the adapter writes exactly these keys.
final class CatalogueEntry {
  const CatalogueEntry({
    required this.id,
    required this.ownerId,
    required this.name,
    this.barcode,
    this.brand,
    this.category,
    this.defaultShelfLifeDays,
    this.unit,
    this.imageUrl,
    this.source,
    this.notes,
    this.tags = const [],
    this.globalProductId,
    this.createdAt,
    this.updatedAt,
  });

  /// The registry document id, also the personal collection document id.
  final String id;

  /// The owner of the entry; the global registry uses the owner `global`.
  final OwnerId ownerId;

  /// The product name, at most 200 characters, never blank.
  final String name;

  /// The scanned code, when the product is identified by one.
  final String? barcode;
  final String? brand;
  final String? category;

  /// The shelf life a new stock entry of this product starts with.
  final int? defaultShelfLifeDays;

  /// The unit quantities are counted in, for example `kg` or `pcs`.
  final String? unit;
  final String? imageUrl;

  /// Where the entry came from, for example a lookup provider id.
  final String? source;
  final String? notes;

  /// Labels and categories, used for search and shelf-life heuristics.
  final List<String> tags;

  /// The global registry document this personal entry was created from.
  final String? globalProductId;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  /// The immutable product facts a record elsewhere must keep, so it stays
  /// readable after the entry is renamed or deleted.
  ProductSnapshot toSnapshot() => ProductSnapshot(
    productId: ProductId(id),
    name: name,
    barcode: barcode,
    category: category,
    unit: unit,
  );

  @override
  bool operator ==(Object other) =>
      other is CatalogueEntry &&
      other.id == id &&
      other.ownerId == ownerId &&
      other.name == name &&
      other.barcode == barcode &&
      other.brand == brand &&
      other.category == category &&
      other.defaultShelfLifeDays == defaultShelfLifeDays &&
      other.unit == unit &&
      other.imageUrl == imageUrl &&
      other.source == source &&
      other.notes == notes &&
      _sameTags(other.tags, tags) &&
      other.globalProductId == globalProductId &&
      other.createdAt?.toUtc() == createdAt?.toUtc() &&
      other.updatedAt?.toUtc() == updatedAt?.toUtc();

  @override
  int get hashCode => Object.hash(
    runtimeType,
    id,
    ownerId,
    name,
    barcode,
    brand,
    category,
    defaultShelfLifeDays,
    unit,
    imageUrl,
    source,
    notes,
    Object.hashAll(tags),
    globalProductId,
    createdAt?.toUtc(),
    updatedAt?.toUtc(),
  );

  @override
  String toString() =>
      'CatalogueEntry($id, $ownerId, $name, barcode: $barcode)';

  static bool _sameTags(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

/// A barcode lookup by one provider: found, honestly unknown, or off air.
sealed class CatalogueLookupOutcome {
  const CatalogueLookupOutcome();
}

/// The provider knows the barcode and returned its entry.
final class CatalogueLookupFound extends CatalogueLookupOutcome {
  const CatalogueLookupFound(this.entry);

  final CatalogueEntry entry;
}

/// The provider answered and does not know the barcode.
final class CatalogueLookupNotFound extends CatalogueLookupOutcome {
  const CatalogueLookupNotFound();
}

/// The lookup did not reach the provider: no connection or a timeout.
final class CatalogueLookupUnavailable extends CatalogueLookupOutcome {
  const CatalogueLookupUnavailable();
}

/// A name search by one provider.
sealed class CatalogueSearchOutcome {
  const CatalogueSearchOutcome();
}

final class CatalogueSearchFound extends CatalogueSearchOutcome {
  const CatalogueSearchFound(this.entries);

  final List<CatalogueEntry> entries;
}

final class CatalogueSearchEmpty extends CatalogueSearchOutcome {
  const CatalogueSearchEmpty();
}

final class CatalogueSearchUnavailable extends CatalogueSearchOutcome {
  const CatalogueSearchUnavailable();
}

/// A pluggable regional product lookup provider (ADR 0013): a provider for
/// another country plugs in by registering under its own name, and the
/// catalogue adapter reaches it only through this interface.
abstract interface class CatalogueLookupProvider {
  /// Identifies the provider in outcomes and registrations.
  String get id;

  /// Looks up one barcode.
  Future<CatalogueLookupOutcome> lookupBarcode(String barcode);

  /// Searches products by name.
  Future<CatalogueSearchOutcome> search(String query);
}

/// The ordered set of registered lookup providers.
///
/// Barcode lookup resolves across providers in registration order: the first
/// [CatalogueLookupFound] wins. When no provider knows the barcode but any
/// provider was unreachable, the honest answer is
/// [CatalogueLookupUnavailable]; only providers that all answered with
/// [CatalogueLookupNotFound] give [CatalogueLookupNotFound].
class CatalogueLookupRegistry {
  CatalogueLookupRegistry(Iterable<CatalogueLookupProvider> providers)
    : providers = List.unmodifiable(providers);

  final List<CatalogueLookupProvider> providers;

  /// Resolves [barcode] across every provider, in order.
  Future<CatalogueLookupOutcome> lookupBarcode(String barcode) async {
    var unavailable = false;
    for (final provider in providers) {
      final outcome = await provider.lookupBarcode(barcode);
      if (outcome is CatalogueLookupFound) return outcome;
      if (outcome is CatalogueLookupUnavailable) unavailable = true;
    }
    return unavailable
        ? const CatalogueLookupUnavailable()
        : const CatalogueLookupNotFound();
  }
}

/// The quality gate on a candidate for the global registry (#712, AC 5-6).
sealed class GlobalPublicationOutcome {
  const GlobalPublicationOutcome();
}

/// The candidate passed the gate and is published, as stored.
final class GlobalPublicationApproved extends GlobalPublicationOutcome {
  const GlobalPublicationApproved(this.published);

  final CatalogueEntry published;
}

/// A provider already knows the barcode: the candidate is a duplicate.
final class GlobalPublicationDuplicateFound extends GlobalPublicationOutcome {
  const GlobalPublicationDuplicateFound(this.providerId, this.existing);

  /// The provider that reported the duplicate.
  final String providerId;

  /// The entry the provider already holds for the same barcode.
  final CatalogueEntry existing;
}

/// A duplicate check could not run: the candidate stays unpublished, because
/// publishing without the check could add a duplicate to the global registry.
final class GlobalPublicationVerificationUnavailable
    extends GlobalPublicationOutcome {
  const GlobalPublicationVerificationUnavailable(this.providerId);

  /// The provider whose duplicate check did not answer.
  final String providerId;
}

/// The candidate is invalid: a blank name or an invalid barcode, for example.
final class GlobalPublicationRejected extends GlobalPublicationOutcome {
  const GlobalPublicationRejected(this.reason);

  final String reason;
}

/// Reads and writes the product registries for an owner.
abstract interface class CatalogueApi {
  /// Every personal entry of [ownerId].
  Future<List<CatalogueEntry>> listPersonal(OwnerId ownerId);

  /// The personal entry [entryId] of [ownerId], or null when missing.
  Future<CatalogueEntry?> getPersonal(OwnerId ownerId, String entryId);

  /// Creates or updates [entry] in its owner's personal registry.
  ///
  /// The entry's `ownerId` decides whose registry it belongs to; `createdAt`
  /// is set on the first save and `updatedAt` on every one.
  Future<CatalogueEntry> savePersonal(CatalogueEntry entry);

  /// Deletes the personal entry [entryId] of [ownerId].
  Future<void> deletePersonal(OwnerId ownerId, String entryId);

  /// Looks a barcode up, closest first: the owner's personal registry when
  /// [ownerId] is given, then the global registry, then the registered
  /// external providers.
  Future<CatalogueLookupOutcome> lookupBarcode(
    String barcode, {
    OwnerId? ownerId,
  });

  /// Proposes [candidate] for the global registry (#712).
  ///
  /// The gate validates the candidate, then checks every registered external
  /// provider for a duplicate barcode. A duplicate rejects the candidate, an
  /// unreachable provider keeps it unpublished, and only a clean candidate is
  /// published and returned in a [GlobalPublicationApproved].
  Future<GlobalPublicationOutcome> submitGlobalCandidate(
    CatalogueEntry candidate,
  );
}
