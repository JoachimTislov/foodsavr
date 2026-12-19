/// The [CatalogApi] adapter over Firestore (ADR 0013, #766).
///
/// Storage is this file's private concern: the personal registry lives under
/// the adapter-private `owners/{ownerId}/catalog/{entryId}` documents and
/// the global registry in the legacy `products` collection, both declared in
/// `specs/registries/domains.yaml`. The document shapes match
/// `validCatalogEntry` and `validGlobalProduct` in `firestore.rules`, so a
/// rule change and this adapter move together.
library;

import 'package:clock/clock.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:injectable/injectable.dart';
import 'package:logger/logger.dart';

import '../../../contracts/ids.dart';
import '../../../platform/storage/domain_migration_markers.dart';
import '../../../platform/storage/local_key_value_store.dart';
import '../api.dart';
import 'catalog_path_migration.dart';

/// Version of the personal catalog document shape.
const _schemaVersion = 1;

/// The owner of global registry documents, fixed by `firestore.rules`.
const _globalUserId = 'global';

/// The global-registry owner of an entry read back from `products`.
final OwnerId _globalOwner = const OwnerId(_globalUserId);

/// Reads and writes the registries in Firestore.
@LazySingleton(as: CatalogApi)
class FirestoreCatalogApi implements CatalogApi {
  FirestoreCatalogApi(
    FirebaseFirestore firestore,
    @Named('openfoodfacts') CatalogLookupProvider external, {
    LocalKeyValueStore? store,
  }) : this.withRegistry(
         firestore,
         CatalogLookupRegistry([external]),
         store: store,
       );

  /// The adapter over [firestore] with an explicit provider [registry], for
  /// tests and for compositions with more than one regional provider.
  FirestoreCatalogApi.withRegistry(
    FirebaseFirestore firestore,
    CatalogLookupRegistry registry, {
    Clock clock = const Clock(),
    Logger? logger,
    LocalKeyValueStore? store,
  }) : _firestore = firestore,
       _registry = registry,
       _clock = clock,
       _logger = logger,
       _store = store;

  /// A product name is at most this long (`firestore.rules`).
  static const maxNameLength = 200;

  /// A candidate barcode must be all digits, 8 to 14 of them (EAN, UPC and
  /// their friends), or the publication gate rejects it.
  static final _barcodePattern = RegExp(r'^[0-9]{8,14}$');

  final FirebaseFirestore _firestore;
  final CatalogLookupRegistry _registry;
  final Clock _clock;
  final Logger? _logger;
  final LocalKeyValueStore? _store;

  CollectionReference<Map<String, dynamic>> _personal(OwnerId ownerId) =>
      _firestore
          .collection('owners')
          .doc(ownerId.value)
          .collection(CatalogPathMigration.canonicalCollection);

  CollectionReference<Map<String, dynamic>> _legacyPersonal(OwnerId ownerId) =>
      _firestore
          .collection('owners')
          .doc(ownerId.value)
          .collection(CatalogPathMigration.legacyCollection);

  CollectionReference<Map<String, dynamic>> _candidates(OwnerId ownerId) =>
      _firestore
          .collection('owners')
          .doc(ownerId.value)
          .collection('candidates');

  Future<({T value, bool usedLegacy})> _withLegacyPersonalFallback<T>(
    OwnerId ownerId,
    Future<T> Function(CollectionReference<Map<String, dynamic>> collection)
    op, {
    Future<void> Function()? onLegacyWrite,
  }) async {
    try {
      return (value: await op(_personal(ownerId)), usedLegacy: false);
    } on FirebaseException catch (primaryError) {
      if (primaryError.code != 'permission-denied') rethrow;
      try {
        final value = await op(_legacyPersonal(ownerId));
        if (onLegacyWrite != null) await onLegacyWrite();
        return (value: value, usedLegacy: true);
      } on FirebaseException catch (legacyError) {
        if (legacyError.code == 'permission-denied') throw primaryError;
        rethrow;
      }
    }
  }

  Future<T?> _readLegacyIfPermitted<T>(
    OwnerId ownerId,
    Future<T?> Function(CollectionReference<Map<String, dynamic>> collection)
    op,
  ) async {
    try {
      return await op(_legacyPersonal(ownerId));
    } on FirebaseException catch (error) {
      if (error.code == 'permission-denied') return null;
      rethrow;
    }
  }

