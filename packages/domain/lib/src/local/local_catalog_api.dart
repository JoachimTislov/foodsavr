/// Local pure-Dart [CatalogApi] adapter for offline/CLI runtimes.
library;

import 'package:clock/clock.dart';
import 'package:contracts/ids.dart';
import 'package:contracts/portability.dart';

import '../../catalog.dart';
import 'local_workspace_snapshot.dart';

/// A pure-Dart [CatalogApi] backed by in-memory maps with an optional
/// persistence callback [onChanged].
///
/// Preserves the real lookup precedence: owner personal registry -> global
/// registry -> external [CatalogLookupRegistry] providers.
class LocalCatalogApi implements CatalogApi, ExportContributor, ErasureHandler {
  LocalCatalogApi({
    this.registry,
    Iterable<CatalogEntry> personalEntries = const [],
    Iterable<CatalogEntry> globalEntries = const [],
    Iterable<CatalogCandidate> initialCandidates = const [],
    Clock? clock,
    Future<void> Function()? onChanged,
  }) : _clock = clock ?? const Clock(),
       _onChanged = onChanged {
    for (final entry in personalEntries) {
      _personal.putIfAbsent(entry.ownerId.value, () => {})[entry.id] = entry;
    }
    for (final entry in globalEntries) {
      _global[entry.id] = entry;
    }
    _reviewQueue.addAll(initialCandidates);
  }

  final CatalogLookupRegistry? registry;
  final Clock _clock;
  final Future<void> Function()? _onChanged;

  final Map<String, Map<String, CatalogEntry>> _personal = {};
  final Map<String, CatalogEntry> _global = {};
  final List<CatalogCandidate> _reviewQueue = [];

  List<CatalogEntry> exportPersonal() => [
    for (final ownerMap in _personal.values) ...ownerMap.values,
  ];

  List<CatalogEntry> exportGlobal() => List.of(_global.values);

  List<CatalogCandidate> exportCandidates() => List.unmodifiable(_reviewQueue);

  void clear() {
    _personal.clear();
    _global.clear();
    _reviewQueue.clear();
  }

  @override
  Future<ExportSection> export(OwnerId ownerId) async {
    final entries = await listPersonal(ownerId);
    final candidates = [
      for (final c in _reviewQueue)
        if (c.entry.ownerId == ownerId) catalogCandidateToJson(c),
    ];
    return ExportSection(
      domain: 'catalog',
      data: {
        'entries': [for (final e in entries) catalogEntryToJson(e)],
        'candidates': candidates,
      },
    );
  }

  @override
  Future<void> erase(OwnerId ownerId) async {
    final removedEntries = _personal.remove(ownerId.value);
    final prevQueueLen = _reviewQueue.length;
    _reviewQueue.removeWhere((c) => c.entry.ownerId == ownerId);
    if (removedEntries != null || _reviewQueue.length != prevQueueLen) {
      await _onChanged?.call();
    }
  }

  void seedGlobal(Iterable<CatalogEntry> entries) {
    for (final entry in entries) {
      _global[entry.id] = entry;
    }
  }

  @override
  Future<List<CatalogEntry>> listPersonal(OwnerId ownerId) async {
    final entries = [...(_personal[ownerId.value] ?? const {}).values]
      ..sort((a, b) {
        final byName = a.name.toLowerCase().compareTo(b.name.toLowerCase());
        return byName != 0 ? byName : a.id.compareTo(b.id);
      });
    return entries;
  }

  @override
  Future<List<CatalogEntry>> listGlobal() async {
    final entries = [..._global.values]
      ..sort((a, b) {
        final byName = a.name.toLowerCase().compareTo(b.name.toLowerCase());
        return byName != 0 ? byName : a.id.compareTo(b.id);
      });
    return entries;
  }

  @override
  Future<CatalogEntry?> getPersonal(
    OwnerId ownerId,
    String entryId, {
    bool serverOnly = false,
  }) async => _personal[ownerId.value]?[entryId];

  @override
  Future<CatalogEntry> savePersonal(CatalogEntry entry) async {
    final name = entry.name.trim();
    if (name.isEmpty) {
      throw ArgumentError.value(entry.name, 'name', 'must not be blank');
    }
    if (name.length > 200) {
      throw ArgumentError.value(
        entry.name,
        'name',
        'must be at most 200 characters',
      );
    }
    final ownerEntries = _personal.putIfAbsent(entry.ownerId.value, () => {});
    final id = entry.id.trim().isEmpty
        ? _nextPersonalId(ownerEntries, name)
        : entry.id.trim();
    final existing = ownerEntries[id];
    final now = _clock.now().toUtc();
    final saved = CatalogEntry(
      id: id,
      ownerId: entry.ownerId,
      name: name,
      barcode: entry.barcode?.trim().isEmpty == true
          ? null
          : entry.barcode?.trim(),
      brand: entry.brand?.trim().isEmpty == true ? null : entry.brand?.trim(),
      category: entry.category?.trim().isEmpty == true
          ? null
          : entry.category?.trim(),
      defaultShelfLifeDays: entry.defaultShelfLifeDays,
      unit: entry.unit?.trim().isEmpty == true ? null : entry.unit?.trim(),
      imageUrl: entry.imageUrl,
      source: entry.source,
      notes: entry.notes,
      tags: List.unmodifiable(entry.tags),
      globalProductId: entry.globalProductId,
      createdAt: existing?.createdAt ?? entry.createdAt ?? now,
      updatedAt: now,
    );
    ownerEntries[saved.id] = saved;
    await _onChanged?.call();
    return saved;
  }

