/// The platform's personal-account erasure runner (D7 / B1, ADR 0013).
///
/// The runner owns the order, the chunking, and the local store wipe; each
/// domain erases only its own data through its registered [ErasureHandler].
/// Erasure is a personal right: it operates on `owners/{ownerId}` of a
/// personal owner only, never on a shared group's data.
library;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:logger/logger.dart';

import '../../contracts/ids.dart';
import '../../contracts/portability.dart';
import '../storage/local_key_value_store.dart';
import 'batch_delete.dart';

/// What one personal account's erasure removed.
final class AccountErasureReport {
  const AccountErasureReport({
    required this.ownerId,
    required this.erasedHandlersCount,
    required this.legacyRawEventsDeleted,
    required this.legacyDocumentsDeleted,
    required this.localStoreCleared,
  });

  /// The personal owner whose data was erased.
  final OwnerId ownerId;

  /// How many domain [ErasureHandler]s ran.
  final int erasedHandlersCount;

  /// Documents deleted from the legacy `owners/{ownerId}/rawEvents`.
  final int legacyRawEventsDeleted;

  /// Legacy documents deleted: `products`, `collections`,
  /// `users/{uid}/settings/preferences`, and `users/{uid}`.
  final int legacyDocumentsDeleted;

  /// Whether the owner-scoped local key-value data was wiped.
  final bool localStoreCleared;

  @override
  String toString() =>
      'AccountErasureReport(handlers: $erasedHandlersCount, '
      'rawEvents: $legacyRawEventsDeleted, legacy: $legacyDocumentsDeleted, '
      'localStore: $localStoreCleared)';
}

/// Erases every trace of one personal owner: every registered domain's data,
/// the legacy `rawEvents` and account documents, and the owner-scoped local
/// key-value data.
///
/// Both [handlers] and [firestore] are lazy resolvers, so constructing the
/// runner never opens Firestore and never instantiates the domain plugins;
/// that happens only once [erasePersonalAccount] runs. Tests and the DI
/// container therefore resolve the runner without a Firebase app.
class AccountErasureRunner {
  AccountErasureRunner({
    required Iterable<ErasureHandler> Function() handlers,
    required FirebaseFirestore Function() firestore,
    required LocalKeyValueStore localStore,
    required Logger logger,
    int chunkSize = maxFirestoreBatchSize,
  }) : _handlers = handlers,
       _firestore = firestore,
       _localStore = localStore,
       _logger = logger,
       _chunkSize = chunkSize;

  final Iterable<ErasureHandler> Function() _handlers;
  final FirebaseFirestore Function() _firestore;
  final LocalKeyValueStore _localStore;
  final Logger _logger;
  final int _chunkSize;

  /// Erases all data of the personal owner [ownerId], in chunks of at most
  /// 500 operations, and wipes their local key-value data.
  ///
  /// Idempotent: a second call with nothing left succeeds with zero deletes.
  /// If a handler fails, its error is logged and rethrown, so the caller can
  /// retry; every step erases only what is still there.
  Future<AccountErasureReport> erasePersonalAccount(OwnerId ownerId) async {
    if (ownerId.value.isEmpty) {
      throw ArgumentError.value(ownerId.value, 'ownerId', 'must not be empty');
    }

    // Step 1: every domain erases its own collections.
    var erasedHandlers = 0;
    for (final handler in _handlers()) {
      try {
        await handler.erase(ownerId);
        erasedHandlers++;
      } catch (error, stackTrace) {
        // Privacy-safe logging: only the error's type, never its message,
        // which could carry the owner's data.
        _logger.e(
          'Account erasure: an erasure handler failed '
          '(${error.runtimeType}); erasure can be retried',
          stackTrace: stackTrace,
        );
        rethrow;
      }
    }

    final firestore = _firestore();

    // Step 2: the legacy raw-event inbox, chunked however large it is.
    final rawEventsDeleted = await deleteCollectionInChunks(
      firestore,
      firestore.collection('owners').doc(ownerId.value).collection('rawEvents'),
      chunkSize: _chunkSize,
    );

    // Step 3: the legacy account documents, chunked so an account with more
    // than 500 of them no longer overflows a single batch. The fixed user
    // documents are only counted when they exist, so a rerun with nothing
    // left reports zero deletes.
    final products = await _ownedDocumentRefs('products', ownerId, firestore);
    final collections = await _ownedDocumentRefs(
      'collections',
      ownerId,
      firestore,
    );
    final legacyRefs = <DocumentReference<Object?>>[
      ...products,
      ...collections,
    ];
    final settingsDoc = firestore.doc(
      'users/${ownerId.value}/settings/preferences',
    );
    final userDoc = firestore.doc('users/${ownerId.value}');
    if ((await settingsDoc.get()).exists) legacyRefs.add(settingsDoc);
    if ((await userDoc.get()).exists) legacyRefs.add(userDoc);
    final legacyDocumentsDeleted = await deleteReferencesInChunks(
      firestore,
      legacyRefs,
      chunkSize: _chunkSize,
    );

    // Step 4: the owner-scoped local data of every domain.
    await _localStore.clearOwner(ownerId);

    _logger.i(
      'Account erasure complete: $erasedHandlers handlers, '
      '$rawEventsDeleted raw events, $legacyDocumentsDeleted legacy documents',
    );
    return AccountErasureReport(
      ownerId: ownerId,
      erasedHandlersCount: erasedHandlers,
      legacyRawEventsDeleted: rawEventsDeleted,
      legacyDocumentsDeleted: legacyDocumentsDeleted,
      localStoreCleared: true,
    );
  }

  Future<Iterable<DocumentReference<Object?>>> _ownedDocumentRefs(
    String collection,
    OwnerId ownerId,
    FirebaseFirestore firestore,
  ) async {
    final snapshot = await firestore
        .collection(collection)
        .where('userId', isEqualTo: ownerId.value)
        .get();
    return [for (final doc in snapshot.docs) doc.reference];
  }
}