  @override
  Future<List<CatalogEntry>> listPersonal(OwnerId ownerId) async {
    final primary = await _withLegacyPersonalFallback(
      ownerId,
      (col) => col.get(),
    );
    final entries = <CatalogEntry>[];
    final seenIds = <String>{};
    for (final doc in primary.value.docs) {
      final entry = _entryOf(doc);
      if (entry != null && seenIds.add(entry.id)) entries.add(entry);
    }
    if (!primary.usedLegacy) {
      final legacy = await _readLegacyIfPermitted(ownerId, (col) => col.get());
      if (legacy != null) {
        for (final doc in legacy.docs) {
          final entry = _entryOf(doc);
          if (entry != null && seenIds.add(entry.id)) entries.add(entry);
        }
      }
    }
    return entries;
  }

  @override
  Future<List<CatalogEntry>> listGlobal() async {
    final snapshot = await _firestore
        .collection('products')
        .where('isGlobal', isEqualTo: true)
        .get();
    final entries = <CatalogEntry>[];
    for (final doc in snapshot.docs) {
      final entry = _globalEntry(doc);
      if (entry != null) entries.add(entry);
    }
    entries.sort((a, b) {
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
  }) async {
    final options = serverOnly ? const GetOptions(source: Source.server) : null;
    final primary = await _withLegacyPersonalFallback(
      ownerId,
      (col) => col.doc(entryId).get(options),
    );
    final entry = _entryOf(primary.value);
    if (entry != null || primary.usedLegacy) return entry;
    return _readLegacyIfPermitted(
      ownerId,
      (col) async => _entryOf(await col.doc(entryId).get(options)),
    );
  }

  @override
  Future<CatalogEntry> savePersonal(CatalogEntry entry) async {
    final name = entry.name.trim();
    if (name.isEmpty) {
      throw ArgumentError.value(entry.name, 'name', 'must not be blank');
    }
    if (name.length > maxNameLength) {
      throw ArgumentError.value(
        entry.name,
        'name',
        'must be at most $maxNameLength characters',
      );
    }
    final now = _clock.now().toUtc();
    // New registrations pass a blank id (ProductFormView._registerAndPlace);
    // match _queueCandidate / _publishGlobal and ProductRepository.add.
    final id = entry.id.trim().isEmpty
        ? _personal(entry.ownerId).doc().id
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
      createdAt: entry.createdAt ?? now,
      updatedAt: now,
    );
    final payload = personalJson(saved);
    await _withLegacyPersonalFallback(
      entry.ownerId,
      (col) => col.doc(id).set(payload),
      onLegacyWrite: () => clearCatalogPathMarker(_store, entry.ownerId),
    );
    return saved;
  }

  @override
  Future<void> deletePersonal(OwnerId ownerId, String entryId) async {
    final primary = await _withLegacyPersonalFallback(
      ownerId,
      (col) => col.doc(entryId).delete(),
    );
    if (!primary.usedLegacy) {
      await _readLegacyIfPermitted(ownerId, (col) => col.doc(entryId).delete());
    }
  }

  @override
  Future<CatalogLookupOutcome> lookupBarcode(
    String barcode, {
    OwnerId? ownerId,
  }) async {
    if (ownerId != null) {
      final primary = await _withLegacyPersonalFallback(
        ownerId,
        (col) => col.where('barcode', isEqualTo: barcode).limit(1).get(),
      );
      if (primary.value.docs.isNotEmpty) {
        final entry = _entryOf(primary.value.docs.first);
        if (entry != null) return CatalogLookupFound(entry);
      }
      if (!primary.usedLegacy) {
        final legacyEntry = await _readLegacyIfPermitted(ownerId, (col) async {
          final snap = await col
              .where('barcode', isEqualTo: barcode)
              .limit(1)
              .get();
          return snap.docs.isEmpty ? null : _entryOf(snap.docs.first);
        });
        if (legacyEntry != null) return CatalogLookupFound(legacyEntry);
      }
    }

    // The global registry: readable by every signed-in owner, writable only
    // through the publication gate below.
    final global = await _firestore
        .collection('products')
        .where('isGlobal', isEqualTo: true)
        .where('barcode', isEqualTo: barcode)
        .limit(1)
        .get();
    if (global.docs.isNotEmpty) {
      final entry = _globalEntry(global.docs.first);
      if (entry != null) return CatalogLookupFound(entry);
    }

    return _registry.lookupBarcode(barcode);
  }

