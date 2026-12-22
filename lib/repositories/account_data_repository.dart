import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:foodsavr/features/loyalty_cards/services/home_widget_sync_service.dart';
import 'package:injectable/injectable.dart';

import '../contracts/ids.dart';
import '../interfaces/i_account_data_repository.dart';
import '../interfaces/i_preferences_repository.dart';
import '../platform/portability/account_erasure_runner.dart';
import '../platform/portability/batch_delete.dart';

@LazySingleton(as: IAccountDataRepository)
class AccountDataRepository implements IAccountDataRepository {
  const AccountDataRepository(
    this._firestore,
    this._preferences, {
    AccountErasureRunner? erasureRunner,
    HomeWidgetSyncService? homeWidgetSync,
  }) : _erasureRunner = erasureRunner,
       _homeWidgetSync = homeWidgetSync;

  final FirebaseFirestore _firestore;
  final IPreferencesRepository _preferences;
  final AccountErasureRunner? _erasureRunner;
  final HomeWidgetSyncService? _homeWidgetSync;

  @override
  Future<void> deleteForUser(String userId) => _preferences.deleteForUser(
    userId,
    () async {
      // The runner erases every domain's data, the legacy raw events, the
      // legacy documents, and the local store (D7 / B1, ADR 0013).
      final runner = _erasureRunner;
      if (runner != null) {
        await runner.erasePersonalAccount(OwnerId(userId));
      } else {
        // Without a runner, erase at least what this repository always erased:
        // the legacy documents, in chunks so an account with more than 500 of
        // them no longer overflows a single batch.
        await deleteCollectionInChunks(
          _firestore,
          _firestore.collection('owners').doc(userId).collection('rawEvents'),
        );
        final products = await _ownedDocuments('products', userId);
        final collections = await _ownedDocuments('collections', userId);
        await deleteReferencesInChunks(_firestore, [
          for (final document in [...products, ...collections])
            document.reference,
          _firestore.doc('users/$userId/settings/preferences'),
          _firestore.doc('users/$userId'),
        ]);
      }

      try {
        await _homeWidgetSync?.clear();
      } catch (_) {
        // Non-fatal: widget cleanup must never block account deletion.
      }
    },
  );

  Future<List<QueryDocumentSnapshot<Map<String, dynamic>>>> _ownedDocuments(
    String collection,
    String userId,
  ) async {
    final snapshot = await _firestore
        .collection(collection)
        .where('userId', isEqualTo: userId)
        .get(const GetOptions(source: Source.server));
    return snapshot.docs;
  }
}
