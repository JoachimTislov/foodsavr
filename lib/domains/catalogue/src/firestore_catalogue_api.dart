/// The [CatalogueApi] adapter over Firestore (ADR 0013, #766).
///
/// Storage is this file's private concern: the personal registry lives under
/// the adapter-private `owners/{ownerId}/catalogue/{entryId}` documents and
/// the global registry in the legacy `products` collection, both declared in
/// `specs/registries/domains.yaml`. The document shapes match
/// `validCatalogueEntry` and `validGlobalProduct` in `firestore.rules`, so a
/// rule change and this adapter move together.
library;

import 'package:clock/clock.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:injectable/injectable.dart';
import 'package:logger/logger.dart';

import '../../../contracts/ids.dart';
import '../api.dart';

/// Version of the personal catalogue document shape.
const _schemaVersion = 1;

/// The owner of global registry documents, fixed by `firestore.rules`.
const _globalUserId = 'global';

/// The global-registry owner of an entry read back from `products`.
final OwnerId _globalOwner = const OwnerId(_globalUserId);

/// Reads and writes the registries in Firestore.
@LazySingleton(as: CatalogueApi)
class FirestoreCatalogueApi implements CatalogueApi {
  FirestoreCatalogueApi(
    FirebaseFirestore firestore,
    @Named('openfoodfacts') CatalogueLookupProvider external,
  ) : this.withRegistry(firestore, CatalogueLookupRegistry([external]));

  /// The adapter over [firestore] with an explicit provider [registry], for
  /// tests and for compositions with more than one regional provider.
  FirestoreCatalogueApi.withRegistry(
    FirebaseFirestore firestore,
    CatalogueLookupRegistry registry, {
    Clock clock = const Clock(),
    Logger? logger,
  }) : _firestore = firestore,
       _registry = registry,
       _clock = clock,
       _logger = logger;

  /// A product name is at most this long (`firestore.rules`).
  static const maxNameLength = 200;

  /// A candidate barcode must be all digits, 8 to 14 of them (EAN, UPC and
  /// their friends), or the publication gate rejects it.
  static final _barcodePattern = RegExp(r'^[0-9]{8,14}$');

  final FirebaseFirestore _firestore;
  final CatalogueLookupRegistry _registry;
  final Clock _clock;
  final Logger? _logger;

  CollectionReference<Map<String, dynamic>> _personal(OwnerId ownerId) =>
      _firestore
          .collection('owners')
          .doc(ownerId.value)
          .collection('catalogue');

  @override
  Future<List<CatalogueEntry>> listPersonal(OwnerId ownerId) async {
    final snapshot = await _personal(ownerId).get();
    final entries = <CatalogueEntry>[];
    for (final doc in snapshot.docs) {
      final entry = _entryOf(doc);
      if (entry != null) entries.add(entry);
    }
    return entries;
  }

  @override
  Future<CatalogueEntry?> getPersonal(OwnerId ownerId, String entryId) async {
    final doc = await _personal(ownerId).doc(entryId).get();
    return _entryOf(doc);
  }

  @override
  Future<CatalogueEntry> savePersonal(CatalogueEntry entry) async {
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
    final saved = CatalogueEntry(
      id: entry.id,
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
    await _personal(entry.ownerId).doc(entry.id).set(personalJson(saved));
    return saved;
  }

  @override
  Future<void> deletePersonal(OwnerId ownerId, String entryId) =>
      _personal(ownerId).doc(entryId).delete();

  @override
  Future<CatalogueLookupOutcome> lookupBarcode(
    String barcode, {
    OwnerId? ownerId,
  }) async {
    if (ownerId != null) {
      final personal = await _personal(
        ownerId,
      ).where('barcode', isEqualTo: barcode).limit(1).get();
      if (personal.docs.isNotEmpty) {
        final entry = _entryOf(personal.docs.first);
        if (entry != null) return CatalogueLookupFound(entry);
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
      if (entry != null) return CatalogueLookupFound(entry);
    }

    return _registry.lookupBarcode(barcode);
  }

  @override
  Future<GlobalPublicationOutcome> submitGlobalCandidate(
    CatalogueEntry candidate,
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

    // The duplicate gate (#712 AC 5): every registered provider must answer
    // before a barcode candidate may join the global registry.
    if (barcode != null) {
      String? unavailableProvider;
      for (final provider in _registry.providers) {
        switch (await provider.lookupBarcode(barcode)) {
          case final CatalogueLookupFound found:
            return GlobalPublicationDuplicateFound(provider.id, found.entry);
          case CatalogueLookupUnavailable():
            unavailableProvider ??= provider.id;
          case CatalogueLookupNotFound():
            break;
        }
      }
      if (unavailableProvider != null) {
        // An unverified candidate stays unpublished: publishing it anyway
        // could add a duplicate to the global registry.
        return GlobalPublicationVerificationUnavailable(unavailableProvider);
      }
    }

    final now = _clock.now().toUtc();
    final id = candidate.id.trim().isEmpty
        ? _firestore.collection('products').doc().id
        : candidate.id.trim();
    final published = CatalogueEntry(
      id: id,
      ownerId: _globalOwner,
      name: name,
      barcode: barcode,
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
    return GlobalPublicationApproved(published);
  }

  /// The personal document, exactly the bounded field set of
  /// `validCatalogueEntry` in `firestore.rules`.
  static Map<String, dynamic> personalJson(CatalogueEntry entry) => {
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
  Map<String, dynamic> _globalJson(CatalogueEntry entry) => {
    ...personalJson(entry),
    'userId': _globalUserId,
  };

  CatalogueEntry? _entryOf(DocumentSnapshot<Map<String, dynamic>> doc) =>
      parseEntry(doc, logger: _logger);

  CatalogueEntry? _globalEntry(
    QueryDocumentSnapshot<Map<String, dynamic>> doc,
  ) => parseEntry(doc, requiredOwner: _globalUserId, logger: _logger);

  /// Rebuilds an entry from a document, defensively: a malformed document is
  /// skipped with a log of the failure's kind only, never its content.
  static CatalogueEntry? parseEntry(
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
        throw const FormatException(
          'A catalogue entry needs an owner and name',
        );
      }
      final tags = data['tags'];
      return CatalogueEntry(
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
        notes: data['notes'] as String?,
        tags: tags == null
            ? const []
            : [for (final tag in tags as List) tag as String],
        globalProductId: data['globalProductId'] as String?,
        createdAt: _date(data['createdAt']),
        updatedAt: _date(data['updatedAt']),
      );
    } on Object catch (error) {
      logger?.w('Skipped a malformed catalogue document: ${error.runtimeType}');
      return null;
    }
  }

  static DateTime? _date(Object? value) {
    if (value is Timestamp) return value.toDate().toUtc();
    return value is String ? DateTime.tryParse(value)?.toUtc() : null;
  }
}