  @override
  Future<CatalogSearchOutcome> searchProviders(String query) =>
      _registry.search(query);

  @override
  Future<GlobalPublicationOutcome> submitGlobalCandidate(
    CatalogEntry candidate,
  ) async {
    final gate = await _publicationGate(candidate);
    switch (gate) {
      case final GlobalPublicationRejected rejected:
        return rejected;
      case final GlobalPublicationDuplicateFound duplicate:
        return duplicate;
      case final GlobalPublicationVerificationUnavailable unavailable:
        await _queueCandidate(candidate, CatalogCandidateStatus.unverified);
        return unavailable;
      case GlobalPublicationApproved() ||
          GlobalPublicationPendingReview() ||
          null:
        final queued = await _queueCandidate(
          candidate,
          CatalogCandidateStatus.pending,
        );
        return GlobalPublicationPendingReview(queued);
    }
  }

  @override
  Future<List<CatalogCandidate>> listReviewQueue() async {
    try {
      final queued = <CatalogCandidate>[];
      for (final status in [
        CatalogCandidateStatus.pending,
        CatalogCandidateStatus.unverified,
      ]) {
        final snapshot = await _firestore
            .collectionGroup('candidates')
            .where('status', isEqualTo: status.name)
            .get();
        for (final doc in snapshot.docs) {
          final candidate = parseCandidate(doc, logger: _logger);
          if (candidate != null) queued.add(candidate);
        }
      }
      queued.sort((a, b) => a.submittedAt.compareTo(b.submittedAt));
      return queued;
    } on FirebaseException catch (error) {
      if (error.code == 'permission-denied') return const [];
      rethrow;
    }
  }

  @override
  Future<bool> canReviewGlobalCandidates(OwnerId viewer) async {
    try {
      final doc = await _firestore.doc('roles/admins').get();
      return doc.data()?[viewer.value] == true;
    } on FirebaseException catch (error) {
      if (error.code == 'permission-denied') return false;
      rethrow;
    }
  }

  @override
  Future<GlobalPublicationOutcome> reviewCandidate(
    OwnerId ownerId,
    String candidateId, {
    required bool approve,
    required OwnerId reviewer,
  }) async {
    final doc = await _candidates(ownerId).doc(candidateId).get();
    final stored = parseCandidate(doc, logger: _logger);
    if (stored == null) {
      return const GlobalPublicationRejected('missing candidate');
    }
    if (!approve) {
      await _writeCandidate(
        stored.copyWith(
          status: CatalogCandidateStatus.rejected,
          reviewedAt: _clock.now().toUtc(),
          reviewedBy: reviewer.value,
        ),
      );
      return const GlobalPublicationRejected('rejected by reviewer');
    }

    final gate = await _publicationGate(stored.entry);
    switch (gate) {
      case final GlobalPublicationDuplicateFound duplicate:
        await _writeCandidate(
          stored.copyWith(
            status: CatalogCandidateStatus.rejected,
            reviewedAt: _clock.now().toUtc(),
            reviewedBy: reviewer.value,
            reviewNote: 'duplicate',
          ),
        );
        return duplicate;
      case final GlobalPublicationVerificationUnavailable unavailable:
        return unavailable;
      case final GlobalPublicationRejected rejected:
        return rejected;
      case GlobalPublicationApproved() ||
          GlobalPublicationPendingReview() ||
          null:
        break;
    }

    final published = await _publishGlobal(stored.entry);
    await _writeCandidate(
      stored.copyWith(
        status: CatalogCandidateStatus.approved,
        reviewedAt: _clock.now().toUtc(),
        reviewedBy: reviewer.value,
      ),
    );
    return GlobalPublicationApproved(published);
  }

  @override
  Future<int> migrateLegacyCollectionPath(OwnerId ownerId) async {
    final report = await CatalogPathMigration(_firestore).migrateOwner(ownerId);
    return report.copied;
  }

