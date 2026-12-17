/// Shared fakes for the catalogue domain, for the tests of other domains.
library;

import '../../contracts/ids.dart';
import 'api.dart';

export 'src/memory_shared_catalog_api.dart' show MemorySharedCatalogApi;

/// An in-memory [CatalogueApi] for tests.
///
/// `lookupBarcode` keeps the real precedence: the owner's personal registry,
/// then [globalEntries], then the [registry] of external providers. The
/// publication gate here is permissive: a fake records what a caller asks it
/// to; the real gate's behaviour is tested against the Firestore adapter.
class FakeCatalogueApi implements CatalogueApi {
  FakeCatalogueApi({
    this.registry,
    List<CatalogueEntry> globalEntries = const [],
  }) : globalEntries = [...globalEntries];

  /// The external providers barcode lookup falls back to.
  final CatalogueLookupRegistry? registry;

  /// The global-registry entries barcode lookup falls back to.
  final List<CatalogueEntry> globalEntries;

  /// The personal registries, keyed by owner id, then entry id.
  final Map<String, Map<String, CatalogueEntry>> personal = {};

  /// Every submitted global candidate, in call order.
  final List<CatalogueEntry> submitted = [];

  /// Queued global-registry candidates, including unpublished ones.
  final List<CatalogueCandidate> reviewQueue = [];

  /// When true, [canReviewGlobalCandidates] succeeds for any viewer.
  bool canReview = false;

  /// Every deleted entry id, in call order.
  final List<(OwnerId, String)> deleted = [];

  @override
  Future<List<CatalogueEntry>> listPersonal(OwnerId ownerId) async => [
    ...(personal[ownerId.value] ?? const {}).values,
  ];

  @override
  Future<List<CatalogueEntry>> listGlobal() async {
    final entries = [...globalEntries]
      ..sort((a, b) {
        final byName = a.name.compareTo(b.name);
        return byName != 0 ? byName : a.id.compareTo(b.id);
      });
    return entries;
  }

  @override
  Future<CatalogueEntry?> getPersonal(OwnerId ownerId, String entryId) async =>
      personal[ownerId.value]?[entryId];

  @override
  Future<CatalogueEntry> savePersonal(CatalogueEntry entry) async {
    final name = entry.name.trim();
    if (name.isEmpty) {
      throw ArgumentError.value(entry.name, 'name', 'must not be blank');
    }
    final ownerEntries = personal.putIfAbsent(entry.ownerId.value, () => {});
    final id = entry.id.trim().isEmpty
        ? 'fake-${ownerEntries.length + 1}'
        : entry.id.trim();
    final saved = CatalogueEntry(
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
  Future<CatalogueLookupOutcome> lookupBarcode(
    String barcode, {
    OwnerId? ownerId,
  }) async {
    if (ownerId != null) {
      final entry = (personal[ownerId.value] ?? const {}).values
          .where((entry) => entry.barcode == barcode)
          .firstOrNull;
      if (entry != null) return CatalogueLookupFound(entry);
    }
    final global = globalEntries
        .where((entry) => entry.barcode == barcode)
        .firstOrNull;
    if (global != null) return CatalogueLookupFound(global);
    return registry?.lookupBarcode(barcode) ?? const CatalogueLookupNotFound();
  }

  @override
  Future<CatalogueSearchOutcome> searchProviders(String query) async {
    final registry = this.registry;
    if (registry == null) return const CatalogueSearchEmpty();
    return registry.search(query);
  }

  @override
  Future<GlobalPublicationOutcome> submitGlobalCandidate(
    CatalogueEntry candidate,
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
        if (outcome is CatalogueLookupFound) {
          return GlobalPublicationDuplicateFound(
            registry!.providers.first.id,
            outcome.entry,
          );
        }
        if (outcome is CatalogueLookupUnavailable) {
          reviewQueue.add(
            _queued(candidate, CatalogueCandidateStatus.unverified),
          );
          return GlobalPublicationVerificationUnavailable(
            registry!.providers.first.id,
          );
        }
      }
    }
    final queued = _queued(candidate, CatalogueCandidateStatus.pending);
    reviewQueue.add(queued);
    return GlobalPublicationPendingReview(queued);
  }

  @override
  Future<List<CatalogueCandidate>> listReviewQueue() async => [
    for (final candidate in reviewQueue)
      if (candidate.status == CatalogueCandidateStatus.pending ||
          candidate.status == CatalogueCandidateStatus.unverified)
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
        status: CatalogueCandidateStatus.rejected,
        reviewedBy: reviewer.value,
      );
      return const GlobalPublicationRejected('rejected by reviewer');
    }
    if (stored.entry.barcode != null && registry != null) {
      final outcome = await registry!.lookupBarcode(stored.entry.barcode!);
      if (outcome is CatalogueLookupFound) {
        reviewQueue[index] = stored.copyWith(
          status: CatalogueCandidateStatus.rejected,
          reviewedBy: reviewer.value,
        );
        return GlobalPublicationDuplicateFound(
          registry!.providers.first.id,
          outcome.entry,
        );
      }
      if (outcome is CatalogueLookupUnavailable) {
        return GlobalPublicationVerificationUnavailable(
          registry!.providers.first.id,
        );
      }
    }
    final published = CatalogueEntry(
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
      status: CatalogueCandidateStatus.approved,
      reviewedBy: reviewer.value,
    );
    return GlobalPublicationApproved(published);
  }

  CatalogueCandidate _queued(
    CatalogueEntry candidate,
    CatalogueCandidateStatus status,
  ) => CatalogueCandidate(
    id: candidate.id,
    entry: CatalogueEntry(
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

/// A scripted [CatalogueLookupProvider] for tests.
class FakeCatalogueLookupProvider implements CatalogueLookupProvider {
  FakeCatalogueLookupProvider({
    this.id = 'fake-lookup',
    Map<String, CatalogueEntry> found = const {},
    Map<String, CatalogueEntry> searchResults = const {},
    bool unavailable = false,
  }) : _found = {...found},
       _searchResults = {...searchResults},
       _unavailable = unavailable;

  @override
  final String id;

  final Map<String, CatalogueEntry> _found;
  final Map<String, CatalogueEntry> _searchResults;
  final bool _unavailable;

  /// Every barcode this provider was asked to look up, in call order.
  final List<String> lookupCalls = [];

  /// Every query this provider was asked to search, in call order.
  final List<String> searchCalls = [];

  @override
  Future<CatalogueLookupOutcome> lookupBarcode(String barcode) async {
    lookupCalls.add(barcode);
    if (_unavailable) return const CatalogueLookupUnavailable();
    final entry = _found[barcode];
    return entry == null
        ? const CatalogueLookupNotFound()
        : CatalogueLookupFound(entry);
  }

  @override
  Future<CatalogueSearchOutcome> search(String query) async {
    searchCalls.add(query);
    if (_unavailable) return const CatalogueSearchUnavailable();
    final entry = _searchResults[query];
    return entry == null
        ? const CatalogueSearchEmpty()
        : CatalogueSearchFound([entry]);
  }
}
