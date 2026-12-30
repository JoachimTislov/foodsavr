/// The catalog domain's public boundary (ADR 0013, #766).
///
/// Two catalogs live here:
///
/// - **Personal catalog** — [CatalogApi] / [CatalogEntry] at
///   `owners/{ownerId}/catalog` (what this owner registered).
/// - **Shared catalog** — [SharedCatalogApi] / [SharedCatalogRecord],
///   GTIN-keyed facts for everyone, always with provenance (no prices).
///
/// Regional lookup providers (for example Open Food Facts) plug into
/// [CatalogApi]. The legacy global-registry suggest/review path on
/// [CatalogApi] is a transitional publication feed into the shared catalog:
/// browse/present is gated by feature module `sharedCatalog`; admin review
/// stays `roles/admins`-only. Stock and expiry belong to inventory.
///
/// Storage is the `src/` adapter's private concern: a backend swap changes
/// neither a contract here nor a caller.
library;

import 'package:contracts/ids.dart';
import 'package:contracts/product_snapshot.dart';
import 'package:contracts/shared_catalog.dart';
import 'package:contracts/shared_catalog_command.dart';

export 'package:contracts/shared_catalog.dart';
export 'package:contracts/shared_catalog_command.dart';
export 'src/memory_shared_catalog_api.dart';