  /// Validates [candidate] and checks the global registry plus every
  /// registered provider for a duplicate barcode. Null means the candidate
  /// may be queued or published.
  Future<GlobalPublicationOutcome?> _publicationGate(
    CatalogEntry candidate,
  ) async {
    final name = candidate.name.trim();
    if (name.isEmpty) {
      return const GlobalPublicationRejected('blank name');
    }
    if (name.length > maxNameLength) {
      return const GlobalPublicationRejected('name too long');
    }
    final barcode = candidate.barcode?.trim();
    if (barcode != null && !_barcodePattern.hasMatch(barcode)) {
      return const GlobalPublicationRejected('invalid barcode');
    }
    if (barcode == null) return null;

    final existing = await _globalByBarcode(barcode);
    if (existing != null) {
      return GlobalPublicationDuplicateFound('global', existing);
    }

    String? unavailableProvider;
    for (final provider in _registry.providers) {
      switch (await provider.lookupBarcode(barcode)) {
        case final CatalogLookupFound found:
          return GlobalPublicationDuplicateFound(provider.id, found.entry);
        case CatalogLookupUnavailable():
          unavailableProvider ??= provider.id;
        case CatalogLookupNotFound():
          break;
      }
    }
    if (unavailableProvider != null) {
      return GlobalPublicationVerificationUnavailable(unavailableProvider);
    }
    return null;
  }

  Future<CatalogEntry?> _globalByBarcode(String barcode) async {
    final global = await _firestore
        .collection('products')
        .where('isGlobal', isEqualTo: true)
        .where('barcode', isEqualTo: barcode)
        .limit(1)
        .get();
    if (global.docs.isEmpty) return null;
    return _globalEntry(global.docs.first);
  }

  Future<CatalogCandidate> _queueCandidate(
    CatalogEntry candidate,
    CatalogCandidateStatus status,
  ) async {
    final now = _clock.now().toUtc();
    final id = candidate.id.trim().isEmpty
        ? _candidates(candidate.ownerId).doc().id
        : candidate.id.trim();
    final queued = CatalogCandidate(
      id: id,
      entry: CatalogEntry(
        id: id,
        ownerId: candidate.ownerId,
        name: candidate.name.trim(),
        barcode: candidate.barcode?.trim(),
        brand: candidate.brand,
        category: candidate.category,
        defaultShelfLifeDays: candidate.defaultShelfLifeDays,
        unit: candidate.unit,
        imageUrl: candidate.imageUrl,
        source: candidate.source,
        notes: candidate.notes,
        tags: candidate.tags,
        globalProductId: candidate.globalProductId,
        createdAt: candidate.createdAt ?? now,
        updatedAt: now,
      ),
      status: status,
      submittedAt: now,
    );
    await _writeCandidate(queued);
    return queued;
  }

  Future<void> _writeCandidate(CatalogCandidate candidate) => _candidates(
    candidate.entry.ownerId,
  ).doc(candidate.id).set(candidateJson(candidate));

  Future<CatalogEntry> _publishGlobal(CatalogEntry candidate) async {
    final now = _clock.now().toUtc();
    final id = candidate.id.trim().isEmpty
        ? _firestore.collection('products').doc().id
        : candidate.id.trim();
    final published = CatalogEntry(
      id: id,
      ownerId: _globalOwner,
      name: candidate.name.trim(),
      barcode: candidate.barcode?.trim(),
      brand: candidate.brand,
      category: candidate.category,
      defaultShelfLifeDays: candidate.defaultShelfLifeDays,
      unit: candidate.unit,
      imageUrl: candidate.imageUrl,
      source: candidate.source,
      notes: candidate.notes,
      tags: candidate.tags,
      globalProductId: candidate.globalProductId,
      createdAt: candidate.createdAt ?? now,
      updatedAt: now,
    );
    await _firestore.collection('products').doc(id).set({
      ..._globalJson(published),
      'isGlobal': true,
    });
    return published;
  }

  /// The candidate document, exactly the bounded field set of
  /// `validCatalogCandidate` in `firestore.rules`.
  static Map<String, dynamic> candidateJson(CatalogCandidate candidate) => {
    ...personalJson(candidate.entry),
    'id': candidate.id,
    'status': candidate.status.name,
    'submittedAt': candidate.submittedAt.toUtc().toIso8601String(),
    if (candidate.reviewedAt != null)
      'reviewedAt': candidate.reviewedAt!.toUtc().toIso8601String(),
    if (candidate.reviewedBy != null) 'reviewedBy': candidate.reviewedBy,
    if (candidate.reviewNote != null) 'reviewNote': candidate.reviewNote,
  };

