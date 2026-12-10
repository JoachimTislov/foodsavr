import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:injectable/injectable.dart';

import '../interfaces/i_receipt_repository.dart';
import '../models/receipt_record.dart';

/// Session-only [IReceiptRepository] with read-only legacy history.
///
/// New records are kept in memory for the current session only: external
/// raw payloads are no longer written to `owners/{uid}/rawEvents`
/// (ADR 0013 D5 and D9, amending ADR 0005), so a rescan in a later session
/// ingests its lines again until #768 lands. The legacy `rawEvents`
/// documents stay readable, so earlier receipt history still lists, and a
/// receipt recorded before this change is still detected as added.
@LazySingleton(as: IReceiptRepository)
class ReceiptRepository implements IReceiptRepository {
  final FirebaseFirestore _firestore;

  ReceiptRepository(this._firestore);

  /// Receipt records of the current session, keyed by user then record id.
  final Map<String, Map<String, ReceiptRecord>> _session = {};

  DocumentReference<Map<String, dynamic>> _doc(String userId, String id) =>
      _firestore
          .collection('owners')
          .doc(userId)
          .collection('rawEvents')
          .doc(id);

  /// Whether the legacy store holds the receipt [receiptId]. A read that
  /// cannot run (no backend in this session) answers false: nothing legacy
  /// is known, and the session record decides.
  Future<bool> _legacyExists(String userId, String receiptId) async {
    try {
      return (await _doc(userId, receiptId).get()).exists;
    } catch (_) {
      return false;
    }
  }

  /// The legacy part records of [receiptId], empty when the legacy store
  /// cannot be read.
  Future<List<ReceiptRecord>> _legacyPartsOf(
    String userId,
    String receiptId,
  ) async {
    try {
      final snapshot = await _firestore
          .collection('owners')
          .doc(userId)
          .collection('rawEvents')
          .where('payload.receiptId', isEqualTo: receiptId)
          .get();
      return [
        for (final doc in snapshot.docs)
          ReceiptRecord.fromFirestore(doc.data()),
      ];
    } catch (_) {
      return const [];
    }
  }

  /// Every legacy receipt record of [userId], empty when the legacy store
  /// cannot be read.
  Future<List<ReceiptRecord>> _legacyList(String userId) async {
    try {
      final snapshot = await _firestore
          .collection('owners')
          .doc(userId)
          .collection('rawEvents')
          .where('source', isEqualTo: 'receipt')
          .get();
      return [
        for (final doc in snapshot.docs)
          ReceiptRecord.fromFirestore(doc.data()),
      ];
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<bool> exists(String userId, String receiptId) async {
    if (_session[userId]?.containsKey(receiptId) ?? false) return true;
    return _legacyExists(userId, receiptId);
  }

  @override
  Future<bool> create(String userId, ReceiptRecord record) async {
    final records = _session.putIfAbsent(userId, () => {});
    if (records.containsKey(record.id)) return false;
    if (await _legacyExists(userId, record.id)) return false;
    records[record.id] = record;
    return true;
  }

  @override
  Future<List<ReceiptRecord>> partsOf(String userId, String receiptId) async {
    final legacy = await _legacyPartsOf(userId, receiptId);
    final session = [
      for (final record in _session[userId]?.values ?? const <ReceiptRecord>[])
        if (record.receiptId == receiptId) record,
    ];
    // A part the legacy store already holds and the session re-recorded is
    // one part: the newest attempt describes what it saved.
    return ReceiptRecord.consolidate([...legacy, ...session]);
  }

  @override
  Future<List<ReceiptRecord>> list(String userId) async {
    final legacy = await _legacyList(userId);
    final session = [...?_session[userId]?.values];
    // Consolidation folds a receipt's parts into one entry, newest first.
    return ReceiptRecord.consolidate([...legacy, ...session]);
  }
}