  @override
  Future<void> deletePersonal(OwnerId ownerId, String entryId) async {
    final removed = _personal[ownerId.value]?.remove(entryId);
    if (removed != null) {
      await _onChanged?.call();
    }
  }

  @override
  Future<CatalogLookupOutcome> lookupBarcode(
    String barcode, {
    OwnerId? ownerId,
  }) async {
    final code = barcode.trim();
    if (code.isEmpty) return const CatalogLookupNotFound();
    if (ownerId != null) {
      final personal = (_personal[ownerId.value] ?? const {}).values
          .where((e) => e.barcode == code)
          .firstOrNull;
      if (personal != null) return CatalogLookupFound(personal);
    }
    final global = _global.values.where((e) => e.barcode == code).firstOrNull;
    if (global != null) return CatalogLookupFound(global);
    return registry?.lookupBarcode(code) ?? const CatalogLookupNotFound();
  }

  @override
  Future<CatalogSearchOutcome> searchProviders(String query) async {
    final reg = registry;
    if (reg == null) return const CatalogSearchEmpty();
    return reg.search(query);
  }

  @override
  Future<GlobalPublicationOutcome> submitGlobalCandidate(
    CatalogEntry candidate,
  ) async {
    final name = candidate.name.trim();
    if (name.isEmpty) return const GlobalPublicationRejected('blank name');
    if (candidate.barcode != null) {
      final existing = _global.values
          .where((e) => e.barcode == candidate.barcode)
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
          final queued = _makeCandidate(
            candidate,
            CatalogCandidateStatus.unverified,
          );
          _reviewQueue.add(queued);
          await _onChanged?.call();
          return GlobalPublicationVerificationUnavailable(
            registry!.providers.first.id,
          );
        }
      }
    }
    final queued = _makeCandidate(candidate, CatalogCandidateStatus.pending);
    _reviewQueue.add(queued);
    await _onChanged?.call();
    return GlobalPublicationPendingReview(queued);
  }

  @override
  Future<List<CatalogCandidate>> listReviewQueue() async => [
    for (final c in _reviewQueue)
      if (c.status == CatalogCandidateStatus.pending ||
          c.status == CatalogCandidateStatus.unverified)
        c,
  ];

  @override
  Future<bool> canReviewGlobalCandidates(OwnerId viewer) async => false;

  @override
  Future<GlobalPublicationOutcome> reviewCandidate(
    OwnerId ownerId,
    String candidateId, {
    required bool approve,
    required OwnerId reviewer,
  }) async {
    final index = _reviewQueue.indexWhere(
      (c) => c.id == candidateId && c.entry.ownerId == ownerId,
    );
    if (index < 0) {
      return const GlobalPublicationRejected('missing candidate');
    }
    final stored = _reviewQueue[index];
    final now = _clock.now().toUtc();
    if (!approve) {
      _reviewQueue[index] = stored.copyWith(
        status: CatalogCandidateStatus.rejected,
        reviewedAt: now,
        reviewedBy: reviewer.value,
      );
      await _onChanged?.call();
      return const GlobalPublicationRejected('rejected by reviewer');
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
      createdAt: now,
      updatedAt: now,
    );
    _global[published.id] = published;
    _reviewQueue[index] = stored.copyWith(
      status: CatalogCandidateStatus.approved,
      reviewedAt: now,
      reviewedBy: reviewer.value,
    );
    await _onChanged?.call();
    return GlobalPublicationApproved(published);
  }

  @override
  Future<int> migrateLegacyCollectionPath(OwnerId ownerId) async => 0;

  CatalogCandidate _makeCandidate(
    CatalogEntry candidate,
    CatalogCandidateStatus status,
  ) => CatalogCandidate(
    id: candidate.id,
    entry: candidate,
    status: status,
    submittedAt: _clock.now().toUtc(),
  );

  String _nextPersonalId(Map<String, CatalogEntry> ownerEntries, String name) {
    final slug = name
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    final base = slug.isEmpty ? 'item' : slug;
    if (!ownerEntries.containsKey(base)) return base;
    var suffix = 2;
    while (ownerEntries.containsKey('$base-$suffix')) {
      suffix++;
    }
    return '$base-$suffix';
  }
}
