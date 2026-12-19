/// Shared fakes for the catalog domain, for the tests of other domains.
library;

import '../../contracts/ids.dart';
import 'api.dart';

export 'src/memory_shared_catalog_api.dart' show MemorySharedCatalogApi;

/// An in-memory [CatalogApi] for tests.
///
/// `lookupBarcode` keeps the real precedence: the owner's personal registry,
/// then [globalEntries], then the [registry] of external providers. The
/// publication gate here is permissive: a fake records what a caller asks it
/// to; the real gate's behavior is tested against the Firestore adapter.
class FakeCatalogApi implements CatalogApi {
  FakeCatalogApi({this.registry, List<CatalogEntry> globalEntries = const []})
    : globalEntries = [...globalEntries];

  /// The external providers barcode lookup falls back to.
  final CatalogLookupRegistry? registry;

  /// The global-registry entries barcode lookup falls back to.
  final List<CatalogEntry> globalEntries;

  /// The personal registries, keyed by owner id, then entry id.
  final Map<String, Map<String, CatalogEntry>> personal = {};

  /// Every submitted global candidate, in call order.
  final List<CatalogEntry> submitted = [];

  /// Queued global-registry candidates, including unpublished ones.
  final List<CatalogCandidate> reviewQueue = [];

  /// When true, [canReviewGlobalCandidates] succeeds for any viewer.
  bool canReview = false;

  /// Every deleted entry id, in call order.
  final List<(OwnerId, String)> deleted = [];

  /// Owners for whom [migrateLegacyCollectionPath] ran.
  final List<OwnerId> migratedOwners = [];

  @override
  Future<List<CatalogEntry>> listPersonal(OwnerId ownerId) async => [
    ...(personal[ownerId.value] ?? const {}).values,
  ];

  @override
  Future<List<CatalogEntry>> listGlobal() async {
    final entries = [...globalEntries]
      ..sort((a, b) {
        final byName = a.name.compareTo(b.name);
        return byName != 0 ? byName : a.id.compareTo(b.id);
      });
    return entries;
  }

  @override
  Future<CatalogEntry?> getPersonal(
    OwnerId ownerId,
    String entryId, {
    bool serverOnly = false,
  }) async => personal[ownerId.value]?[entryId];

  @override
  Future<CatalogEntry> savePersonal(CatalogEntry entry) async {
    final name = entry.name.trim();
    if (name.isEmpty) {
      throw ArgumentError.value(entry.name, 'name', 'must not be blank');
    }
    final ownerEntries = personal.putIfAbsent(entry.ownerId.value, () => {});
    final id = entry.id.trim().isEmpty
        ? 'fake-${ownerEntries.length + 1}'
        : entry.id.trim();
    final saved = CatalogEntry(
      id: id,
      ownerId: entry.ownerId,
      name: name,
      barcode: entry.barcode,
      brand: entry.brand,
      category: entry.category,
      defaultShelfLifeDays: entry.defaultShelfLifeDays,
      unit: entry.unit,
      imageUrl: entry.imageUrl,
      source: entry.source,
      notes: entry.notes,
      tags: entry.tags,
      globalProductId: entry.globalProductId,
      createdAt: entry.createdAt ?? DateTime.utc(2026, 12, 10),
      updatedAt: DateTime.utc(2026, 12, 10),
    );
    ownerEntries[saved.id] = saved;
    return saved;
  }

  @override
  Future<void> deletePersonal(OwnerId ownerId, String entryId) async {
    deleted.add((ownerId, entryId));
    personal[ownerId.value]?.remove(entryId);
  }

  @override
  Future<CatalogLookupOutcome> lookupBarcode(
    String barcode, {
    OwnerId? ownerId,
  }) async {
    if (ownerId != null) {
      final entry = (personal[ownerId.value] ?? const {}).values
          .where((entry) => entry.barcode == barcode)
          .firstOrNull;
      if (entry != null) return CatalogLookupFound(entry);
    }
    final global = globalEntries
        .where((entry) => entry.barcode == barcode)
        .firstOrNull;
    if (global != null) return CatalogLookupFound(global);
    return registry?.lookupBarcode(barcode) ?? const CatalogLookupNotFound();
  }

  @override
  Future<CatalogSearchOutcome> searchProviders(String query) async {
    final registry = this.registry;
    if (registry == null) return const CatalogSearchEmpty();
    return registry.search(query);
  }

  @override
  Future<GlobalPublicationOutcome> submitGlobalCandidate(
    CatalogEntry candidate,
  ) async {
    final name = candidate.name.trim();
    if (name.isEmpty) return const GlobalPublicationRejected('blank name');
    submitted.add(candidate);
    if (candidate.barcode != null) {
      final existing = globalEntries
          .where((entry) => entry.barcode == candidate.barcode)
          .firstOrNull;
      if (existing != null) {
        return GlobalPublicationDuplicateFound('global', existing);
      }
      if (registry != null) {
        final outcome = await registry!.lookupBarcode(candidate.barcode!);
        if (outcome is CatalogLookupFound) {
          return GlobalPublicationDuplicateFound(
            registry!.providers.first.id,
            outcome.entry,
          );
        }
        if (outcome is CatalogLookupUnavailable) {
          reviewQueue.add(
            _queued(candidate, CatalogCandidateStatus.unverified),
          );
          return GlobalPublicationVerificationUnavailable(
            registry!.providers.first.id,
          );
        }
      }
    }
    final queued = _queued(candidate, CatalogCandidateStatus.pending);
    reviewQueue.add(queued);
    return GlobalPublicationPendingReview(queued);
  }