  /// Rebuilds a queued candidate from a document, defensively.
  static CatalogCandidate? parseCandidate(
    DocumentSnapshot<Map<String, dynamic>> doc, {
    Logger? logger,
  }) {
    final data = doc.data();
    if (data == null) return null;
    final entry = parseEntry(doc, logger: logger);
    if (entry == null) return null;
    final status = CatalogCandidateStatus.values
        .where((value) => value.name == data['status'])
        .firstOrNull;
    final submittedAt = _date(data['submittedAt']);
    if (status == null || submittedAt == null) {
      logger?.w('Skipped a malformed catalog candidate: FormatException');
      return null;
    }
    return CatalogCandidate(
      id: data['id'] as String? ?? doc.id,
      entry: entry,
      status: status,
      submittedAt: submittedAt,
      reviewedAt: _date(data['reviewedAt']),
      reviewedBy: data['reviewedBy'] as String?,
      reviewNote: data['reviewNote'] as String?,
    );
  }

  /// The personal document, exactly the bounded field set of
  /// `validCatalogEntry` in `firestore.rules`.
  static Map<String, dynamic> personalJson(CatalogEntry entry) => {
    'id': entry.id,
    'ownerId': entry.ownerId.value,
    'name': entry.name,
    'schemaVersion': _schemaVersion,
    if (entry.barcode != null) 'barcode': entry.barcode,
    if (entry.brand != null) 'brand': entry.brand,
    if (entry.category != null) 'category': entry.category,
    if (entry.defaultShelfLifeDays != null)
      'defaultShelfLifeDays': entry.defaultShelfLifeDays,
    if (entry.unit != null) 'unit': entry.unit,
    if (entry.imageUrl != null) 'imageUrl': entry.imageUrl,
    if (entry.source != null) 'source': entry.source,
    if (entry.notes != null) 'notes': entry.notes,
    if (entry.tags.isNotEmpty) 'tags': entry.tags,
    if (entry.globalProductId != null) 'globalProductId': entry.globalProductId,
    if (entry.createdAt != null)
      'createdAt': entry.createdAt!.toUtc().toIso8601String(),
    if (entry.updatedAt != null)
      'updatedAt': entry.updatedAt!.toUtc().toIso8601String(),
  };

  /// The global document: the entry's fields plus the ownership `products`
  /// carries, `isGlobal: true` and `userId: 'global'`.
  Map<String, dynamic> _globalJson(CatalogEntry entry) => {
    ...personalJson(entry),
    'userId': _globalUserId,
  };

  CatalogEntry? _entryOf(DocumentSnapshot<Map<String, dynamic>> doc) =>
      parseEntry(doc, logger: _logger);

  CatalogEntry? _globalEntry(QueryDocumentSnapshot<Map<String, dynamic>> doc) =>
      parseEntry(doc, requiredOwner: _globalUserId, logger: _logger);

  /// Rebuilds an entry from a document, defensively: a malformed document is
  /// skipped with a log of the failure's kind only, never its content.
  static CatalogEntry? parseEntry(
    DocumentSnapshot<Map<String, dynamic>> doc, {
    String? requiredOwner,
    Logger? logger,
  }) {
    final data = doc.data();
    if (data == null) return null;
    try {
      final name = data['name'];
      final ownerId = data['ownerId'] as String? ?? requiredOwner;
      if (ownerId == null || name is! String || name.isEmpty) {
        throw const FormatException('A catalog entry needs an owner and name');
      }
      final tags = data['tags'];
      return CatalogEntry(
        id: data['id'] as String? ?? doc.id,
        ownerId: OwnerId.fromJson(ownerId),
        name: name,
        barcode: data['barcode'] as String?,
        brand: data['brand'] as String?,
        category: data['category'] as String?,
        defaultShelfLifeDays: (data['defaultShelfLifeDays'] as num?)?.toInt(),
        unit: data['unit'] as String?,
        imageUrl: data['imageUrl'] as String?,
        source: data['source'] as String?,
        // A global-registry document written before the catalog domain
        // keeps its descriptive text under `description`.
        notes: data['notes'] as String? ?? data['description'] as String?,
        tags: tags == null
            ? const []
            : [for (final tag in tags as List) tag as String],
        globalProductId: data['globalProductId'] as String?,
        createdAt: _date(data['createdAt']),
        updatedAt: _date(data['updatedAt']),
      );
    } on Object catch (error) {
      logger?.w('Skipped a malformed catalog document: ${error.runtimeType}');
      return null;
    }
  }

  static DateTime? _date(Object? value) {
    if (value is Timestamp) return value.toDate().toUtc();
    return value is String ? DateTime.tryParse(value)?.toUtc() : null;
  }
}
