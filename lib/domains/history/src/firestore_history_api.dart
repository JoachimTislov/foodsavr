/// The [HistoryApi] adapter over Firestore (ADR 0013, #766).
///
/// Storage is this file's private concern: the append-only log lives under the
/// adapter-private `owners/{ownerId}/history/{eventId}` documents, declared
/// in `specs/registries/domains.yaml` and shaped by `validHistoryEvent` in
/// `firestore.rules`. A fact never changes: recording an existing `eventId` is
/// a no-op, and the adapter never updates a document, matching the rules'
/// `allow update: if false`.
library;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:injectable/injectable.dart';
import 'package:logger/logger.dart';

import '../../../contracts/domain_event.dart';
import '../../../contracts/ids.dart';
import '../../../platform/storage/local_key_value_store.dart';
import '../api.dart';
import 'firestore_opener.dart';

/// Version of the history document shape.
const _schemaVersion = DomainEvent.schemaVersion;

/// The local-store key of the D4 capture switch, scoped per owner.
const purchaseCaptureKey = 'purchaseCaptureEnabled';

/// The `history` scope of [ownerId]'s keys in [store], the one place the
/// capture switch and its erasure live.
ScopedKeyValueStore captureScope(LocalKeyValueStore store, OwnerId ownerId) =>
    store.scopeForOwner('history', ownerId);

/// Records and reads history in Firestore.
@LazySingleton(as: HistoryApi)
class FirestoreHistoryApi implements HistoryApi {
  FirestoreHistoryApi(this._firestore, this._store, {Logger? logger})
    : _logger = logger;

  final FirestoreOpener _firestore;
  final LocalKeyValueStore _store;
  final Logger? _logger;

  CollectionReference<Map<String, dynamic>> _history(OwnerId ownerId) =>
      _firestore()
          .collection('owners')
          .doc(ownerId.value)
          .collection('history');

  ScopedKeyValueStore _scope(OwnerId ownerId) => captureScope(_store, ownerId);

  @override
  Future<void> record(DomainEvent event) async {
    // D4: observed purchases are recorded only while the owner opted in.
    if (event is PurchaseRecorded &&
        !await isPurchaseCaptureEnabled(event.ownerId)) {
      return;
    }

    final doc = _history(event.ownerId).doc(event.eventId);
    // Idempotent append: an existing fact is left exactly as it is, never
    // updated (the rules forbid updates).
    if ((await doc.get()).exists) return;

    await doc.set(_document(event));
  }

  @override
  Future<List<DomainEvent>> query(HistoryQuery query) async {
    // The Spark single-field invariant (ADR 0013): order and bound on
    // `occurredAt` only, so no composite index and no `.where('type')` ever.
    var statement = _history(
      query.ownerId,
    ).orderBy('occurredAt', descending: true);
    if (query.since != null) {
      statement = statement.where(
        'occurredAt',
        isGreaterThanOrEqualTo: _instant(query.since!),
      );
    }
    if (query.until != null) {
      statement = statement.where(
        'occurredAt',
        isLessThanOrEqualTo: _instant(query.until!),
      );
    }

    final events = <DomainEvent>[];
    for (final doc in (await statement.get()).docs) {
      try {
        final event = DomainEvent.fromJson(doc.data());
        if (query.types != null && !query.types!.contains(event.type)) {
          continue;
        }
        events.add(event);
      } on Object catch (error) {
        // A malformed or future-shaped document is skipped, never fatal: the
        // log is a record, not a schema gate. Only the failure's kind is
        // logged, never the document or event data.
        _logger?.w(
          'Skipped a malformed history document: ${error.runtimeType}',
        );
      }
    }
    return query.limit == null ? events : events.take(query.limit!).toList();
  }

  @override
  Future<bool> isPurchaseCaptureEnabled(OwnerId ownerId) async =>
      await _scope(ownerId).getBool(purchaseCaptureKey) ?? false;

  @override
  Future<void> setPurchaseCaptureEnabled(OwnerId ownerId, bool enabled) =>
      _scope(ownerId).setBool(purchaseCaptureKey, enabled);

  /// The history document: the base identity plus the event-specific fields
  /// of [event]'s own JSON, and the optional server-assigned `recordedAt`.
  static Map<String, dynamic> _document(DomainEvent event) {
    final json = event.toJson();
    return {
      'eventId': event.eventId,
      'ownerId': event.ownerId.value,
      'type': event.type,
      'schemaVersion': _schemaVersion,
      'occurredAt': event.occurredAt.toUtc().toIso8601String(),
      'recordedAt': FieldValue.serverTimestamp(),
      ..._specific(json),
    };
  }

  /// The event's own fields, minus the base identity [DomainEvent.toJson]
  /// already carried.
  static Map<String, dynamic> _specific(Map<String, dynamic> json) => {
    for (final entry in json.entries)
      if (!const {
        'type',
        'schemaVersion',
        'eventId',
        'ownerId',
        'occurredAt',
      }.contains(entry.key))
        entry.key: entry.value,
  };

  /// The comparable form of [instant]: the same UTC ISO-8601 string shape the
  /// documents hold, so bounds compare lexicographically.
  static String _instant(DateTime instant) => instant.toUtc().toIso8601String();
}