  @override
  Future<List<CatalogCandidate>> listReviewQueue() async => [
    for (final candidate in reviewQueue)
      if (candidate.status == CatalogCandidateStatus.pending ||
          candidate.status == CatalogCandidateStatus.unverified)
        candidate,
  ];

  @override
  Future<bool> canReviewGlobalCandidates(OwnerId viewer) async => canReview;

  @override
  Future<GlobalPublicationOutcome> reviewCandidate(
    OwnerId ownerId,
    String candidateId, {
    required bool approve,
    required OwnerId reviewer,
  }) async {
    final index = reviewQueue.indexWhere(
      (candidate) =>
          candidate.id == candidateId && candidate.entry.ownerId == ownerId,
    );
    if (index < 0) {
      return const GlobalPublicationRejected('missing candidate');
    }
    final stored = reviewQueue[index];
    if (!approve) {
      reviewQueue[index] = stored.copyWith(
        status: CatalogCandidateStatus.rejected,
        reviewedBy: reviewer.value,
      );
      return const GlobalPublicationRejected('rejected by reviewer');
    }
    if (stored.entry.barcode != null && registry != null) {
      final outcome = await registry!.lookupBarcode(stored.entry.barcode!);
      if (outcome is CatalogLookupFound) {
        reviewQueue[index] = stored.copyWith(
          status: CatalogCandidateStatus.rejected,
          reviewedBy: reviewer.value,
        );
        return GlobalPublicationDuplicateFound(
          registry!.providers.first.id,
          outcome.entry,
        );
      }
      if (outcome is CatalogLookupUnavailable) {
        return GlobalPublicationVerificationUnavailable(
          registry!.providers.first.id,
        );
      }
    }
    final published = CatalogEntry(
      id: stored.entry.id,
      ownerId: const OwnerId('global'),
      name: stored.entry.name,
      barcode: stored.entry.barcode,
      brand: stored.entry.brand,
      category: stored.entry.category,
      defaultShelfLifeDays: stored.entry.defaultShelfLifeDays,
      unit: stored.entry.unit,
      imageUrl: stored.entry.imageUrl,
      source: stored.entry.source,
      notes: stored.entry.notes,
      tags: stored.entry.tags,
      globalProductId: stored.entry.globalProductId,
    );
    globalEntries.add(published);
    reviewQueue[index] = stored.copyWith(
      status: CatalogCandidateStatus.approved,
      reviewedBy: reviewer.value,
    );
    return GlobalPublicationApproved(published);
  }

  @override
  Future<int> migrateLegacyCollectionPath(OwnerId ownerId) async {
    migratedOwners.add(ownerId);
    return 0;
  }

  CatalogCandidate _queued(
    CatalogEntry candidate,
    CatalogCandidateStatus status,
  ) => CatalogCandidate(
    id: candidate.id,
    entry: CatalogEntry(
      id: candidate.id,
      ownerId: candidate.ownerId,
      name: candidate.name.trim(),
      barcode: candidate.barcode,
      brand: candidate.brand,
      category: candidate.category,
      defaultShelfLifeDays: candidate.defaultShelfLifeDays,
      unit: candidate.unit,
      imageUrl: candidate.imageUrl,
      source: candidate.source,
      notes: candidate.notes,
      tags: candidate.tags,
      globalProductId: candidate.globalProductId,
    ),
    status: status,
    submittedAt: DateTime.utc(2026, 12, 10),
  );
}

/// A scripted [CatalogLookupProvider] for tests.
class FakeCatalogLookupProvider implements CatalogLookupProvider {
  FakeCatalogLookupProvider({
    this.id = 'fake-lookup',
    Map<String, CatalogEntry> found = const {},
    Map<String, CatalogEntry> searchResults = const {},
    bool unavailable = false,
  }) : _found = {...found},
       _searchResults = {...searchResults},
       _unavailable = unavailable;

  @override
  final String id;

  final Map<String, CatalogEntry> _found;
  final Map<String, CatalogEntry> _searchResults;
  final bool _unavailable;

  /// Every barcode this provider was asked to look up, in call order.
  final List<String> lookupCalls = [];

  /// Every query this provider was asked to search, in call order.
  final List<String> searchCalls = [];

  @override
  Future<CatalogLookupOutcome> lookupBarcode(String barcode) async {
    lookupCalls.add(barcode);
    if (_unavailable) return const CatalogLookupUnavailable();
    final entry = _found[barcode];
    return entry == null
        ? const CatalogLookupNotFound()
        : CatalogLookupFound(entry);
  }

  @override
  Future<CatalogSearchOutcome> search(String query) async {
    searchCalls.add(query);
    if (_unavailable) return const CatalogSearchUnavailable();
    final entry = _searchResults[query];
    return entry == null
        ? const CatalogSearchEmpty()
        : CatalogSearchFound([entry]);
  }
}