/// One entry in the **personal** catalog (or a transitional global-registry
/// candidate/document that still uses this shape).
///
/// The fields are bounded by the `owners/{ownerId}/catalog` document
/// shape in `firestore.rules`; the adapter writes exactly these keys.
final class CatalogEntry {
  const CatalogEntry({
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
      other is CatalogEntry &&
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
  String toString() => 'CatalogEntry($id, $ownerId, $name, barcode: $barcode)';

  static bool _sameTags(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

/// A barcode lookup by one provider: found, honestly unknown, or off air.
sealed class CatalogLookupOutcome {
  const CatalogLookupOutcome();
}

/// The provider knows the barcode and returned its entry.
final class CatalogLookupFound extends CatalogLookupOutcome {
  const CatalogLookupFound(this.entry);

  final CatalogEntry entry;
}

/// The provider answered and does not know the barcode.
final class CatalogLookupNotFound extends CatalogLookupOutcome {
  const CatalogLookupNotFound();
}

/// The lookup did not reach the provider: no connection or a timeout.
final class CatalogLookupUnavailable extends CatalogLookupOutcome {
  const CatalogLookupUnavailable();
}

/// A name search by one provider.
sealed class CatalogSearchOutcome {
  const CatalogSearchOutcome();
}

final class CatalogSearchFound extends CatalogSearchOutcome {
  const CatalogSearchFound(this.entries);

  final List<CatalogEntry> entries;
}

final class CatalogSearchEmpty extends CatalogSearchOutcome {
  const CatalogSearchEmpty();
}

final class CatalogSearchUnavailable extends CatalogSearchOutcome {
  const CatalogSearchUnavailable();
}

/// A pluggable regional product lookup provider (ADR 0013): a provider for
/// another country plugs in by registering under its own name, and the
/// catalog adapter reaches it only through this interface.
abstract interface class CatalogLookupProvider {
  /// Identifies the provider in outcomes and registrations.
  String get id;

  /// Looks up one barcode.
  Future<CatalogLookupOutcome> lookupBarcode(String barcode);

  /// Searches products by name.
  Future<CatalogSearchOutcome> search(String query);
}

/// The ordered set of registered lookup providers.
///
/// Barcode lookup resolves across providers in registration order: the first
/// [CatalogLookupFound] wins. When no provider knows the barcode but any
/// provider was unreachable, the honest answer is
/// [CatalogLookupUnavailable]; only providers that all answered with
/// [CatalogLookupNotFound] give [CatalogLookupNotFound].
class CatalogLookupRegistry {
  CatalogLookupRegistry(Iterable<CatalogLookupProvider> providers)
    : providers = List.unmodifiable(providers);

  final List<CatalogLookupProvider> providers;

  /// Resolves [barcode] across every provider, in order.
  Future<CatalogLookupOutcome> lookupBarcode(String barcode) async {
    var unavailable = false;
    for (final provider in providers) {
      final outcome = await provider.lookupBarcode(barcode);
      if (outcome is CatalogLookupFound) return outcome;
      if (outcome is CatalogLookupUnavailable) unavailable = true;
    }
    return unavailable
        ? const CatalogLookupUnavailable()
        : const CatalogLookupNotFound();
  }

  /// Searches [query] across every provider, in order: the first answer
  /// with results wins, and an unreachable provider makes the whole search
  /// honestly unavailable.
  Future<CatalogSearchOutcome> search(String query) async {
    var unavailable = false;
    for (final provider in providers) {
      switch (await provider.search(query)) {
        case final CatalogSearchFound found:
          return found;
        case CatalogSearchEmpty():
          continue;
        case CatalogSearchUnavailable():
          unavailable = true;
      }
    }
    return unavailable
        ? const CatalogSearchUnavailable()
        : const CatalogSearchEmpty();
  }
}

/// The quality gate on a candidate for the global registry (#712, AC 5-6).
sealed class GlobalPublicationOutcome {
  const GlobalPublicationOutcome();
}

/// The candidate passed the gate and is published, as stored.
final class GlobalPublicationApproved extends GlobalPublicationOutcome {
  const GlobalPublicationApproved(this.published);

  final CatalogEntry published;
}

/// A provider already knows the barcode: the candidate is a duplicate.
final class GlobalPublicationDuplicateFound extends GlobalPublicationOutcome {
  const GlobalPublicationDuplicateFound(this.providerId, this.existing);

  /// The provider that reported the duplicate.
  final String providerId;

  /// The entry the provider already holds for the same barcode.
  final CatalogEntry existing;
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

/// The candidate passed the duplicate gate and waits for an admin to
/// publish it (#758).
final class GlobalPublicationPendingReview extends GlobalPublicationOutcome {
  const GlobalPublicationPendingReview(this.candidate);

  final CatalogCandidate candidate;
}

/// The quality-review state of a submitted global-registry candidate.
enum CatalogCandidateStatus { pending, unverified, approved, rejected }

/// A submitted candidate for the global registry, unpublished until an
/// admin publishes it.
final class CatalogCandidate {
  const CatalogCandidate({
    required this.id,
    required this.entry,
    required this.status,
    required this.submittedAt,
    this.reviewedAt,
    this.reviewedBy,
    this.reviewNote,
  });

  final String id;
  final CatalogEntry entry;
  final CatalogCandidateStatus status;
  final DateTime submittedAt;
  final DateTime? reviewedAt;
  final String? reviewedBy;
  final String? reviewNote;

  CatalogCandidate copyWith({
    String? id,
    CatalogEntry? entry,
    CatalogCandidateStatus? status,
    DateTime? submittedAt,
    DateTime? reviewedAt,
    String? reviewedBy,
    String? reviewNote,
  }) => CatalogCandidate(
    id: id ?? this.id,
    entry: entry ?? this.entry,
    status: status ?? this.status,
    submittedAt: submittedAt ?? this.submittedAt,
    reviewedAt: reviewedAt ?? this.reviewedAt,
    reviewedBy: reviewedBy ?? this.reviewedBy,
    reviewNote: reviewNote ?? this.reviewNote,
  );

  @override
  bool operator ==(Object other) =>
      other is CatalogCandidate &&
      other.id == id &&
      other.entry == entry &&
      other.status == status &&
      other.submittedAt.toUtc() == submittedAt.toUtc() &&
      other.reviewedAt?.toUtc() == reviewedAt?.toUtc() &&
      other.reviewedBy == reviewedBy &&
      other.reviewNote == reviewNote;

  @override
  int get hashCode => Object.hash(
    runtimeType,
    id,
    entry,
    status,
    submittedAt.toUtc(),
    reviewedAt?.toUtc(),
    reviewedBy,
    reviewNote,
  );

  @override
  String toString() => 'CatalogCandidate($id, $status, ${entry.name})';
}

/// The Open Food Facts product-add page so the user can submit there
/// themselves. Never posts on their behalf (#758).
Uri openFoodFactsContributeUri({String? barcode}) {
  final code = barcode?.trim();
  return Uri.https('world.openfoodfacts.org', '/cgi/product.pl', {
    'type': 'add',
    if (code != null && code.isNotEmpty) 'code': code,
  });
}

/// Reads and writes the **personal** catalog (and transitional global-registry
/// suggest/review that feeds the shared catalog). Shared GTIN facts use
/// [SharedCatalogApi]. App browse/present of global/shared surfaces is gated
/// by feature module `sharedCatalog`; enrichment CLI and admin review are not.
abstract interface class CatalogApi {
  /// Every personal-catalog entry of [ownerId].
  Future<List<CatalogEntry>> listPersonal(OwnerId ownerId);

  /// Every entry of the shared global registry, name first.
  ///
  /// The registry is read-only for owners: a new entry joins it only through
  /// the publication gate of [submitGlobalCandidate].
  Future<List<CatalogEntry>> listGlobal();

  /// The personal entry [entryId] of [ownerId], or null when missing.
  ///
  /// When [serverOnly] is true, reads bypass local cache so server-authoritative
  /// existence checks cannot mistake cached offline data for server state.
  Future<CatalogEntry?> getPersonal(
    OwnerId ownerId,
    String entryId, {
    bool serverOnly = false,
  });

  /// Creates or updates [entry] in its owner's personal registry.
  ///
  /// The entry's `ownerId` decides whose registry it belongs to; `createdAt`
  /// is set on the first save and `updatedAt` on every one.
  Future<CatalogEntry> savePersonal(CatalogEntry entry);

  /// Deletes the personal entry [entryId] of [ownerId].
  Future<void> deletePersonal(OwnerId ownerId, String entryId);

  /// Looks a barcode up, closest first: the owner's personal registry when
  /// [ownerId] is given, then the global registry, then the registered
  /// external providers.
  Future<CatalogLookupOutcome> lookupBarcode(
    String barcode, {
    OwnerId? ownerId,
  });

  /// Searches the registered external providers by [query].
  ///
  /// The first provider that answers with results wins; when none does but
  /// any provider was unreachable, the honest answer is
  /// [CatalogSearchUnavailable], and only providers that all answered
  /// empty give [CatalogSearchEmpty].
  Future<CatalogSearchOutcome> searchProviders(String query);

  /// Proposes [candidate] for the global registry (#758).
  ///
  /// The gate validates the candidate, then checks the global registry and
  /// every registered external provider for a duplicate barcode. A duplicate
  /// is not queued; an unreachable provider stores the candidate unpublished
  /// as [CatalogCandidateStatus.unverified]; a clean candidate is queued
  /// for admin review as [GlobalPublicationPendingReview] and is not
  /// published until [reviewCandidate] approves it.
  Future<GlobalPublicationOutcome> submitGlobalCandidate(
    CatalogEntry candidate,
  );

  /// Unpublished candidates waiting for an admin, oldest first.
  Future<List<CatalogCandidate>> listReviewQueue();

  /// Whether [viewer] is listed in `roles/admins` and may review candidates.
  Future<bool> canReviewGlobalCandidates(OwnerId viewer);

  /// Admin publishes or rejects [candidateId] of [ownerId] (#758).
  ///
  /// Approval re-runs the duplicate gate. A duplicate or an unreachable
  /// check leaves the candidate unpublished; only a clean candidate is
  /// written to the global registry.
  Future<GlobalPublicationOutcome> reviewCandidate(
    OwnerId ownerId,
    String candidateId, {
    required bool approve,
    required OwnerId reviewer,
  });

  /// Copies `owners/{ownerId}/catalogue` → `catalog` and rewrites
  /// `catalogueId` → `catalogId` on inventory/shopping docs (#866).
  ///
  /// Idempotent: a second run copies and rewrites nothing. Returns the
  /// number of personal registry documents copied into `catalog`.
  Future<int> migrateLegacyCollectionPath(OwnerId ownerId);
}

/// The **shared** catalog: GTIN-keyed grocery facts for everyone.
///
/// Distinct from the personal catalog ([CatalogApi]): records are keyed
/// by [Gtin], every fact set carries [SharedCatalogProvenance], and
/// mutations go only through [UpsertSharedCatalogCommand]. No prices or
/// promotions.
abstract interface class SharedCatalogApi {
  /// Applies [command]: insert or replace the record for its GTIN.
  ///
  /// Idempotent on [UpsertSharedCatalogCommand.operationId]: repeating the
  /// same operation returns the same outcome without a second write.
  Future<SharedCatalogOutcome> upsert(UpsertSharedCatalogCommand command);

  /// The record for [gtin], or null when the shared catalog has none.
  Future<SharedCatalogRecord?> getByGtin(Gtin gtin);

  /// Every stored record, GTIN ascending. [limit] caps the result when set.
  Future<List<SharedCatalogRecord>> list({int? limit});

  /// Loads seed records that already carry provenance (ingestion / tests).
  ///
  /// Each record must include source and confidence; blank names and missing
  /// provenance are skipped. Existing GTINs are replaced.
  Future<int> loadSeed(Iterable<SharedCatalogRecord> records);

  /// Events published by successful upserts, in order (in-memory adapters).
  ///
  /// Persistence adapters may leave this empty until a shared-catalog bus
  /// exists.
  List<SharedCatalogUpsertedEvent> get publishedEvents;
}
